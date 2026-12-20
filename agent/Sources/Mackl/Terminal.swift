import Darwin
import Dispatch
import Foundation

enum TerminalEnvironment {
  static func environment(home: String, user: String, shell: String) -> [String: String] {
    [
      "HOME": home, "USER": user, "LOGNAME": user, "SHELL": shell,
      "TERM": "xterm-256color", "COLORTERM": "truecolor", "LANG": "en_US.UTF-8",
      "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
    ]
  }
}

final class Terminal: @unchecked Sendable {
  private let lock = NSLock()
  private var master: Int32 = -1
  private var child = pid_t(-1)
  private var source: DispatchSourceRead?
  private var timer: DispatchSourceTimer?
  /// libdispatch crashes when a suspended source is released, so a paused source is resumed on close.
  private var paused = false
  private var exited = false
  private var onExit: ((Int32) -> Void)?

  @discardableResult
  func start(
    cols: Int, rows: Int, onOutput: @escaping @Sendable (Data) -> Bool,
    onExit: @escaping @Sendable (Int32) -> Void,
    shouldResume: @escaping @Sendable () -> Bool = { true }
  ) throws -> Bool {
    close()
    let home = Terminal.userInfo()
    // Build argv/envp before fork: the child of a threaded process may only call async-signal-safe
    // functions (no Swift allocation, no ProcessInfo, no setenv) until execve.
    let launch = Self.launchPlan(home: home)
    var window = winsize(ws_row: UInt16(rows), ws_col: UInt16(cols), ws_xpixel: 0, ws_ypixel: 0)
    // Upper bound for the fd sweep, read before fork (getdtablesize is not on the async-signal-safe list).
    let maxDescriptor = min(getdtablesize(), 65_536)
    var fd: Int32 = -1
    let pid = forkpty(&fd, nil, nil, &window)
    guard pid >= 0 else {
      launch.free()
      throw POSIXError(.init(rawValue: errno) ?? .EIO)
    }
    if pid == 0 {
      // The agent sets SIG_IGN for SIGTERM/SIGINT (MacklApp.exitOnSignal), and ignored signals
      // survive execve: without this reset Ctrl+C never reaches programs in the shell.
      for number in 1..<NSIG { signal(number, SIG_DFL) }
      var empty = sigset_t()
      sigemptyset(&empty)
      sigprocmask(SIG_SETMASK, &empty, nil)
      // Close everything but stdio: otherwise the shell (and a tmux server that outlives the agent)
      // inherits the agent's listening socket and keeps port 47800 bound after the agent exits.
      var descriptor: Int32 = 3
      while descriptor < maxDescriptor {
        Darwin.close(descriptor)
        descriptor += 1
      }
      chdir(launch.directory)
      execve(launch.argv[0], launch.argv, launch.envp)
      _exit(127)
    }
    launch.free()
    let readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global())
    readSource.setEventHandler { [weak self, weak readSource] in
      self?.read(fd: fd, source: readSource, onOutput: onOutput, shouldResume: shouldResume)
    }
    readSource.setCancelHandler { Darwin.close(fd) }
    // Publish fd, pid and source together, so close() never sees an fd without its source.
    lock.lock()
    master = fd
    child = pid
    exited = false
    self.onExit = onExit
    source = readSource
    lock.unlock()
    readSource.resume()
    return Self.usesTmux(home.shell)
  }

  var isRunning: Bool {
    lock.lock()
    defer { lock.unlock() }
    return !exited && child > 0
  }

  func write(_ data: Data) {
    guard !data.isEmpty else { return }
    // Hold the lock across the syscall: close() clears `master` under it, so a write can never
    // land on an fd number the system has already reused for another file.
    // ponytail: a child that stops reading stdin can block write and with it close(); fine for a shell.
    lock.lock()
    defer { lock.unlock() }
    guard master >= 0 else { return }
    data.withUnsafeBytes { pointer in
      _ = Darwin.write(master, pointer.baseAddress, data.count)
    }
  }

  func resize(cols: Int, rows: Int) {
    lock.lock()
    defer { lock.unlock() }
    guard master >= 0 else { return }
    var window = winsize(ws_row: UInt16(rows), ws_col: UInt16(cols), ws_xpixel: 0, ws_ypixel: 0)
    _ = ioctl(master, TIOCSWINSZ, &window)
  }

  func close() {
    lock.lock()
    let fd = master
    let pid = child
    let active = !exited && pid > 0
    master = -1
    child = -1
    exited = true
    let readSource = source
    let wasPaused = paused
    paused = false
    source = nil
    timer?.cancel()
    timer = nil
    lock.unlock()
    readSource?.cancel()
    if wasPaused { readSource?.resume() }
    if fd >= 0, readSource == nil { Darwin.close(fd) }
    guard active else { return }
    kill(pid, SIGHUP)
    // Reap off the caller's thread: a child that ignores SIGHUP must not block the session.
    DispatchQueue.global().async {
      for _ in 0..<40 where waitpid(pid, nil, WNOHANG) == 0 { usleep(50_000) }
      if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
      Self.reap(pid)
    }
  }

  private func read(
    fd: Int32, source: DispatchSourceRead?, onOutput: @escaping @Sendable (Data) -> Bool,
    shouldResume: @escaping @Sendable () -> Bool
  ) {
    var buffer = [UInt8](repeating: 0, count: 32 * 1024)
    let count = Darwin.read(fd, &buffer, buffer.count)
    if count > 0 {
      if onOutput(Data(buffer[..<count])) { pause(source: source, shouldResume: shouldResume) }
      return
    }
    if count == 0 || errno == EIO { finish() }
  }

  private func pause(source: DispatchSourceRead?, shouldResume: @escaping @Sendable () -> Bool) {
    guard let source else { return }
    lock.lock()
    paused = true
    lock.unlock()
    source.suspend()
    let check = DispatchSource.makeTimerSource(queue: .global())
    check.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(50))
    check.setEventHandler { [weak self, weak source, weak check] in
      guard let self, let source, shouldResume() else { return }
      self.lock.lock()
      // close() already took the source and resumed it, or it is no longer this terminal's.
      guard self.paused, self.source === source else {
        self.lock.unlock()
        return
      }
      self.paused = false
      self.timer = nil
      self.lock.unlock()
      source.resume()
      check?.cancel()
    }
    lock.lock()
    timer = check
    lock.unlock()
    check.resume()
  }

  private func finish() {
    lock.lock()
    guard !exited else {
      lock.unlock()
      return
    }
    exited = true
    let fd = master
    let pid = child
    master = -1
    child = -1
    let callback = onExit
    let readSource = source
    let wasPaused = paused
    paused = false
    source = nil
    lock.unlock()
    readSource?.cancel()
    if wasPaused { readSource?.resume() }
    if fd >= 0, readSource == nil { Darwin.close(fd) }
    let status = Self.reap(pid)
    callback?(Self.exitCode(status))
  }

  private static func userInfo() -> (home: String, user: String, shell: String) {
    guard let entry = getpwuid(getuid()) else { return ("/tmp", "mackl", "/bin/sh") }
    return (
      String(cString: entry.pointee.pw_dir), String(cString: entry.pointee.pw_name),
      String(cString: entry.pointee.pw_shell)
    )
  }

  private struct LaunchPlan {
    let argv: [UnsafeMutablePointer<CChar>?]
    let envp: [UnsafeMutablePointer<CChar>?]
    let directory: UnsafeMutablePointer<CChar>

    func free() {
      (argv + envp).forEach { Darwin.free($0) }
      Darwin.free(directory)
    }
  }

  private static func launchPlan(home: (home: String, user: String, shell: String)) -> LaunchPlan {
    let environment = TerminalEnvironment.environment(
      home: home.home, user: home.user, shell: home.shell)
    let override = ProcessInfo.processInfo.environment["MACKL_TERM_SHELL"]
    let tmux = override == nil ? tmuxPath() : nil
    let path = override ?? tmux ?? home.shell
    let args =
      override != nil
      ? [path]
      : tmux != nil
        ? [path] + tmuxSessionArgs(testHome: ProcessInfo.processInfo.environment["MACKL_HOME"])
        : [path, "-l"]
    return LaunchPlan(
      argv: args.map { strdup($0) } + [nil],
      envp: environment.map { strdup("\($0.key)=\($0.value)") } + [nil],
      directory: strdup(home.home))
  }

  /// A test agent (MACKL_HOME set) gets its own tmux socket, so it never attaches to the user's live session.
  static func tmuxSessionArgs(testHome: String?) -> [String] {
    let socket = testHome.flatMap { $0.isEmpty ? nil : ["-S", "\($0)/tmux.sock"] } ?? []
    return socket + ["new-session", "-A", "-s", "mackl"]
  }

  private static func tmuxPath() -> String? {
    ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux"].first { access($0, X_OK) == 0 }
  }

  private static func usesTmux(_ shell: String) -> Bool {
    ProcessInfo.processInfo.environment["MACKL_TERM_SHELL"] == nil && tmuxPath() != nil
  }

  @discardableResult
  private static func reap(_ pid: pid_t) -> Int32 {
    var status: Int32 = 0
    while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
    return status
  }

  private static func exitCode(_ status: Int32) -> Int32 {
    status & 0x7F == 0 ? (status >> 8) & 0xFF : 128 + (status & 0x7F)
  }
}

import Foundation
import IOKit.ps
import IOKit.pwr_mgt

final class Power: @unchecked Sendable {
  private var assertion: IOPMAssertionID = 0
  private(set) var active = false
  private var sticky = false

  func keepAwake(_ on: Bool, sticky: Bool = false) {
    self.sticky = sticky
    if on, !active {
      let result = IOPMAssertionCreateWithName(
        kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
        IOPMAssertionLevel(kIOPMAssertionLevelOn),
        "Mackl streaming" as CFString,
        &assertion
      )
      active = result == kIOReturnSuccess
    } else if !on, active {
      releaseAssertion()
    }
  }

  func endSession() {
    if !sticky { releaseAssertion() }
    sticky = false
  }

  func displaySleep() {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    process.arguments = ["displaysleepnow"]
    try? process.run()
  }

  func lock() -> Bool {
    guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY),
      let symbol = dlsym(handle, "SACLockScreenImmediate")
    else {
      return false
    }
    typealias LockFunction = @convention(c) () -> Int32
    return unsafeBitCast(symbol, to: LockFunction.self)() == 0
  }

  func battery() -> (level: Int, charging: Bool) {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
      let first = list.first,
      let description = IOPSGetPowerSourceDescription(info, first)?.takeUnretainedValue()
        as? [String: Any]
    else {
      return (0, false)
    }
    let level = description[kIOPSCurrentCapacityKey as String] as? Int ?? 0
    let charging = description[kIOPSIsChargingKey as String] as? Bool ?? false
    return (level, charging)
  }

  private func releaseAssertion() {
    guard active else { return }
    IOPMAssertionRelease(assertion)
    active = false
  }
}

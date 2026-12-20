import Foundation

struct RateLimiter: Sendable {
  private(set) var failures: [Date] = []
  private(set) var refusedUntil: Date?
  private let now: @Sendable () -> Date

  init(now: @escaping @Sendable () -> Date = Date.init) {
    self.now = now
  }

  var allowed: Bool {
    guard let refusedUntil else { return true }
    return now() >= refusedUntil
  }

  mutating func failed() {
    let current = now()
    failures = failures.filter { current.timeIntervalSince($0) < 60 }
    failures.append(current)
    if failures.count >= 5 {
      refusedUntil = current.addingTimeInterval(60)
      failures.removeAll()
    }
  }

  mutating func succeeded() {
    failures.removeAll()
    refusedUntil = nil
  }
}

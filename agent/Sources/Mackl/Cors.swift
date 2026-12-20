import Foundation

enum Cors {
  static func allowed(_ origin: String?, origins: String? = nil) -> Bool {
    guard let origin, !origin.isEmpty else { return false }
    let values = (origins ?? ProcessInfo.processInfo.environment["MACKL_APP_ORIGINS"] ?? "https://mackl.palashlalwani.com").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    return values.contains(origin)
  }
}

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

enum QRCode {
  static func content(link: String) -> String {
    let origin =
      ProcessInfo.processInfo.environment["MACKL_APP_ORIGINS"]?.split(separator: ",")
      .first.map(String.init) ?? "https://mackl.palashlalwani.com"
    return "\(origin)/#add=\(percentEncode(link))"
  }

  static func image(for value: String, size: CGFloat = 240) -> NSImage? {
    guard let output = filter(value).outputImage else { return nil }
    let scale = max(1, floor(size / output.extent.width))
    let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: size, height: size))
  }

  static func terminal(link: String) -> String {
    guard let rep = bitmap(for: content(link: link)) else { return "QR unavailable\n\(link)" }
    let width = rep.pixelsWide
    let height = rep.pixelsHigh
    let quiet = 4
    let light = "\u{1b}[37;47m"
    let dark = "\u{1b}[30;40m"
    let upper = "\u{1b}[30;47m▀"
    let lower = "\u{1b}[37;40m▄"
    var out = ""
    for y in stride(from: -quiet, to: height + quiet, by: 2) {
      for x in -quiet..<(width + quiet) {
        let top = pixel(rep, x: x, y: y)
        let bottom = pixel(rep, x: x, y: y + 1)
        out += top ? (bottom ? dark + " " : upper) : (bottom ? lower : light + " ")
      }
      out += "\u{1b}[0m\n"
    }
    return out + link
  }

  private static func filter(_ value: String) -> CIFilter {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(value.utf8)
    filter.correctionLevel = "M"
    return filter
  }

  private static func bitmap(for value: String) -> NSBitmapImageRep? {
    guard let output = filter(value).outputImage,
      let cg = CIContext().createCGImage(output, from: output.extent)
    else { return nil }
    return NSBitmapImageRep(cgImage: cg)
  }

  private static func pixel(_ rep: NSBitmapImageRep, x: Int, y: Int) -> Bool {
    guard x >= 0, y >= 0, x < rep.pixelsWide, y < rep.pixelsHigh,
      let color = rep.colorAt(x: x, y: y)
    else { return false }
    return color.redComponent < 0.5
  }

  private static func percentEncode(_ value: String) -> String {
    value.utf8.map { byte in
      if (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57)
        || byte == 45 || byte == 46 || byte == 95 || byte == 126
      {
        return String(UnicodeScalar(byte))
      }
      return String(format: "%%%02X", byte)
    }.joined()
  }
}

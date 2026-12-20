import Foundation

enum StaticFiles {
  static func path(for rawPath: String, root: URL) -> URL? {
    guard let decoded = rawPath.removingPercentEncoding else { return nil }
    let relative = decoded == "/" ? "index.html" : String(decoded.drop(while: { $0 == "/" }))
    guard !relative.isEmpty, !relative.contains("\\"),
      !relative.split(separator: "/").contains("..")
    else { return nil }
    let rootURL = root.standardizedFileURL
    let file = rootURL.appendingPathComponent(relative).standardizedFileURL
    guard file.path.hasPrefix(rootURL.path + "/") else { return nil }
    return file
  }

  static func contentType(_ extension: String) -> String {
    switch `extension`.lowercased() {
    case "html": return "text/html; charset=utf-8"
    case "js": return "text/javascript; charset=utf-8"
    case "css": return "text/css; charset=utf-8"
    case "svg": return "image/svg+xml"
    case "json": return "application/json"
    case "webmanifest": return "application/manifest+json"
    case "png": return "image/png"
    default: return "application/octet-stream"
    }
  }
}

struct Hello: Decodable {
  let token: String
  let client: Client
  struct Client: Decodable { let ua: String }
}

struct SignallingMessage: Decodable {
  let type: String
  let sdp: String?
  let candidate: String?
  let sdpMid: String?
  let sdpMLineIndex: Int32?
  let t: Int64?
}

enum TerminalMessage: Decodable, Equatable, Sendable {
  case open(cols: Int, rows: Int)
  case input(String)
  case size(cols: Int, rows: Int)
  enum Keys: String, CodingKey { case t, cols, rows, s }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    let type = try c.decode(String.self, forKey: .t)
    func dimensions() throws -> (Int, Int) {
      let cols = try c.decode(Int.self, forKey: .cols)
      let rows = try c.decode(Int.self, forKey: .rows)
      guard (2...500).contains(cols), (2...500).contains(rows) else {
        throw DecodingError.dataCorruptedError(
          forKey: .cols, in: c, debugDescription: "invalid terminal size")
      }
      return (cols, rows)
    }
    switch type {
    case "open":
      let value = try dimensions()
      self = .open(cols: value.0, rows: value.1)
    case "size":
      let value = try dimensions()
      self = .size(cols: value.0, rows: value.1)
    case "in":
      let value = try c.decode(String.self, forKey: .s)
      guard value.utf8.count <= 64 * 1024 else {
        throw DecodingError.dataCorruptedError(
          forKey: .s, in: c, debugDescription: "terminal input too long")
      }
      self = .input(value)
    default:
      throw DecodingError.dataCorruptedError(
        forKey: .t, in: c, debugDescription: "unknown terminal message")
    }
  }
}

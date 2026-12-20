import Foundation
import HTTPTypes
import Hummingbird
import NIOCore

enum FileDirectory: String, CaseIterable, Sendable {
  case downloads, desktop
}

struct ListedFile: Sendable {
  let directory: FileDirectory
  let name: String
  let size: Int
  let mtime: TimeInterval
}

enum Files {
  static let maxUploadBytes = 500 * 1024 * 1024

  static func sanitize(_ name: String) -> String {
    var value =
      name.split(separator: "/", omittingEmptySubsequences: true).last.map(String.init) ?? name
    value = String(value.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F })
    if value.isEmpty || value.first == "." { value = "upload" }
    var result = ""
    var bytes = 0
    for scalar in value.unicodeScalars {
      let count = String(scalar).utf8.count
      if bytes + count > 200 { break }
      result.append(Character(String(scalar)))
      bytes += count
    }
    return result.isEmpty ? "upload" : result
  }

  static func root(for directory: FileDirectory) -> URL {
    let base =
      ProcessInfo.processInfo.environment["MACKL_HOME"].map(URL.init(fileURLWithPath:))
      ?? FileManager.default.homeDirectoryForCurrentUser
    return base.appendingPathComponent(
      directory == .downloads ? "Downloads" : "Desktop", isDirectory: true)
  }

  static func listing() -> [ListedFile] {
    let manager = FileManager.default
    return FileDirectory.allCases.flatMap { directory -> [ListedFile] in
      guard let names = try? manager.contentsOfDirectory(atPath: root(for: directory).path) else {
        return []
      }
      return names.compactMap { name -> ListedFile? in
        guard !name.isEmpty, name.first != "." else { return nil }
        let url = root(for: directory).appendingPathComponent(name)
        guard
          let values = try? url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
          ]),
          values.isRegularFile == true, values.isSymbolicLink != true
        else { return nil }
        return ListedFile(
          directory: directory, name: name, size: values.fileSize ?? 0,
          mtime: values.contentModificationDate?.timeIntervalSince1970 ?? 0)
      }
    }.sorted { $0.mtime > $1.mtime }.prefix(200).map { $0 }
  }

  static func lookup(directory: FileDirectory, name: String) -> URL? {
    guard listing().contains(where: { $0.directory == directory && $0.name == name }) else {
      return nil
    }
    return root(for: directory).appendingPathComponent(name)
  }

  static func uniqueName(_ name: String, in directory: FileDirectory) -> String {
    let manager = FileManager.default
    let folder = root(for: directory)
    if !manager.fileExists(atPath: folder.appendingPathComponent(name).path) { return name }
    let ext = (name as NSString).pathExtension
    let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
    var index = 1
    while true {
      let candidate = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
      if !manager.fileExists(atPath: folder.appendingPathComponent(candidate).path) {
        return candidate
      }
      index += 1
    }
  }

  static func upload(name: String, body: RequestBody) async -> (HTTPResponse.Status, [String: Any])
  {
    let folder = root(for: .downloads)
    let manager = FileManager.default
    do {
      try manager.createDirectory(at: folder, withIntermediateDirectories: true)
      let finalName = uniqueName(sanitize(name), in: .downloads)
      let temporary = folder.appendingPathComponent(".mackl-upload-\(UUID().uuidString)")
      manager.createFile(atPath: temporary.path, contents: nil)
      defer { try? manager.removeItem(at: temporary) }
      let handle = try FileHandle(forWritingTo: temporary)
      defer { try? handle.close() }
      var total = 0
      for try await var buffer in body {
        total += buffer.readableBytes
        if total > maxUploadBytes { return (.contentTooLarge, ["error": "file too large"]) }
        guard let data = buffer.readData(length: buffer.readableBytes) else { continue }
        try handle.write(contentsOf: data)
      }
      try handle.close()
      try manager.moveItem(at: temporary, to: folder.appendingPathComponent(finalName))
      return (.ok, ["saved": finalName])
    } catch {
      return (.internalServerError, ["error": "upload failed"])
    }
  }

  static func response(for url: URL) -> Response? {
    guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
      values.isRegularFile == true,
      let size = values.fileSize
    else { return nil }
    let name = url.lastPathComponent.replacingOccurrences(of: "\"", with: "")
    var headers: HTTPFields = [.contentType: StaticFiles.contentType(url.pathExtension)]
    headers[.contentDisposition] = "attachment; filename=\"\(name)\""
    return Response(
      status: .ok, headers: headers,
      body: ResponseBody(contentLength: size) { writer in
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
          try await writer.write(ByteBuffer(bytes: data))
        }
        try await writer.finish(nil)
      })
  }
}

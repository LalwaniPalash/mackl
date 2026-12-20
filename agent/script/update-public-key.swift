import CryptoKit
import Foundation

let value = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let data = Data(base64Encoded: value.trimmingCharacters(in: .whitespacesAndNewlines))!
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: data)
print(key.publicKey.rawRepresentation.base64EncodedString())

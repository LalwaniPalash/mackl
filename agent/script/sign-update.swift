import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count == 3, let privateData = Data(base64Encoded: try String(contentsOfFile: args[2]).trimmingCharacters(in: .whitespacesAndNewlines)) else { exit(2) }
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: privateData)
let manifest = try Data(contentsOf: URL(fileURLWithPath: args[1]))
try key.signature(for: manifest).base64EncodedData().write(to: URL(fileURLWithPath: args[1] + ".sig"))
print(key.publicKey.rawRepresentation.base64EncodedString())

import CryptoKit
import Foundation

guard CommandLine.arguments.count == 4 else {
    fputs("usage: sign_update.swift <private-key-base64-file> <input> <output.sig>\n", stderr)
    exit(2)
}
let keyPath = CommandLine.arguments[1]
let inputPath = CommandLine.arguments[2]
let outputPath = CommandLine.arguments[3]
let keyText = try String(contentsOfFile: keyPath, encoding: .utf8)
    .trimmingCharacters(in: .whitespacesAndNewlines)
guard let keyData = Data(base64Encoded: keyText),
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: keyData) else {
    fputs("bad signing key\n", stderr)
    exit(3)
}
let data = try Data(contentsOf: URL(fileURLWithPath: inputPath))
let signature = try key.signature(for: data)
try signature.base64EncodedString().write(toFile: outputPath, atomically: true, encoding: .utf8)
print("signed")

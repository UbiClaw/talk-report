import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    fputs(message + "\n", stderr)
    exit(1)
}

final class EnclosureReader: NSObject, XMLParserDelegate {
    let url: String
    var enclosures: [(signature: String, length: Int)] = []

    init(url: String) { self.url = url }

    func parser(
        _ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        guard element == "enclosure", attributes["url"] == url,
              let signature = attributes["sparkle:edSignature"],
              let length = attributes["length"].flatMap(Int.init) else { return }
        enclosures.append((signature, length))
    }
}

guard CommandLine.arguments.count == 5 else {
    fail("Usage: swift scripts/verify-update.swift PUBLIC_KEY FEED DMG DOWNLOAD_URL")
}
let keyText = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
    .trimmingCharacters(in: .whitespacesAndNewlines)
guard let rawKey = Data(base64Encoded: keyText) else { fail("Invalid public key") }
let key = try Curve25519.Signing.PublicKey(rawRepresentation: rawKey)
let feed = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
guard let text = String(data: feed, encoding: .utf8) else { fail("Invalid appcast encoding") }
let pattern = #"<!-- sparkle-signatures:\s*edSignature: ([A-Za-z0-9+/=]+)\s*length: ([0-9]+)\s*-->\s*\z"#
let regex = try NSRegularExpression(pattern: pattern)
guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
      let signatureRange = Range(match.range(at: 1), in: text),
      let lengthRange = Range(match.range(at: 2), in: text),
      let commentRange = Range(match.range, in: text),
      let signature = Data(base64Encoded: String(text[signatureRange])),
      let length = Int(text[lengthRange]), length > 0,
      length == text[..<commentRange.lowerBound].utf8.count,
      key.isValidSignature(signature, for: feed.prefix(length)) else {
    fail("Invalid update feed signature")
}

let archive = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3]), options: .mappedIfSafe)
let reader = EnclosureReader(url: CommandLine.arguments[4])
let parser = XMLParser(data: Data(feed.prefix(length)))
parser.delegate = reader
guard parser.parse(), reader.enclosures.count == 1, let enclosure = reader.enclosures.first,
      enclosure.length == archive.count, let archiveSignature = Data(base64Encoded: enclosure.signature),
      key.isValidSignature(archiveSignature, for: archive) else {
    fail("Invalid update archive signature or enclosure")
}
print("Verified the signed appcast and DMG using the pinned public key")

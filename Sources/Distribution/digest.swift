import Foundation
import Primitives
#if canImport(CryptoKit)
import CryptoKit
#endif

/// A SHA-256 digest as 64 lowercase hexadecimal characters: what the index and `latest` record
/// for every archive, and what `shasum -a 256` prints.
public struct SHA256Digest: CodableInvariant, Sendable, Hashable, CustomStringConvertible {
    public let raw: String

    public init(_ raw: String) throws(InvarianceFailure) {
        try Invariance([
            .length.min(64),
            .length.max(64),
            .predicate(
                where: { value in
                    value.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
                },
                on_failure: { _ in InvarianceViolation(DigestViolation()) }
            ),
        ]).require(raw)
        self.raw = raw
    }

    #if canImport(CryptoKit)
    /// The digest of `data`.
    public static func of(_ data: Data) -> SHA256Digest {
        let hex = SHA256.hash(data: data).map { byte in
            let text = String(byte, radix: 16)
            return byte < 16 ? "0" + text : text
        }.joined()
        // 32 bytes as two lowercase hex digits each: always valid.
        return try! SHA256Digest(hex)
    }
    #endif

    public var description: String { raw }
}

struct DigestViolation: InvarianceReason {
    let code: InvarianceCode = .custom("distribution.sha256")
    let message = "A SHA-256 digest is 64 lowercase hexadecimal characters."
}

import Foundation
import Primitives

/// A project on a distribution server: what a client installs by name. Lowercase ASCII letters, digits,
/// `-` and `_`, starting with a letter or digit, at most 64 characters; it is a directory name
/// on the server and in the client's store.
public struct ProjectName: CodableInvariant, Sendable, Hashable, Comparable, CustomStringConvertible {
    public let raw: String

    public init(_ raw: String) throws(InvarianceFailure) {
        try Invariance([
            .length.min(1),
            .length.max(64),
            .predicate(
                where: { value in
                    guard let first = value.unicodeScalars.first, DistributionCharacters.lowerAlphanumeric(first) else {
                        return false
                    }
                    return value.unicodeScalars.allSatisfy {
                        DistributionCharacters.lowerAlphanumeric($0) || $0 == "-" || $0 == "_"
                    }
                },
                on_failure: { _ in InvarianceViolation(DistributionNameViolation.project) }
            ),
        ]).require(raw)
        self.raw = raw
    }

    public var description: String { raw }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.raw < rhs.raw }
}

/// A file a release installs on `PATH`: an executable product or a link to one. ASCII letters,
/// digits, `.`, `-` and `_`, not starting with `.` or `-`, at most 128 characters; never a path.
public struct ProductName: CodableInvariant, Sendable, Hashable, Comparable, CustomStringConvertible {
    public let raw: String

    public init(_ raw: String) throws(InvarianceFailure) {
        try Invariance([
            .length.min(1),
            .length.max(128),
            .predicate(
                where: { value in
                    guard let first = value.unicodeScalars.first, first != ".", first != "-" else {
                        return false
                    }
                    return value.unicodeScalars.allSatisfy {
                        DistributionCharacters.alphanumeric($0) || $0 == "." || $0 == "-" || $0 == "_"
                    }
                },
                on_failure: { _ in InvarianceViolation(DistributionNameViolation.product) }
            ),
        ]).require(raw)
        self.raw = raw
    }

    public var description: String { raw }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.raw < rhs.raw }
}

/// A path inside the distribution tree, relative to its root (`offers/1.4.0/offers-darwin-arm64.tar.gz`):
/// `/`-separated components of the characters a `ProductName` allows, never empty, `.` or `..`.
public struct ArtifactPath: CodableInvariant, Sendable, Hashable, CustomStringConvertible {
    public let raw: String

    public init(_ raw: String) throws(InvarianceFailure) {
        try Invariance([
            .length.min(1),
            .length.max(512),
            .predicate(
                where: { value in
                    let components = value.split(separator: "/", omittingEmptySubsequences: false)
                    return components.allSatisfy { component in
                        !component.isEmpty && component != "." && component != ".."
                            && component.unicodeScalars.allSatisfy {
                                DistributionCharacters.alphanumeric($0) || $0 == "." || $0 == "-" || $0 == "_"
                            }
                    }
                },
                on_failure: { _ in InvarianceViolation(DistributionNameViolation.path) }
            ),
        ]).require(raw)
        self.raw = raw
    }

    public var components: [String] {
        raw.split(separator: "/").map(String.init)
    }

    public var description: String { raw }
}

enum DistributionCharacters {
    static func lowerAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
    }

    static func alphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        lowerAlphanumeric(scalar) || ("A"..."Z").contains(scalar)
    }
}

enum DistributionNameViolation: InvarianceReason {
    case project
    case product
    case path

    var code: InvarianceCode {
        switch self {
        case .project: .custom("distribution.project_name")
        case .product: .custom("distribution.product_name")
        case .path: .custom("distribution.artifact_path")
        }
    }

    var message: String {
        switch self {
        case .project:
            "A project name has lowercase letters, digits, - and _, starts with a letter or digit, and has at most 64 characters."
        case .product:
            "A product name has letters, digits, ., - and _, doesn't start with . or -, and has at most 128 characters."
        case .path:
            "An artifact path is relative: /-separated names of letters, digits, ., - and _, none empty, . or .."
        }
    }
}

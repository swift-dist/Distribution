import Foundation
import Primitives
import Version

/// A released version as a distribution tree writes it: bare `major.minor.patch`, the release tag's name
/// (`sbm release`, `ReleaseTag`). A leading `v` is refused, so one version has one spelling.
public struct PublishedVersion: CodableInvariant, Sendable, Hashable, Comparable, CustomStringConvertible {
    public typealias Raw = String

    public let raw: String
    public let semantic: ObjectVersion

    public init(_ raw: String) throws(InvarianceFailure) {
        try Invariance([
            .predicate(
                where: { value in
                    !value.hasPrefix("v") && ReleaseTag.version(of: value).map(ReleaseTag.name(for:)) == value
                },
                on_failure: { _ in InvarianceViolation(DistributionVersionViolation.release) }
            ),
        ]).require(raw)
        guard let semantic = ReleaseTag.version(of: raw) else {
            throw InvarianceFailure(InvarianceViolation(DistributionVersionViolation.release))
        }
        self.raw = raw
        self.semantic = semantic
    }

    public init(_ version: ObjectVersion) {
        raw = ReleaseTag.name(for: version)
        semantic = version
    }

    public var description: String { raw }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.semantic < rhs.semantic }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.semantic == rhs.semantic }

    public func hash(into hasher: inout Hasher) { hasher.combine(semantic) }
}

/// An operating-system version (`26.0`, `13.0.1`): what a binary needs at least. Written as
/// `major.minor` or `major.minor.patch`; compared numerically.
public struct PlatformVersion: CodableInvariant, Sendable, Hashable, Comparable, CustomStringConvertible {
    public typealias Raw = String

    public let raw: String
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(_ raw: String) throws(InvarianceFailure) {
        guard let parts = Self.parts(raw) else {
            throw InvarianceFailure(InvarianceViolation(DistributionVersionViolation.platform))
        }
        self.raw = raw
        (major, minor, patch) = parts
    }

    public init(major: Int, minor: Int = 0, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
        raw = patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)"
    }

    /// The `xxxx.yy.zz` nibble encoding of Mach-O load commands (`LC_BUILD_VERSION` minos).
    public init(machO encoded: UInt32) {
        self.init(
            major: Int(encoded >> 16),
            minor: Int((encoded >> 8) & 0xFF),
            patch: Int(encoded & 0xFF)
        )
    }

    public var description: String { raw }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) == (rhs.major, rhs.minor, rhs.patch)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(major)
        hasher.combine(minor)
        hasher.combine(patch)
    }

    private static func parts(_ raw: String) -> (Int, Int, Int)? {
        let pieces = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(pieces.count),
              pieces.allSatisfy({ !$0.isEmpty && $0.count <= 5 && $0.allSatisfy { $0.isASCII && $0.isNumber } })
        else { return nil }
        let numbers = pieces.compactMap { Int($0) }
        guard numbers.count == pieces.count else { return nil }
        return (numbers[0], numbers[1], numbers.count == 3 ? numbers[2] : 0)
    }
}

enum DistributionVersionViolation: InvarianceReason {
    case release
    case platform

    var code: InvarianceCode {
        switch self {
        case .release: .custom("distribution.release_version")
        case .platform: .custom("distribution.platform_version")
        }
    }

    var message: String {
        switch self {
        case .release: "A release version is major.minor.patch with no leading v (1.4.0)."
        case .platform: "A platform version is major.minor or major.minor.patch (26.0)."
        }
    }
}

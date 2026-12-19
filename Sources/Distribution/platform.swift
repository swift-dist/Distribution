import Foundation

/// What an artifact runs on: operating system and architecture, as a distribution tree names them in
/// file names and the index (`darwin-arm64`).
public enum Platform: String, Codable, Sendable, Hashable, CaseIterable, Comparable, CustomStringConvertible {
    case darwin_arm64 = "darwin-arm64"
    case darwin_x86_64 = "darwin-x86_64"
    case linux_arm64 = "linux-arm64"
    case linux_x86_64 = "linux-x86_64"

    public enum System: String, Sendable { case darwin, linux }

    public var system: System {
        switch self {
        case .darwin_arm64, .darwin_x86_64: .darwin
        case .linux_arm64, .linux_x86_64: .linux
        }
    }

    /// The platform this process runs on; nil where no builds exist.
    public static var current: Platform? {
        #if os(macOS) && arch(arm64)
        return .darwin_arm64
        #elseif os(macOS) && arch(x86_64)
        return .darwin_x86_64
        #elseif os(Linux) && arch(arm64)
        return .linux_arm64
        #elseif os(Linux) && arch(x86_64)
        return .linux_x86_64
        #else
        return nil
        #endif
    }

    public var description: String { rawValue }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// What a project installs: command-line tools linked onto `PATH`, or (later) an app
/// bundle in `~/Applications`.
public enum ProjectKind: String, Codable, Sendable, Hashable {
    case tool
    case app
}

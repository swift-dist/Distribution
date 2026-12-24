/// A script a release carries for the machine that installs it, in the archive as
/// `hooks/before` or `hooks/after`: published, versioned and checksummed with the release.
public enum InstallHook: String, Codable, Sendable, Hashable, CaseIterable {
    /// Before anything on the machine changes; when it fails, nothing is installed.
    case before
    /// Once the release is in place; when it fails, the release stays installed.
    case after

    /// Where the script is in the archive.
    public var path: String { "hooks/\(rawValue)" }
}

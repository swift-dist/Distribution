import Foundation

/// `<project>/latest`: one line per platform, `<platform> <version> <sha256> <path>`, the newest
/// release for that platform. `install.sh` reads it with `sh` alone, so the format stays this.
public enum LatestFile {
    public static let fileName = "latest"

    public struct Entry: Sendable, Hashable {
        public let platform: Platform
        public let version: PublishedVersion
        public let sha256: SHA256Digest
        public let path: ArtifactPath

        public init(platform: Platform, version: PublishedVersion, sha256: SHA256Digest, path: ArtifactPath) {
            self.platform = platform
            self.version = version
            self.sha256 = sha256
            self.path = path
        }

        public var line: String {
            "\(platform.rawValue) \(version.raw) \(sha256.raw) \(path.raw)"
        }
    }

    /// The entries for a project, sorted by platform.
    public static func entries(for project: Project) -> [Entry] {
        Platform.allCases.compactMap { platform in
            project.latest(for: platform).map {
                Entry(platform: platform, version: $0.release.version, sha256: $0.artifact.sha256, path: $0.artifact.path)
            }
        }
    }

    public static func render(_ entries: [Entry]) -> String {
        entries.map(\.line).map { $0 + "\n" }.joined()
    }

    public static func parse(_ text: String) throws -> [Entry] {
        try text.split(whereSeparator: \.isNewline).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            let fields = trimmed.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard fields.count == 4, let platform = Platform(rawValue: fields[0]) else {
                throw DistributionError.malformed_latest_line(String(line))
            }
            do {
                return Entry(
                    platform: platform,
                    version: try PublishedVersion(fields[1]),
                    sha256: try SHA256Digest(fields[2]),
                    path: try ArtifactPath(fields[3])
                )
            } catch {
                throw DistributionError.malformed_latest_line(String(line))
            }
        }
    }
}

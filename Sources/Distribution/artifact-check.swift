import Foundation

/// The checks `sbm publish` runs on every binary before it packs it, so nobody
/// installs something that can't start on their machine.
public enum ArtifactCheck {
    public struct Requirements: Sendable, Equatable {
        public let platform: Platform
        /// The oldest system the binary must run on.
        public let minimum: PlatformVersion

        public init(platform: Platform, minimum: PlatformVersion) {
            self.platform = platform
            self.minimum = minimum
        }
    }

    public enum Violation: Sendable, Hashable, CustomStringConvertible {
        case unsupported_platform(Platform)
        case missing_architecture(Platform, found: [String])
        case not_executable(String)
        case wrong_platform(String)
        case minimum_unknown
        case minimum_too_new(found: PlatformVersion, allowed: PlatformVersion)
        case foreign_library(String)
        case resource_bundle(String)

        public var description: String {
            switch self {
            case .unsupported_platform(let platform):
                "\(platform) binaries can't be checked yet (Mach-O only)."
            case .missing_architecture(let platform, let found):
                "No \(platform) slice (found: \(found.isEmpty ? "none" : found.joined(separator: ", ")))."
            case .not_executable(let type):
                "It's a \(type), not an executable."
            case .wrong_platform(let platform):
                "Built for \(platform), not macOS."
            case .minimum_unknown:
                "No LC_BUILD_VERSION: the minimum macOS is unknown."
            case .minimum_too_new(let found, let allowed):
                "Needs macOS \(found), newer than the allowed \(allowed): lower the platforms floor in Package.swift."
            case .foreign_library(let library):
                "Links \(library), which isn't part of macOS: another Mac won’t have it."
            case .resource_bundle(let bundle):
                "Uses the resource bundle \(bundle), which a single-file install leaves behind."
            }
        }
    }

    /// Libraries every macOS has: `/usr/lib` and `/System/Library`. A Swift back-deployment
    /// library (`@rpath/libswift*.dylib`) counts when the binary also searches `/usr/lib/swift`.
    public static func violations(
        of image: MachOImage,
        requirements: Requirements
    ) -> [Violation] {
        let architectures: [MachOImage.Architecture]
        switch requirements.platform {
        case .darwin_arm64: architectures = [.arm64, .arm64e]
        case .darwin_x86_64: architectures = [.x86_64]
        case .linux_arm64, .linux_x86_64: return [.unsupported_platform(requirements.platform)]
        }
        guard let slice = image.slices.first(where: { architectures.contains($0.architecture) }) else {
            return [.missing_architecture(requirements.platform, found: image.slices.map(\.architecture.description))]
        }

        var found: [Violation] = []
        if slice.fileType != .executable {
            found.append(.not_executable(slice.fileType.description))
        }
        switch (slice.platform, slice.minimum) {
        case (nil, _), (_, nil):
            found.append(.minimum_unknown)
        case (.some(let platform), .some(let minimum)):
            if platform != .macos {
                found.append(.wrong_platform(platform.description))
            } else if minimum > requirements.minimum {
                found.append(.minimum_too_new(found: minimum, allowed: requirements.minimum))
            }
        }
        let searchesSystemSwift = slice.runPaths.contains("/usr/lib/swift")
        for library in slice.libraries where !isSystemLibrary(library, searchesSystemSwift: searchesSystemSwift) {
            found.append(.foreign_library(library))
        }
        return found
    }

    static func isSystemLibrary(_ library: String, searchesSystemSwift: Bool) -> Bool {
        if library.hasPrefix("/usr/lib/") || library.hasPrefix("/System/Library/") {
            return true
        }
        if searchesSystemSwift, library.hasPrefix("@rpath/libswift"), library.hasSuffix(".dylib"),
           !library.dropFirst("@rpath/".count).contains("/") {
            return true
        }
        return false
    }

    /// The resource bundles among `candidates` (`Package_Target`, the name SwiftPM gives a
    /// target's `.bundle`) that the binary names: SwiftPM's generated `Bundle.module` accessor
    /// embeds that name, so a binary that can load the bundle contains it.
    public static func referencedBundles(
        _ candidates: [String],
        in binary: Data
    ) -> [String] {
        candidates.filter { name in
            !name.isEmpty && binary.range(of: Data(name.utf8)) != nil
        }.sorted()
    }
}

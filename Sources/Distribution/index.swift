import Foundation
import Primitives

/// One archive of a release for one platform.
public struct Artifact: Codable, Sendable, Hashable {
    public let platform: Platform
    /// Relative to the distribution tree's root.
    public let path: ArtifactPath
    public let sha256: SHA256Digest
    /// Bytes of the archive.
    public let size: Int
    /// The executables in the archive's `bin/`, each linked onto `PATH` under its own name.
    public let products: [ProductName]
    /// Extra names on `PATH` for a product (a short alias of a long tool name).
    public let links: [Link]
    /// Resource bundles in `bin/` beside the products (`Package_Target.bundle`, what SwiftPM's
    /// `Bundle.module` looks for next to the executable `Bundle.main` names). A client links them
    /// into the same directory as the products, so they're found through the product's link.
    public let resources: [ProductName]
    /// Executables in `bin/` that a client installs only when asked to, with the resource bundles
    /// only they load. Clients that predate extras ignore the field.
    public let extras: [ProductName]
    /// App bundles in `Applications/` (`Agentic.app`), installed into the user's Applications
    /// folder rather than linked onto `PATH`.
    public let apps: [ProductName]
    /// The scripts the archive carries for the installing machine, in running order.
    public let hooks: [InstallHook]
    /// The oldest operating-system version the products run on.
    public let minimum: PlatformVersion?

    public struct Link: Codable, Sendable, Hashable {
        public let name: ProductName
        public let target: ProductName

        public init(name: ProductName, target: ProductName) {
            self.name = name
            self.target = target
        }
    }

    public init(
        platform: Platform,
        path: ArtifactPath,
        sha256: SHA256Digest,
        size: Int,
        products: [ProductName],
        links: [Link] = [],
        resources: [ProductName] = [],
        extras: [ProductName] = [],
        apps: [ProductName] = [],
        hooks: [InstallHook] = [],
        minimum: PlatformVersion?
    ) throws(DistributionError) {
        guard !products.isEmpty || !apps.isEmpty else { throw .no_products(path) }
        for resource in resources where !resource.raw.hasSuffix(".bundle") {
            throw .resource_not_a_bundle(resource)
        }
        for app in apps where !app.raw.hasSuffix(".app") {
            throw .app_not_an_app(app)
        }
        guard Set(apps).count == apps.count else { throw .duplicate_names(path) }
        let names = products + links.map(\.name) + resources + extras
        guard Set(names).count == names.count else { throw .duplicate_names(path) }
        for link in links where !products.contains(link.target) {
            throw .link_without_target(link.name, link.target)
        }
        guard size >= 0 else { throw .negative_size(path) }
        self.platform = platform
        self.path = path
        self.sha256 = sha256
        self.size = size
        self.products = products
        self.links = links
        self.resources = resources
        self.extras = extras
        self.apps = apps
        self.hooks = InstallHook.allCases.filter(hooks.contains)
        self.minimum = minimum
    }

    /// The extras that are commands, without their resource bundles.
    public var extraProducts: [ProductName] {
        extras.filter { !$0.raw.hasSuffix(".bundle") }
    }

    /// Every name the artifact puts in the bin directory by itself: products, links, then
    /// resource bundles. Extras come on top, for those who ask.
    public var installedNames: [ProductName] {
        products + links.map(\.name) + resources
    }

    private enum CodingKeys: String, CodingKey {
        case platform, path, sha256, size, products, links, resources, extras, apps, hooks, minimum
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            platform: container.decode(Platform.self, forKey: .platform),
            path: container.decode(ArtifactPath.self, forKey: .path),
            sha256: container.decode(SHA256Digest.self, forKey: .sha256),
            size: container.decode(Int.self, forKey: .size),
            products: container.decode([ProductName].self, forKey: .products),
            links: container.decodeIfPresent([Link].self, forKey: .links) ?? [],
            resources: container.decodeIfPresent([ProductName].self, forKey: .resources) ?? [],
            extras: container.decodeIfPresent([ProductName].self, forKey: .extras) ?? [],
            apps: container.decodeIfPresent([ProductName].self, forKey: .apps) ?? [],
            // a hook this build doesn't know is left out: one release can't make the index unreadable
            hooks: (container.decodeIfPresent([String].self, forKey: .hooks) ?? []).compactMap(InstallHook.init(rawValue:)),
            minimum: container.decodeIfPresent(PlatformVersion.self, forKey: .minimum)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(platform, forKey: .platform)
        try container.encode(path, forKey: .path)
        try container.encode(sha256, forKey: .sha256)
        try container.encode(size, forKey: .size)
        try container.encode(products, forKey: .products)
        if !links.isEmpty { try container.encode(links, forKey: .links) }
        if !resources.isEmpty { try container.encode(resources, forKey: .resources) }
        if !extras.isEmpty { try container.encode(extras, forKey: .extras) }
        if !apps.isEmpty { try container.encode(apps, forKey: .apps) }
        if !hooks.isEmpty { try container.encode(hooks, forKey: .hooks) }
        try container.encodeIfPresent(minimum, forKey: .minimum)
    }
}

/// One published version of a project: at least one artifact, one per platform.
public struct Release: Codable, Sendable, Hashable {
    public let version: PublishedVersion
    /// The git commit the release was built from.
    public let commit: String
    public let published: Date
    /// Sorted by platform.
    public let artifacts: [Artifact]
    /// What changed since the previous release: commit subjects, newest first. Empty for
    /// releases published before notes existed.
    public let notes: [String]
    /// Products with a manual (`<product> help --json`), stored as `manual/<product>.json` in the
    /// release directory. Sorted; empty for releases without manuals.
    public let manuals: [ProductName]

    public init(
        version: PublishedVersion,
        commit: String,
        published: Date,
        artifacts: [Artifact],
        notes: [String] = [],
        manuals: [ProductName] = []
    ) throws(DistributionError) {
        guard !artifacts.isEmpty else { throw .no_artifacts(version) }
        let platforms = artifacts.map(\.platform)
        guard Set(platforms).count == platforms.count else { throw .duplicate_platforms(version) }
        guard commit.count >= 7, commit.count <= 64, commit.allSatisfy(\.isHexDigit) else {
            throw .invalid_commit(commit)
        }
        self.version = version
        self.commit = commit
        self.published = published
        self.artifacts = artifacts.sorted { $0.platform < $1.platform }
        self.notes = notes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        self.manuals = Array(Set(manuals)).sorted()
    }

    public func artifact(for platform: Platform) -> Artifact? {
        artifacts.first { $0.platform == platform }
    }

    private enum CodingKeys: String, CodingKey {
        case version, commit, published, artifacts, notes, manuals
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            version: container.decode(PublishedVersion.self, forKey: .version),
            commit: container.decode(String.self, forKey: .commit),
            published: container.decode(Date.self, forKey: .published),
            artifacts: container.decode([Artifact].self, forKey: .artifacts),
            notes: container.decodeIfPresent([String].self, forKey: .notes) ?? [],
            manuals: container.decodeIfPresent([ProductName].self, forKey: .manuals) ?? []
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(commit, forKey: .commit)
        try container.encode(published, forKey: .published)
        try container.encode(artifacts, forKey: .artifacts)
        if !notes.isEmpty { try container.encode(notes, forKey: .notes) }
        if !manuals.isEmpty { try container.encode(manuals, forKey: .manuals) }
    }
}

/// A project in the index: its newest summary and every published release, newest first.
public struct Project: Codable, Sendable, Hashable {
    public let name: ProjectName
    public let summary: String
    public let kind: ProjectKind
    /// Newest first; never empty, no version twice.
    public let releases: [Release]

    public init(
        name: ProjectName,
        summary: String,
        kind: ProjectKind,
        releases: [Release]
    ) throws(DistributionError) {
        guard !releases.isEmpty else { throw .no_releases(name) }
        let versions = releases.map(\.version)
        guard Set(versions).count == versions.count else { throw .duplicate_versions(name) }
        self.name = name
        self.summary = summary
        self.kind = kind
        self.releases = releases.sorted { $0.version > $1.version }
    }

    public var latest: Release { releases[0] }

    public func release(_ version: PublishedVersion) -> Release? {
        releases.first { $0.version == version }
    }

    /// The newest release with an artifact for `platform`.
    public func latest(for platform: Platform) -> (release: Release, artifact: Artifact)? {
        for release in releases {
            if let artifact = release.artifact(for: platform) { return (release, artifact) }
        }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case name, summary, kind, latest, releases
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            name: container.decode(ProjectName.self, forKey: .name),
            summary: container.decode(String.self, forKey: .summary),
            kind: container.decode(ProjectKind.self, forKey: .kind),
            releases: container.decode([Release].self, forKey: .releases)
        )
    }

    /// `latest` is written for readers of the file; decoding derives it from the releases.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(summary, forKey: .summary)
        try container.encode(kind, forKey: .kind)
        try container.encode(latest.version, forKey: .latest)
        try container.encode(releases, forKey: .releases)
    }
}

/// A named set of projects installed together (`depaix install hondenmeesters`). Its name
/// shares the namespace of projects, so one name never means both.
public struct Suite: Codable, Sendable, Hashable {
    public let name: ProjectName
    public let summary: String
    /// In the order declared; each a project of the same index.
    public let projects: [ProjectName]

    public init(name: ProjectName, summary: String, projects: [ProjectName]) throws(DistributionError) {
        guard !projects.isEmpty else { throw .empty_suite(name) }
        guard Set(projects).count == projects.count else { throw .duplicate_suite_member(name) }
        self.name = name
        self.summary = summary
        self.projects = projects
    }

    private enum CodingKeys: String, CodingKey {
        case name, summary, projects
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            name: container.decode(ProjectName.self, forKey: .name),
            summary: container.decodeIfPresent(String.self, forKey: .summary) ?? "",
            projects: container.decode([ProjectName].self, forKey: .projects)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(summary, forKey: .summary)
        try container.encode(projects, forKey: .projects)
    }
}

/// `index.json` at the root of a distribution tree: every project and suite, sorted by name.
/// Never edited by hand: `assemble(_:suites:generated:)` derives it from the release manifests
/// in the tree and the publisher's suite declarations.
public struct DistributionIndex: Codable, Sendable, Hashable {
    public static let currentSchema = 1
    public static let fileName = "index.json"

    public let schema: Int
    public let generated: Date
    public let projects: [Project]
    /// Added within schema 1: clients that predate suites ignore the field.
    public let suites: [Suite]

    public init(generated: Date, projects: [Project], suites: [Suite] = []) throws(DistributionError) {
        let names = projects.map(\.name)
        guard Set(names).count == names.count else { throw .duplicate_projects }
        let suiteNames = suites.map(\.name)
        guard Set(suiteNames).count == suiteNames.count else { throw .duplicate_suites }
        for suite in suites {
            guard !names.contains(suite.name) else { throw .suite_named_like_project(suite.name) }
            for member in suite.projects where !names.contains(member) {
                throw .suite_member_unpublished(suite.name, member)
            }
        }
        schema = Self.currentSchema
        self.generated = generated
        self.projects = projects.sorted { $0.name < $1.name }
        self.suites = suites.sorted { $0.name < $1.name }
    }

    public func project(_ name: ProjectName) -> Project? {
        projects.first { $0.name == name }
    }

    public func suite(_ name: ProjectName) -> Suite? {
        suites.first { $0.name == name }
    }

    /// The index for a set of release manifests: one project per name, its summary and kind
    /// from its newest release.
    public static func assemble(
        _ manifests: [ReleaseManifest],
        suites: [Suite] = [],
        generated: Date
    ) throws(DistributionError) -> DistributionIndex {
        var byName: [ProjectName: [ReleaseManifest]] = [:]
        for manifest in manifests {
            byName[manifest.project, default: []].append(manifest)
        }
        var projects: [Project] = []
        for (name, group) in byName {
            let newest = group.max { $0.release.version < $1.release.version }!
            projects.append(try Project(
                name: name,
                summary: newest.summary,
                kind: newest.kind,
                releases: group.map(\.release)
            ))
        }
        return try DistributionIndex(generated: generated, projects: projects, suites: suites)
    }

    private enum CodingKeys: String, CodingKey {
        case schema, generated, projects, suites
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let schema = try container.decode(Int.self, forKey: .schema)
        guard schema == Self.currentSchema else { throw DistributionError.unsupported_schema(schema) }
        try self.init(
            generated: container.decode(Date.self, forKey: .generated),
            projects: container.decode([Project].self, forKey: .projects),
            suites: container.decodeIfPresent([Suite].self, forKey: .suites) ?? []
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schema, forKey: .schema)
        try container.encode(generated, forKey: .generated)
        try container.encode(projects, forKey: .projects)
        try container.encode(suites, forKey: .suites)
    }
}

/// `release.json` beside a release's archives (`<project>/<version>/release.json`): what
/// `sbm publish` recorded about it. The index is assembled from these.
public struct ReleaseManifest: Codable, Sendable, Hashable {
    public static let fileName = "release.json"

    public let project: ProjectName
    public let summary: String
    public let kind: ProjectKind
    public let release: Release

    public init(project: ProjectName, summary: String, kind: ProjectKind, release: Release) {
        self.project = project
        self.summary = summary
        self.kind = kind
        self.release = release
    }

    /// Where a release lives in the tree: `<project>/<version>`.
    public static func directory(project: ProjectName, version: PublishedVersion) -> ArtifactPath {
        // Both components are valid path components by their own invariants.
        try! ArtifactPath("\(project.raw)/\(version.raw)")
    }

    /// Where a product's manual is: `<project>/<version>/manual/<product>.json`.
    public static func manualPath(project: ProjectName, version: PublishedVersion, product: ProductName) -> ArtifactPath {
        // Every component is a valid path component by its own invariant.
        try! ArtifactPath("\(directory(project: project, version: version).raw)/manual/\(product.raw).json")
    }

    /// The archive name for a platform: `<project>-<platform>.tar.gz`.
    public static func archiveName(project: ProjectName, platform: Platform) -> String {
        "\(project.raw)-\(platform.rawValue).tar.gz"
    }
}

/// The JSON coding every distribution file uses: ISO 8601 dates, sorted keys, readable.
public enum DistributionCoding {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        var data = try encoder().encode(value)
        data.append(0x0A)
        return data
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decoder().decode(type, from: data)
    }
}

public enum DistributionError: Error, Sendable, Equatable, LocalizedError {
    case no_products(ArtifactPath)
    case duplicate_names(ArtifactPath)
    case link_without_target(ProductName, ProductName)
    case negative_size(ArtifactPath)
    case no_artifacts(PublishedVersion)
    case duplicate_platforms(PublishedVersion)
    case invalid_commit(String)
    case no_releases(ProjectName)
    case duplicate_versions(ProjectName)
    case duplicate_projects
    case unsupported_schema(Int)
    case malformed_latest_line(String)
    case empty_suite(ProjectName)
    case resource_not_a_bundle(ProductName)
    case app_not_an_app(ProductName)
    case duplicate_suite_member(ProjectName)
    case duplicate_suites
    case suite_named_like_project(ProjectName)
    case suite_member_unpublished(ProjectName, ProjectName)

    public var errorDescription: String? {
        switch self {
        case .no_products(let path): "\(path) has no products and no apps."
        case .duplicate_names(let path): "\(path) installs one name twice (products, links and extras must be distinct)."
        case .link_without_target(let name, let target): "Link \(name) points at \(target), which the artifact doesn't contain."
        case .negative_size(let path): "\(path) has a negative size."
        case .no_artifacts(let version): "Release \(version) has no artifacts."
        case .duplicate_platforms(let version): "Release \(version) has two artifacts for one platform."
        case .invalid_commit(let commit): "'\(commit)' is not a git commit (7 to 64 hexadecimal characters)."
        case .no_releases(let name): "Project \(name) has no releases."
        case .duplicate_versions(let name): "Project \(name) lists a version twice."
        case .duplicate_projects: "The index lists a project twice."
        case .unsupported_schema(let schema): "Index schema \(schema) isn't supported (this build reads \(DistributionIndex.currentSchema)); update the client."
        case .malformed_latest_line(let line): "Malformed latest line: '\(line)'."
        case .empty_suite(let name): "Suite \(name) has no projects."
        case .resource_not_a_bundle(let name): "Resource \(name) isn't a .bundle."
        case .app_not_an_app(let name): "App \(name) isn't a .app."
        case .duplicate_suite_member(let name): "Suite \(name) lists a project twice."
        case .duplicate_suites: "The index lists a suite twice."
        case .suite_named_like_project(let name): "Suite \(name) has the name of a project; one name can't mean both."
        case .suite_member_unpublished(let suite, let member): "Suite \(suite) lists \(member), which isn't published."
        }
    }
}

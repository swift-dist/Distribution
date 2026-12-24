import Distribution
import Foundation
import TestFlows

extension DistributionFlowSuite {
    static var invariantsFlow: TestFlow {
        TestFlow("invariants", tags: ["model"]) {
            Step("project names are lowercase directory names") {
                try Expect.equal(try ProjectName("offers").raw, "offers", "plain name")
                try Expect.equal(try ProjectName("swift-build_manager2").raw, "swift-build_manager2", "dash, underscore, digit")
                for bad in ["", "Offers", "-x", "_x", "a/b", "a b", "ä", String(repeating: "a", count: 65)] {
                    try Expect.throwsError("'\(bad)' is refused") { _ = try ProjectName(bad) }
                }
            }

            Step("product names are file names, never paths") {
                try Expect.equal(try ProductName("t_X.2").raw, "t_X.2", "letters, digits, dot, underscore")
                for bad in ["", ".hidden", "-flag", "a/b", "..", "a b"] {
                    try Expect.throwsError("'\(bad)' is refused") { _ = try ProductName(bad) }
                }
            }

            Step("artifact paths stay inside the tree") {
                try Expect.equal(try ArtifactPath("offers/1.4.0/offers-darwin-arm64.tar.gz").components.count, 3, "three components")
                for bad in ["", "/abs", "a//b", "a/../b", "./a", "a/", "a b"] {
                    try Expect.throwsError("'\(bad)' is refused") { _ = try ArtifactPath(bad) }
                }
            }

            Step("release versions have one spelling") {
                try Expect.equal(try PublishedVersion("1.4.0").raw, "1.4.0", "bare semver")
                for bad in ["v1.4.0", "1.4", "1.4.0.1", "01.4.0", "1.4.x", ""] {
                    try Expect.throwsError("'\(bad)' is refused") { _ = try PublishedVersion(bad) }
                }
                try Expect.true(try PublishedVersion("1.10.0") > PublishedVersion("1.9.9"), "compared numerically")
            }

            Step("platform versions compare numerically") {
                try Expect.true(try PlatformVersion("26.0") > PlatformVersion("15.7.3"), "26.0 > 15.7.3")
                try Expect.equal(try PlatformVersion("26.0"), try PlatformVersion("26.0.0"), "26.0 == 26.0.0")
                try Expect.equal(PlatformVersion(machO: 0x001A_0000), try PlatformVersion("26.0"), "Mach-O nibbles")
                try Expect.equal(PlatformVersion(machO: 0x000D_0301).description, "13.3.1", "patch kept")
                for bad in ["26", "26.", "a.b", "1.2.3.4"] {
                    try Expect.throwsError("'\(bad)' is refused") { _ = try PlatformVersion(bad) }
                }
            }

            Step("digests are 64 lowercase hex characters, decoded through the invariant") {
                let empty = SHA256Digest.of(Data())
                try Expect.equal(empty.raw, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "sha256 of nothing")
                try Expect.throwsError("uppercase is refused") { _ = try SHA256Digest(empty.raw.uppercased()) }
                try Expect.throwsError("a decoded short digest is refused") {
                    _ = try DistributionCoding.decode([SHA256Digest].self, from: Data(#"["abc"]"#.utf8))
                }
            }
        }
    }

    static var indexFlow: TestFlow {
        TestFlow("index", tags: ["model"]) {
            Step("an index assembles from release manifests, newest summary wins") {
                let index = try DistributionIndex.assemble(
                    [
                        try manifest("offers", "1.3.0", summary: "old"),
                        try manifest("offers", "1.10.0", summary: "new"),
                        try manifest("client", "0.1.0", summary: "client", links: [("cl", "client")]),
                    ],
                    generated: Date(timeIntervalSince1970: 1_800_000_000)
                )
                try Expect.equal(index.projects.map(\.name.raw), ["client", "offers"], "sorted by name")
                let offers = try Expect.notNil(index.project(try ProjectName("offers")), "offers listed")
                try Expect.equal(offers.latest.version.raw, "1.10.0", "newest release first")
                try Expect.equal(offers.summary, "new", "summary from the newest release")
                try Expect.equal(offers.releases.map(\.version.raw), ["1.10.0", "1.3.0"], "newest first")
            }

            Step("the index survives its own JSON") {
                let index = try DistributionIndex.assemble(
                    [try manifest("client", "0.1.0", summary: "client", links: [("cl", "client")])],
                    generated: Date(timeIntervalSince1970: 1_800_000_000)
                )
                let data = try DistributionCoding.encode(index)
                let text = String(decoding: data, as: UTF8.self)
                try Expect.true(text.contains(#""latest" : "0.1.0""#), "latest written for readers")
                try Expect.true(text.contains("2027-01-15T08:00:00Z"), "ISO 8601 dates")
                try Expect.equal(try DistributionCoding.decode(DistributionIndex.self, from: data), index, "round trip")
            }

            Step("broken shapes are refused, also when decoded") {
                try Expect.throwsError("one version twice") {
                    _ = try DistributionIndex.assemble(
                        [try manifest("offers", "1.0.0"), try manifest("offers", "1.0.0")],
                        generated: Date()
                    )
                }
                try Expect.throwsError("a link to a product the archive lacks") {
                    _ = try manifest("client", "0.1.0", links: [("cl", "other")])
                }
                try Expect.throwsError("a link named like a product") {
                    _ = try manifest("client", "0.1.0", links: [("client", "client")])
                }
                try Expect.throwsError("a commit that isn't one") {
                    _ = try Release(version: PublishedVersion("1.0.0"), commit: "HEAD", published: Date(), artifacts: [artifact("x", "1.0.0")])
                }
                try Expect.throwsError("another schema") {
                    _ = try DistributionCoding.decode(
                        DistributionIndex.self,
                        from: Data(#"{"schema":2,"generated":"2027-01-15T08:00:00Z","projects":[]}"#.utf8)
                    )
                }
            }

            Step("suites name published projects, survive JSON, and old indexes still decode") {
                let manifests = [try manifest("offers", "1.0.0"), try manifest("client", "0.1.0")]
                let team = try Suite(name: ProjectName("team"), summary: "Everyone", projects: [ProjectName("offers"), ProjectName("client")])
                let index = try DistributionIndex.assemble(manifests, suites: [team], generated: Date(timeIntervalSince1970: 1_800_000_000))
                try Expect.equal(index.suite(try ProjectName("team"))?.projects.map(\.raw), ["offers", "client"], "members in declared order")
                try Expect.equal(try DistributionCoding.decode(DistributionIndex.self, from: try DistributionCoding.encode(index)), index, "round trip")

                let old = #"{"schema":1,"generated":"2027-01-15T08:00:00Z","projects":[]}"#
                try Expect.equal(try DistributionCoding.decode(DistributionIndex.self, from: Data(old.utf8)).suites, [], "an index without suites decodes")

                try Expect.throwsError("a member that isn't published") {
                    _ = try DistributionIndex.assemble(manifests, suites: [try Suite(name: ProjectName("team"), summary: "", projects: [ProjectName("missing")])], generated: Date())
                }
                try Expect.throwsError("a suite named like a project") {
                    _ = try DistributionIndex.assemble(manifests, suites: [try Suite(name: ProjectName("offers"), summary: "", projects: [ProjectName("client")])], generated: Date())
                }
                try Expect.throwsError("an empty suite") { _ = try Suite(name: ProjectName("team"), summary: "", projects: []) }
                try Expect.throwsError("a member twice") { _ = try Suite(name: ProjectName("team"), summary: "", projects: [ProjectName("a"), ProjectName("a")]) }
            }

            Step("resource bundles are installed names; old artifacts decode without them") {
                let artifact = try Artifact(
                    platform: .darwin_arm64,
                    path: ArtifactPath("tool/1.0.0/tool-darwin-arm64.tar.gz"),
                    sha256: SHA256Digest(digest),
                    size: 1,
                    products: [ProductName("tool")],
                    resources: [ProductName("Kit_Kit.bundle")],
                    minimum: nil
                )
                try Expect.equal(artifact.installedNames.map(\.raw), ["tool", "Kit_Kit.bundle"], "products, then bundles")
                try Expect.equal(try DistributionCoding.decode(Artifact.self, from: try DistributionCoding.encode(artifact)), artifact, "round trip")
                let old = #"{"platform":"darwin-arm64","path":"a/1.0.0/a.tar.gz","sha256":"\#(digest)","size":1,"products":["a"]}"#
                try Expect.equal(try DistributionCoding.decode(Artifact.self, from: Data(old.utf8)).resources, [], "no resources field")
                let withApp = try Artifact(
                    platform: .darwin_arm64,
                    path: ArtifactPath("tool/1.0.0/tool-darwin-arm64.tar.gz"),
                    sha256: SHA256Digest(digest),
                    size: 1,
                    products: [ProductName("tool")],
                    apps: [ProductName("Tool.app")],
                    minimum: nil
                )
                try Expect.equal(withApp.installedNames.map(\.raw), ["tool"], "apps don't go onto PATH")
                try Expect.equal(try DistributionCoding.decode(Artifact.self, from: try DistributionCoding.encode(withApp)).apps.map(\.raw), ["Tool.app"], "apps round-trip")
                let appOnly = try Artifact(platform: .darwin_arm64, path: ArtifactPath("a/b.tar.gz"), sha256: SHA256Digest(digest), size: 1, products: [], apps: [ProductName("A.app")], minimum: nil)
                try Expect.equal(appOnly.products, [], "an app-only artifact")
                try Expect.throwsError("neither products nor apps") {
                    _ = try Artifact(platform: .darwin_arm64, path: ArtifactPath("a/b.tar.gz"), sha256: SHA256Digest(digest), size: 1, products: [], minimum: nil)
                }
                try Expect.throwsError("an app that isn't a .app") {
                    _ = try Artifact(platform: .darwin_arm64, path: ArtifactPath("a/b.tar.gz"), sha256: SHA256Digest(digest), size: 1, products: [ProductName("a")], apps: [ProductName("Tool")], minimum: nil)
                }
                try Expect.throwsError("a resource that isn't a bundle") {
                    _ = try Artifact(platform: .darwin_arm64, path: ArtifactPath("a/b.tar.gz"), sha256: SHA256Digest(digest), size: 1, products: [ProductName("a")], resources: [ProductName("data.txt")], minimum: nil)
                }
            }

            Step("extras survive JSON, aren't installed names, and can't repeat a product; old artifacts have none") {
                func artifact(products: [String], extras: [String]) throws -> Artifact {
                    try Artifact(
                        platform: .darwin_arm64, path: ArtifactPath("tool/1.0.0/tool-darwin-arm64.tar.gz"), sha256: SHA256Digest(digest), size: 1,
                        products: products.map { try ProductName($0) }, extras: extras.map { try ProductName($0) }, minimum: nil
                    )
                }
                let extra = try artifact(products: ["tool"], extras: ["helper", "Kit_Kit.bundle"])
                try Expect.equal(extra.installedNames.map(\.raw), ["tool"], "not installed by themselves")
                try Expect.equal(extra.extraProducts.map(\.raw), ["helper"], "the commands among them")
                try Expect.equal(try DistributionCoding.decode(Artifact.self, from: try DistributionCoding.encode(extra)), extra, "round trip")
                try Expect.throwsError("a product again") { _ = try artifact(products: ["tool"], extras: ["tool"]) }
                let old = #"{"platform":"darwin-arm64","path":"a/1.0.0/a.tar.gz","sha256":"\#(digest)","size":1,"products":["a"]}"#
                try Expect.equal(try DistributionCoding.decode(Artifact.self, from: Data(old.utf8)).extras, [], "no extras field")
            }

            Step("hooks survive JSON in running order; old artifacts have none; unknown ones are left out") {
                let hooked = try Artifact(
                    platform: .darwin_arm64, path: ArtifactPath("tool/1.0.0/tool-darwin-arm64.tar.gz"), sha256: SHA256Digest(digest), size: 1,
                    products: [ProductName("tool")], hooks: [.after, .before, .after], minimum: nil
                )
                try Expect.equal(hooked.hooks, [.before, .after], "running order, once each")
                try Expect.equal(try DistributionCoding.decode(Artifact.self, from: try DistributionCoding.encode(hooked)), hooked, "round trip")
                let fields = #""platform":"darwin-arm64","path":"a/1.0.0/a.tar.gz","sha256":"\#(digest)","size":1,"products":["a"]"#
                try Expect.equal(try DistributionCoding.decode(Artifact.self, from: Data("{\(fields)}".utf8)).hooks, [], "no hooks field")
                let later = #"{\#(fields),"hooks":["after","sometime"]}"#
                try Expect.equal(try DistributionCoding.decode(Artifact.self, from: Data(later.utf8)).hooks, [.after], "an unknown hook")
            }

            Step("release notes survive JSON; blank lines drop; old releases decode without them") {
                let release = try Release(
                    version: PublishedVersion("1.1.0"), commit: "abcdef0", published: Date(timeIntervalSince1970: 1_800_000_000),
                    artifacts: [artifact("tool", "1.1.0")], notes: ["Faster startup", "  ", "Fix the --json flag\n"]
                )
                try Expect.equal(release.notes, ["Faster startup", "Fix the --json flag"], "trimmed, blanks dropped")
                try Expect.equal(try DistributionCoding.decode(Release.self, from: try DistributionCoding.encode(release)), release, "round trip")
                let old = try manifest("tool", "1.0.0").release
                try Expect.false(String(decoding: try DistributionCoding.encode(old), as: UTF8.self).contains("notes"), "no notes field when there are none")
                try Expect.equal(old.notes, [], "decodes to none")
            }

            Step("manuals survive JSON, sorted and once; old releases decode without them") {
                let release = try Release(
                    version: PublishedVersion("1.1.0"), commit: "abcdef0", published: Date(timeIntervalSince1970: 1_800_000_000),
                    artifacts: [artifact("tool", "1.1.0")], manuals: [ProductName("tool"), ProductName("helper"), ProductName("tool")]
                )
                try Expect.equal(release.manuals.map(\.raw), ["helper", "tool"], "sorted, once")
                try Expect.equal(try DistributionCoding.decode(Release.self, from: try DistributionCoding.encode(release)), release, "round trip")
                let old = try manifest("tool", "1.0.0").release
                try Expect.false(String(decoding: try DistributionCoding.encode(old), as: UTF8.self).contains("manuals"), "no manuals field when there are none")
                try Expect.equal(old.manuals, [], "decodes to none")
                try Expect.equal(
                    ReleaseManifest.manualPath(project: ProjectName("tool"), version: PublishedVersion("1.1.0"), product: ProductName("helper")).raw,
                    "tool/1.1.0/manual/helper.json",
                    "manual path"
                )
            }

            Step("latest per platform skips releases without that platform") {
                let arm = try artifact("tool", "1.0.0", platform: .darwin_arm64)
                let intel = try artifact("tool", "2.0.0", platform: .darwin_x86_64)
                let project = try Project(
                    name: ProjectName("tool"),
                    summary: "",
                    kind: .tool,
                    releases: [
                        Release(version: PublishedVersion("1.0.0"), commit: "abcdef0", published: Date(), artifacts: [arm]),
                        Release(version: PublishedVersion("2.0.0"), commit: "abcdef1", published: Date(), artifacts: [intel]),
                    ]
                )
                try Expect.equal(project.latest(for: .darwin_arm64)?.release.version.raw, "1.0.0", "arm64 stays on 1.0.0")
                try Expect.equal(project.latest(for: .darwin_x86_64)?.release.version.raw, "2.0.0", "x86_64 has 2.0.0")
                try Expect.isNil(project.latest(for: .linux_arm64), "no Linux build")
            }
        }
    }

    static var latestFlow: TestFlow {
        TestFlow("latest", tags: ["model"]) {
            Step("latest lines round-trip and refuse garbage") {
                let project = try Project(
                    name: ProjectName("client"),
                    summary: "client",
                    kind: .tool,
                    releases: [try manifest("client", "0.2.0").release, try manifest("client", "0.1.0").release]
                )
                let entries = LatestFile.entries(for: project)
                try Expect.equal(entries.count, 1, "one platform")
                let text = LatestFile.render(entries)
                try Expect.true(text.hasPrefix("darwin-arm64 0.2.0 "), "platform, newest version")
                try Expect.true(text.hasSuffix(" client/0.2.0/client-darwin-arm64.tar.gz\n"), "path last, newline")
                try Expect.equal(try LatestFile.parse(text), entries, "round trip")
                try Expect.equal(try LatestFile.parse("\n  \n"), [], "blank lines are nothing")
                for bad in ["darwin-arm64 0.2.0", "solaris 0.2.0 \(digest) a/b", "darwin-arm64 v0.2.0 \(digest) a/b", "darwin-arm64 0.2.0 \(digest) ../x"] {
                    try Expect.throwsError("'\(bad)' is refused") { _ = try LatestFile.parse(bad) }
                }
            }
        }
    }

    static let digest = String(repeating: "ab", count: 32)

    static func artifact(
        _ project: String,
        _ version: String,
        platform: Platform = .darwin_arm64,
        links: [(String, String)] = []
    ) throws -> Artifact {
        let name = try ProjectName(project)
        return try Artifact(
            platform: platform,
            path: ArtifactPath("\(project)/\(version)/\(ReleaseManifest.archiveName(project: name, platform: platform))"),
            sha256: SHA256Digest(digest),
            size: 1024,
            products: [ProductName(project)],
            links: links.map { try Artifact.Link(name: ProductName($0.0), target: ProductName($0.1)) },
            minimum: PlatformVersion("26.0")
        )
    }

    static func manifest(
        _ project: String,
        _ version: String,
        summary: String = "",
        links: [(String, String)] = []
    ) throws -> ReleaseManifest {
        try ReleaseManifest(
            project: ProjectName(project),
            summary: summary,
            kind: .tool,
            release: Release(
                version: PublishedVersion(version),
                commit: "0123abc",
                published: Date(timeIntervalSince1970: 1_800_000_000),
                artifacts: [artifact(project, version, links: links)]
            )
        )
    }
}

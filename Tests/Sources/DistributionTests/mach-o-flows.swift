import Distribution
import Foundation
import Readers
import TestFlows

extension DistributionFlowSuite {
    static var machOFlow: TestFlow {
        TestFlow("mach-o", tags: ["mach-o"]) {
            Step("a thin arm64 executable yields its platform, minimum, libraries and run paths") {
                let image = try MachOImage(parsing: SyntheticMachO.thin(
                    minimum: 0x001A_0000,
                    libraries: ["/usr/lib/libSystem.B.dylib", "/opt/homebrew/lib/libfoo.dylib"],
                    runPaths: ["/usr/lib/swift"]
                ))
                let slice = try Expect.notNil(image.slices.first, "one slice")
                try Expect.equal(image.slices.count, 1, "thin")
                try Expect.equal(slice.architecture, .arm64, "arm64")
                try Expect.equal(slice.fileType, .executable, "MH_EXECUTE")
                try Expect.equal(slice.platform, .macos, "macOS build version")
                try Expect.equal(slice.minimum, try PlatformVersion("26.0"), "minos 26.0")
                try Expect.equal(slice.libraries, ["/usr/lib/libSystem.B.dylib", "/opt/homebrew/lib/libfoo.dylib"], "libraries in order")
                try Expect.equal(slice.runPaths, ["/usr/lib/swift"], "run path")
            }

            Step("a universal file yields every slice") {
                let arm = SyntheticMachO.thin(minimum: 0x000D_0000, libraries: ["/usr/lib/libSystem.B.dylib"])
                let intel = SyntheticMachO.thin(cpuType: 0x0100_0007, minimum: 0x000D_0000, libraries: ["/usr/lib/libSystem.B.dylib"])
                let image = try MachOImage(parsing: SyntheticMachO.fat([intel, arm]))
                try Expect.equal(image.slices.map(\.architecture), [.x86_64, .arm64], "both slices in file order")
                try Expect.equal(image.slice(.arm64)?.minimum, try PlatformVersion("13.0"), "arm64 minimum")
            }

            Step("damaged and foreign files are refused, never read past their end") {
                let good = SyntheticMachO.thin(minimum: 0x001A_0000, libraries: ["/usr/lib/libSystem.B.dylib"])
                try Expect.throwsError("a text file") { _ = try MachOImage(parsing: Data("#!/bin/sh\n".utf8)) }
                try Expect.throwsError("empty") { _ = try MachOImage(parsing: Data()) }
                // header 32 bytes, load commands 80 (build version 24, dylib 56), then padding
                for length in [3, 16, 40, 100] {
                    try Expect.throwsError("cut at \(length) bytes") { _ = try MachOImage(parsing: good.prefix(length)) }
                }
                var oversized = good
                oversized[20] = 0xFF // sizeofcmds far past the end
                try Expect.throwsError("load commands past the end") { _ = try MachOImage(parsing: oversized) }
                try Expect.throwsError("a fat entry past the end") {
                    var fat = SyntheticMachO.fat([good])
                    fat[23] = 0xFF // low byte of the only slice's size
                    _ = try MachOImage(parsing: fat)
                }
            }

            Step("a slice of a larger buffer parses like a fresh one") {
                let good = SyntheticMachO.thin(minimum: 0x001A_0000, libraries: ["/usr/lib/libSystem.B.dylib"])
                let padded = Data([0, 0, 0]) + good
                try Expect.equal(
                    try MachOImage(parsing: padded.dropFirst(3)),
                    try MachOImage(parsing: good),
                    "Data slices with a nonzero start index"
                )
            }

            Step("a real system binary parses") {
                let data = try DataFileReader(URL(fileURLWithPath: "/usr/bin/true")).read().data
                let image = try MachOImage(parsing: data)
                let slice = try Expect.notNil(
                    image.slices.first { $0.architecture == .arm64 || $0.architecture == .arm64e },
                    "an Apple silicon slice"
                )
                try Expect.equal(slice.platform, .macos, "macOS")
                try Expect.true(slice.libraries.contains("/usr/lib/libSystem.B.dylib"), "links libSystem")
                try Expect.true(ArtifactCheck.violations(
                    of: image,
                    requirements: .init(platform: .darwin_arm64, minimum: slice.minimum ?? PlatformVersion(major: 26))
                ).isEmpty, "passes the publish checks at its own minimum")
            }
        }
    }

    static var artifactCheckFlow: TestFlow {
        TestFlow("artifact-check", tags: ["mach-o", "publish"]) {
            let requirements = ArtifactCheck.Requirements(platform: .darwin_arm64, minimum: PlatformVersion(major: 26))

            Step("a clean binary for macOS 13 passes for a floor of 26") {
                let image = try MachOImage(parsing: SyntheticMachO.thin(
                    minimum: 0x000D_0000,
                    libraries: ["/usr/lib/libSystem.B.dylib", "/usr/lib/swift/libswiftCore.dylib", "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"]
                ))
                try Expect.equal(ArtifactCheck.violations(of: image, requirements: requirements), [], "no violations")
            }

            Step("a binary built for 27 is refused for a floor of 26") {
                let image = try MachOImage(parsing: SyntheticMachO.thin(minimum: 0x001B_0000, libraries: ["/usr/lib/libSystem.B.dylib"]))
                try Expect.equal(
                    ArtifactCheck.violations(of: image, requirements: requirements),
                    [.minimum_too_new(found: PlatformVersion(major: 27), allowed: PlatformVersion(major: 26))],
                    "minimum too new"
                )
            }

            Step("Homebrew libraries and stray run-path libraries are refused") {
                let image = try MachOImage(parsing: SyntheticMachO.thin(
                    minimum: 0x001A_0000,
                    libraries: ["/opt/homebrew/lib/libfoo.dylib", "@rpath/libswiftCompatibilitySpan.dylib", "@rpath/libBar.dylib"]
                ))
                try Expect.equal(
                    ArtifactCheck.violations(of: image, requirements: requirements),
                    [
                        .foreign_library("/opt/homebrew/lib/libfoo.dylib"),
                        .foreign_library("@rpath/libswiftCompatibilitySpan.dylib"),
                        .foreign_library("@rpath/libBar.dylib"),
                    ],
                    "without /usr/lib/swift on the run path even a Swift library is foreign"
                )
                let withSwift = try MachOImage(parsing: SyntheticMachO.thin(
                    minimum: 0x001A_0000,
                    libraries: ["@rpath/libswiftCompatibilitySpan.dylib", "@rpath/libBar.dylib"],
                    runPaths: ["/usr/lib/swift"]
                ))
                try Expect.equal(
                    ArtifactCheck.violations(of: withSwift, requirements: requirements),
                    [.foreign_library("@rpath/libBar.dylib")],
                    "a Swift back-deployment library found in /usr/lib/swift is part of macOS"
                )
            }

            Step("wrong architecture, file type and platform are named") {
                let intel = try MachOImage(parsing: SyntheticMachO.thin(cpuType: 0x0100_0007, minimum: 0x001A_0000, libraries: []))
                try Expect.equal(
                    ArtifactCheck.violations(of: intel, requirements: requirements),
                    [.missing_architecture(.darwin_arm64, found: ["x86_64"])],
                    "no arm64 slice"
                )
                let dylib = try MachOImage(parsing: SyntheticMachO.thin(fileType: 6, minimum: 0x001A_0000, libraries: []))
                try Expect.equal(ArtifactCheck.violations(of: dylib, requirements: requirements), [.not_executable("dynamic library")], "a dylib")
                let ios = try MachOImage(parsing: SyntheticMachO.thin(platform: 2, minimum: 0x0011_0000, libraries: []))
                try Expect.equal(ArtifactCheck.violations(of: ios, requirements: requirements), [.wrong_platform("iOS")], "an iOS build")
                let unknown = try MachOImage(parsing: SyntheticMachO.thin(platform: nil, minimum: 0, libraries: []))
                try Expect.equal(ArtifactCheck.violations(of: unknown, requirements: requirements), [.minimum_unknown], "no build version")
                try Expect.equal(
                    ArtifactCheck.violations(of: unknown, requirements: .init(platform: .linux_x86_64, minimum: PlatformVersion(major: 1))),
                    [.unsupported_platform(.linux_x86_64)],
                    "Linux isn't checked yet"
                )
            }

            Step("resource bundles the binary names are found") {
                let binary = Data("…bundleName = \"Offers_OffersKit\"…".utf8)
                try Expect.equal(
                    ArtifactCheck.referencedBundles(["Offers_OffersKit", "Frame_Frame", ""], in: binary),
                    ["Offers_OffersKit"],
                    "only the named bundle"
                )
            }
        }
    }
}

/// Builds minimal 64-bit Mach-O files byte by byte, as `ld` lays them out.
enum SyntheticMachO {
    static func thin(
        cpuType: UInt32 = 0x0100_000C,
        fileType: UInt32 = 2,
        platform: UInt32? = 1,
        minimum: UInt32,
        libraries: [String],
        runPaths: [String] = []
    ) -> Data {
        var commands: [Data] = []
        if let platform {
            commands.append(command(0x32, fields: [platform, minimum, 0x001A_0000, 0]))
        }
        commands += libraries.map { pathCommand(0xC, $0, fields: [2, 0x0001_0000, 0x0001_0000]) }
        commands += runPaths.map { pathCommand(0x8000_001C, $0, fields: []) }
        let body = commands.reduce(Data(), +)

        var data = Data()
        for value in [0xFEED_FACF, cpuType, 0, fileType, UInt32(commands.count), UInt32(body.count), 0, 0] {
            data.append(le(value))
        }
        data.append(body)
        data.append(Data(repeating: 0, count: 64)) // section contents
        return data
    }

    static func fat(_ slices: [Data]) -> Data {
        var header = be(0xCAFE_BABE) + be(UInt32(slices.count))
        var offset = 8 + slices.count * 20
        offset = (offset + 15) & ~15
        var body = Data()
        var entries = Data()
        for slice in slices {
            let cpu = slice.subdata(in: 4..<8).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            entries += be(cpu) + be(0) + be(UInt32(offset + body.count)) + be(UInt32(slice.count)) + be(4)
            body += slice
            body += Data(repeating: 0, count: (16 - body.count % 16) % 16)
        }
        header += entries
        header += Data(repeating: 0, count: offset - header.count)
        return header + body
    }

    private static func command(_ cmd: UInt32, fields: [UInt32]) -> Data {
        var data = le(cmd) + le(UInt32(8 + fields.count * 4))
        for field in fields { data += le(field) }
        return data
    }

    /// A command whose first field is the offset of a C string that follows its fixed fields.
    private static func pathCommand(_ cmd: UInt32, _ path: String, fields: [UInt32]) -> Data {
        let fixed = 12 + fields.count * 4
        var text = Data(path.utf8) + Data([0])
        let size = (fixed + text.count + 7) & ~7
        text += Data(repeating: 0, count: size - fixed - text.count)
        var data = le(cmd) + le(UInt32(size)) + le(UInt32(fixed))
        for field in fields { data += le(field) }
        return data + text
    }

    private static func le(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private static func be(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
}

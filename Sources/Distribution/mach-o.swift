import Foundation

/// What a Mach-O file says about where it runs: its slices (one for a thin binary, several in a
/// universal one) with architecture, file type, platform, minimum version and linked libraries.
/// Read from the bytes alone, so it works on any machine and in tests.
public struct MachOImage: Sendable, Equatable {
    public let slices: [Slice]

    public struct Slice: Sendable, Equatable {
        public let architecture: Architecture
        public let fileType: FileType
        /// From `LC_BUILD_VERSION`, or `.macos` for an old `LC_VERSION_MIN_MACOSX`; nil without either.
        public let platform: BuildPlatform?
        public let minimum: PlatformVersion?
        public let sdk: PlatformVersion?
        /// Install names of every linked library (`LC_LOAD_DYLIB`, weak, re-export, lazy, upward), in order.
        public let libraries: [String]
        /// `LC_RPATH` entries, in order.
        public let runPaths: [String]

        public init(
            architecture: Architecture,
            fileType: FileType,
            platform: BuildPlatform?,
            minimum: PlatformVersion?,
            sdk: PlatformVersion?,
            libraries: [String],
            runPaths: [String]
        ) {
            self.architecture = architecture
            self.fileType = fileType
            self.platform = platform
            self.minimum = minimum
            self.sdk = sdk
            self.libraries = libraries
            self.runPaths = runPaths
        }
    }

    public enum Architecture: Sendable, Hashable, CustomStringConvertible {
        case arm64
        case arm64e
        case x86_64
        case other(cpuType: Int32, cpuSubtype: Int32)

        init(cpuType: Int32, cpuSubtype: Int32) {
            switch cpuType {
            case 0x0100_000C: self = (cpuSubtype & 0xFF) == 2 ? .arm64e : .arm64
            case 0x0100_0007: self = .x86_64
            default: self = .other(cpuType: cpuType, cpuSubtype: cpuSubtype)
            }
        }

        public var description: String {
            switch self {
            case .arm64: "arm64"
            case .arm64e: "arm64e"
            case .x86_64: "x86_64"
            case .other(let type, let subtype): "cpu \(type)/\(subtype)"
            }
        }
    }

    public enum FileType: Sendable, Hashable, CustomStringConvertible {
        case executable
        case dylib
        case bundle
        case object
        case other(UInt32)

        init(_ raw: UInt32) {
            switch raw {
            case 1: self = .object
            case 2: self = .executable
            case 6: self = .dylib
            case 8: self = .bundle
            default: self = .other(raw)
            }
        }

        public var description: String {
            switch self {
            case .executable: "executable"
            case .dylib: "dynamic library"
            case .bundle: "bundle"
            case .object: "object file"
            case .other(let raw): "file type \(raw)"
            }
        }
    }

    /// `LC_BUILD_VERSION`'s platform field.
    public enum BuildPlatform: Sendable, Hashable, CustomStringConvertible {
        case macos
        case ios
        case other(UInt32)

        init(_ raw: UInt32) {
            switch raw {
            case 1: self = .macos
            case 2: self = .ios
            default: self = .other(raw)
            }
        }

        public var description: String {
            switch self {
            case .macos: "macOS"
            case .ios: "iOS"
            case .other(let raw): "platform \(raw)"
            }
        }
    }

    public init(slices: [Slice]) {
        self.slices = slices
    }

    /// Parses a thin 64-bit Mach-O or a universal (fat, fat64) file of them.
    public init(parsing data: Data) throws(MachOError) {
        let bytes = MachOBytes(data)
        guard let magic = bytes.u32be(at: 0) else { throw .truncated }
        switch magic {
        case 0xCAFE_BABE, 0xCAFE_BABF:
            let wide = magic == 0xCAFE_BABF
            guard let count = bytes.u32be(at: 4), count > 0, count <= 64 else { throw .malformed("fat header") }
            var slices: [Slice] = []
            for index in 0..<Int(count) {
                let entry = 8 + index * (wide ? 32 : 20)
                guard let offset = wide ? bytes.u64be(at: entry + 8).map(Int.init) : bytes.u32be(at: entry + 8).map(Int.init),
                      let size = wide ? bytes.u64be(at: entry + 16).map(Int.init) : bytes.u32be(at: entry + 12).map(Int.init),
                      offset >= 0, size > 0, offset <= data.count, size <= data.count - offset
                else { throw .malformed("fat entry \(index)") }
                slices.append(try Self.slice(bytes, start: offset, end: offset + size))
            }
            self.slices = slices
        case 0xCFFA_EDFE:
            self.slices = [try Self.slice(bytes, start: 0, end: data.count)]
        case 0xCEFA_EDFE:
            throw .unsupported("32-bit Mach-O")
        default:
            throw .not_mach_o
        }
    }

    public func slice(_ architecture: Architecture) -> Slice? {
        slices.first { $0.architecture == architecture }
    }

    private static func slice(_ bytes: MachOBytes, start: Int, end: Int) throws(MachOError) -> Slice {
        guard let magic = bytes.u32le(at: start) else { throw .truncated }
        guard magic == 0xFEED_FACF else {
            throw magic == 0xFEED_FACE ? .unsupported("32-bit Mach-O") : .malformed("slice at \(start)")
        }
        guard let cpuType = bytes.u32le(at: start + 4).map({ Int32(bitPattern: $0) }),
              let cpuSubtype = bytes.u32le(at: start + 8).map({ Int32(bitPattern: $0) }),
              let fileType = bytes.u32le(at: start + 12),
              let commandCount = bytes.u32le(at: start + 16),
              let commandsSize = bytes.u32le(at: start + 20)
        else { throw .truncated }

        let headerSize = 32
        let commandsEnd = start + headerSize + Int(commandsSize)
        guard commandsEnd <= end else { throw .malformed("load commands run past the slice") }

        var platform: BuildPlatform?
        var minimum: PlatformVersion?
        var sdk: PlatformVersion?
        var libraries: [String] = []
        var runPaths: [String] = []
        var cursor = start + headerSize
        for _ in 0..<commandCount {
            guard let command = bytes.u32le(at: cursor), let size = bytes.u32le(at: cursor + 4).map(Int.init),
                  size >= 8, cursor + size <= commandsEnd
            else { throw .malformed("load command at \(cursor - start)") }
            switch command {
            case 0x32: // LC_BUILD_VERSION
                guard let raw = bytes.u32le(at: cursor + 8), let minos = bytes.u32le(at: cursor + 12),
                      let sdkVersion = bytes.u32le(at: cursor + 16)
                else { throw .malformed("LC_BUILD_VERSION") }
                platform = BuildPlatform(raw)
                minimum = PlatformVersion(machO: minos)
                sdk = PlatformVersion(machO: sdkVersion)
            case 0x24: // LC_VERSION_MIN_MACOSX
                guard platform == nil else { break }
                guard let version = bytes.u32le(at: cursor + 8), let sdkVersion = bytes.u32le(at: cursor + 12)
                else { throw .malformed("LC_VERSION_MIN_MACOSX") }
                platform = .macos
                minimum = PlatformVersion(machO: version)
                sdk = PlatformVersion(machO: sdkVersion)
            case 0xC, 0x8000_0018, 0x8000_001F, 0x20, 0x8000_0023: // LC_LOAD_DYLIB, _WEAK_, LC_REEXPORT_DYLIB, LC_LAZY_LOAD_DYLIB, _UPWARD_
                libraries.append(try string(bytes, command: cursor, size: size, name: "dylib"))
            case 0x8000_001C: // LC_RPATH
                runPaths.append(try string(bytes, command: cursor, size: size, name: "LC_RPATH"))
            default:
                break
            }
            cursor += size
        }

        return Slice(
            architecture: Architecture(cpuType: cpuType, cpuSubtype: cpuSubtype),
            fileType: FileType(fileType),
            platform: platform,
            minimum: minimum,
            sdk: sdk,
            libraries: libraries,
            runPaths: runPaths
        )
    }

    /// The C string a command points at with its first field after `cmd`/`cmdsize`.
    private static func string(_ bytes: MachOBytes, command: Int, size: Int, name: String) throws(MachOError) -> String {
        guard let offset = bytes.u32le(at: command + 8).map(Int.init), offset >= 12, offset < size,
              let text = bytes.cString(from: command + offset, end: command + size)
        else { throw .malformed(name) }
        return text
    }
}

public enum MachOError: Error, Sendable, Equatable, LocalizedError {
    case not_mach_o
    case truncated
    case unsupported(String)
    case malformed(String)

    public var errorDescription: String? {
        switch self {
        case .not_mach_o: "Not a Mach-O file."
        case .truncated: "The Mach-O file ends early."
        case .unsupported(let what): "\(what) isn't supported."
        case .malformed(let what): "Malformed Mach-O: \(what)."
        }
    }
}

/// Bounds-checked reads over the file's bytes; every read past the end is nil.
struct MachOBytes {
    let data: Data

    init(_ data: Data) {
        self.data = data
    }

    func u32le(at offset: Int) -> UInt32? {
        read(offset, 4).map { $0.reversed().reduce(0) { $0 << 8 | UInt32($1) } }
    }

    func u32be(at offset: Int) -> UInt32? {
        read(offset, 4).map { $0.reduce(0) { $0 << 8 | UInt32($1) } }
    }

    func u64be(at offset: Int) -> UInt64? {
        read(offset, 8).map { $0.reduce(0) { $0 << 8 | UInt64($1) } }
    }

    func cString(from start: Int, end: Int) -> String? {
        guard start >= 0, start < end, end <= data.count else { return nil }
        let base = data.startIndex
        var index = start
        while index < end, data[base + index] != 0 { index += 1 }
        guard index < end else { return nil }
        return String(decoding: data[(base + start)..<(base + index)], as: UTF8.self)
    }

    private func read(_ offset: Int, _ count: Int) -> [UInt8]? {
        guard offset >= 0, count <= data.count, offset <= data.count - count else { return nil }
        let base = data.startIndex
        return Array(data[(base + offset)..<(base + offset + count)])
    }
}

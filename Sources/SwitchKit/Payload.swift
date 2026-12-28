import CryptoKit
import Foundation

/// What can be told about a payload from its bytes.
public struct Payload {
    public let url: URL, size: Int, sha256: String, kind: String, warnings: [String]
    public var name: String { url.lastPathComponent }

    /// RCM takes 0x30298 bytes in pages of 0x1000. The header, the relocator and the stack spray need 0x32A8 of them.
    public static let limit = 0x30000 - 0x32A8

    public init(_ url: URL) throws {
        guard url.pathExtension.lowercased() == "bin" else { throw AppError.failed("Payloads end in .bin: \(url.lastPathComponent)") }
        let data = try Files.read(url)
        guard !data.isEmpty else { throw AppError.failed("The file is empty: \(url.lastPathComponent)") }
        self.url = url
        size = data.count
        sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        kind = Self.kind(data)
        var w: [String] = []
        if size > Self.limit { w.append("Too large to be sent in RCM (\(size) bytes, at most \(Self.limit)).") }
        if kind == "Briccmii" { w.append("Briccmii makes the console start in RCM only, until it is undone.") }
        if kind == "unknown" { w.append("Not a payload MacRCM knows. Only use it if you trust the source.") }
        warnings = w
    }

    /// The same first bytes that CrystalRCM looks at, plus the version hekate stores at 0x118.
    static func kind(_ d: Data) -> String {
        let b = [UInt8](d.prefix(0x120))
        if b.count == 0x120, Array(b[0x118..<0x11C]) == Array("ICTC".utf8) {
            let v = b[0x11C..<0x11F]
            if v.allSatisfy({ (0x30...0x39).contains($0) }) { return "hekate " + v.map { String($0 - 0x30) }.joined(separator: ".") }
            return "hekate"
        }
        switch Array(b.prefix(5)) {
        case [0xDF, 0xF0, 0x2F, 0xE3, 0x90]: return "Atmosphère fusee"
        case [0x08, 0x00, 0x4F, 0xE2, 0x8C]: return "ReiNX"
        case [0x00, 0x00, 0xA0, 0xE1, 0x00]: return "Briccmii"
        case [0x08, 0x00, 0x4F, 0xE2, 0x70]: return "hekate-based"
        default: return "unknown"
        }
    }
}

/// The payloads in the library folder. Files put there with the Finder count as well.
public struct Library {
    let home: Home
    public init(_ home: Home) { self.home = home }
    public var folder: URL { home.payloads }
    private var settings: URL { home.url.appendingPathComponent("settings.json") }

    public func all() throws -> [Payload] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .filter { $0.pathExtension.lowercased() == "bin" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { try? Payload($0) }
    }

    /// Copies files into the library; the originals stay where they are.
    public func add(_ urls: [URL], replace: Bool, done: (Planned, Placed) -> Void = { _, _ in }) throws {
        let files = try urls.map { url -> Planned in
            _ = try Payload(url)
            return Planned(path: Files.safeName(url.lastPathComponent), data: try Files.read(url))
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Files.place(files, under: folder, replace: replace, done: done)
    }

    /// Finds a payload by name, with or without ".bin".
    public func find(_ name: String) throws -> Payload {
        let n = name.lowercased(), list = try all()
        guard let p = list.first(where: { $0.name.lowercased() == n || $0.name.lowercased() == n + ".bin" }) else {
            throw AppError.failed("There is no payload '\(name)' in the library." + (list.isEmpty ? "" : " Available:\n" + list.map { "  " + $0.name }.joined(separator: "\n")))
        }
        return p
    }

    /// The payload marked as the one to use, if it still exists.
    public func selected() -> Payload? {
        guard let d = try? Data(contentsOf: settings), let s = try? JSONDecoder().decode([String: String].self, from: d), let n = s["selected"] else { return nil }
        return try? find(n)
    }

    public func select(_ p: Payload?) throws {
        try FileManager.default.createDirectory(at: home.url, withIntermediateDirectories: true)
        try JSONEncoder().encode(p.map { ["selected": $0.name] } ?? [:]).write(to: settings, options: .atomic)
    }

    public func rename(_ p: Payload, to name: String) throws -> Payload {
        var new = Files.safeName(name)
        if !new.lowercased().hasSuffix(".bin") { new += ".bin" }
        let target = folder.appendingPathComponent(new), wasSelected = selected()?.name == p.name
        // Changing only upper and lower case names the same file on most Macs.
        if FileManager.default.fileExists(atPath: target.path), new.lowercased() != p.name.lowercased() { throw AppError.exists([new]) }
        try FileManager.default.moveItem(at: p.url, to: target)
        let renamed = try Payload(target)
        if wasSelected { try select(renamed) }
        return renamed
    }

    /// Moves a payload to the Trash.
    public func remove(_ p: Payload) throws {
        let wasSelected = selected()?.name == p.name
        try FileManager.default.trashItem(at: p.url, resultingItemURL: nil)
        if wasSelected { try select(nil) }
    }
}

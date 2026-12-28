import Foundation

public enum AppError: Error, CustomStringConvertible {
    case failed(String)
    case usage(String)
    /// These files are already there with other content, and nothing was written.
    case exists([String])

    public var description: String {
        switch self {
        case .failed(let m), .usage(let m): return m
        case .exists(let names):
            return "Already there with different content, nothing was changed:\n" + names.map { "  " + $0 }.joined(separator: "\n")
        }
    }
    public var exitCode: Int32 {
        switch self {
        case .failed: return 1
        case .usage: return 2
        case .exists: return 3
        }
    }
}

/// A file to be written below some root folder, for example "bootloader/res/background.bmp" on an SD card.
public struct Planned {
    public let path: String, data: Data
    public init(path: String, data: Data) { self.path = path; self.data = data }
}

public enum Placed: Equatable { case written, identical, replaced(backup: URL) }

public enum Files {
    /// Everything this tool handles is a few megabytes at most. The limit keeps a wrong pick from filling the memory.
    public static func read(_ url: URL, limit: Int = 64 << 20) throws -> Data {
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) else { throw AppError.failed("File not found: \(url.path)") }
        guard !dir.boolValue else { throw AppError.failed("This is a folder, not a file: \(url.path)") }
        guard let size = try url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit
        else { throw AppError.failed("The file is too large: \(url.path)") }
        return try Data(contentsOf: url)
    }

    /// lstat, so that a broken link also counts as something that must not be overwritten.
    private static func exists(_ url: URL) -> Bool { var s = stat(); return lstat(url.path, &s) == 0 }

    /// Writes all files or, if one would overwrite something, none. With `replace`, old files move to a backup folder below `root`.
    public static func place(_ files: [Planned], under root: URL, replace: Bool, done: (Planned, Placed) -> Void = { _, _ in }) throws {
        var names: Set<String> = []
        for f in files where !names.insert(f.path.lowercased()).inserted { throw AppError.failed("Two files would both become \(f.path).") }
        func isSame(_ f: Planned) -> Bool { (try? read(root.appendingPathComponent(f.path))) == f.data }
        var conflicts: [String] = []
        for f in files where exists(root.appendingPathComponent(f.path)) && !isSame(f) { conflicts.append(f.path) }
        if !conflicts.isEmpty, !replace { throw AppError.exists(conflicts) }

        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let backups = root.appendingPathComponent("MacRCM-backup/\(stamp.string(from: Date()))-\(UUID().uuidString.prefix(4))")
        for f in files { done(f, isSame(f) ? .identical : try write(f, root, conflicts.contains(f.path) ? backups : nil)) }
    }

    private static func write(_ file: Planned, _ root: URL, _ backups: URL?) throws -> Placed {
        let fm = FileManager.default
        let target = root.appendingPathComponent(file.path), folder = target.deletingLastPathComponent()
        try makeFolder(folder)
        // A temporary name, so that an interrupted copy never looks like a finished file.
        let part = folder.appendingPathComponent(".macrcm-\(UUID().uuidString).part")
        guard fm.createFile(atPath: part.path, contents: nil) else { throw AppError.failed("Cannot write to \(folder.path)") }
        defer { remove(part) }
        let out = try FileHandle(forWritingTo: part)
        do {
            defer { try? out.close() }
            try out.write(contentsOf: file.data)
            try out.synchronize()
        }
        guard try Data(contentsOf: part) == file.data else { throw AppError.failed("\(file.path) was damaged while writing. Check the card.") }

        var backup: URL?
        if let backups {
            var dir: ObjCBool = false
            guard !(fm.fileExists(atPath: target.path, isDirectory: &dir) && dir.boolValue) else { throw AppError.failed("\(target.path) is a folder.") }
            let b = backups.appendingPathComponent(file.path)
            try makeFolder(b.deletingLastPathComponent())
            try fm.moveItem(at: target, to: b)
            backup = b
        }
        do { try rename(part, target) } catch {
            if let backup { try? fm.moveItem(at: backup, to: target) }
            throw error
        }
        return backup.map { .replaced(backup: $0) } ?? .written
    }

    /// Renames without ever replacing something that appeared in the meantime.
    private static func rename(_ from: URL, _ to: URL) throws {
        let hadSidecar = exists(sidecar(to))
        if renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) != 0 {
            guard errno == ENOTSUP || errno == EINVAL else { throw AppError.failed("Cannot write \(to.path): \(String(cString: strerror(errno)))") }
            // Some file systems, such as FAT, may not know the exclusive rename.
            guard !exists(to) else { throw AppError.exists([to.path]) }
            guard Darwin.rename(from.path, to.path) == 0 else { throw AppError.failed("Cannot write \(to.path): \(String(cString: strerror(errno)))") }
        }
        // On FAT and exFAT, macOS keeps attributes in "._" files, which only clutter the card.
        if !hadSidecar { unlink(sidecar(to).path) }
    }

    /// Creates what is missing, without leaving "._" files next to the new folders.
    private static func makeFolder(_ url: URL) throws {
        var missing: [URL] = [], u = url
        while !FileManager.default.fileExists(atPath: u.path) { missing.append(u); u.deleteLastPathComponent() }
        let clutter = missing.map(sidecar).filter { !exists($0) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        clutter.forEach { unlink($0.path) }
    }

    private static func sidecar(_ u: URL) -> URL { u.deletingLastPathComponent().appendingPathComponent("._" + u.lastPathComponent) }
    private static func remove(_ u: URL) { unlink(u.path); unlink(sidecar(u).path) }

    /// A file name that works on FAT cards and in homebrew: plain ASCII without special characters.
    public static func safeName(_ name: String) -> String {
        var s = name.precomposedStringWithCanonicalMapping
        for (a, b) in [("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("Ä", "Ae"), ("Ö", "Oe"), ("Ü", "Ue"), ("ß", "ss")] { s = s.replacingOccurrences(of: a, with: b) }
        s = s.applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? s
        s = String(s.map { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) ? $0 : "-" })
        while s.contains("--") { s = s.replacingOccurrences(of: "--", with: "-") }
        s = String(s.trimmingCharacters(in: CharacterSet(charactersIn: "-.")).prefix(80))
        return s.isEmpty ? "unnamed" : s
    }
}

/// Where MacRCM keeps things: visible in the Finder, and without spaces in the path.
public struct Home {
    public let url: URL
    public init(_ url: URL) { self.url = url }
    public static var standard: Home {
        if let p = ProcessInfo.processInfo.environment["MACRCM_HOME"], !p.isEmpty { return Home(URL(fileURLWithPath: (p as NSString).expandingTildeInPath)) }
        return Home(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("MacRCM"))
    }
    public var payloads: URL { url.appendingPathComponent("Payloads") }
    public var themes: URL { url.appendingPathComponent("Themes") }
    public var hekate: URL { url.appendingPathComponent("Hekate") }
}

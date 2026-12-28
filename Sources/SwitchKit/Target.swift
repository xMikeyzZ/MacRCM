import Foundation
import MTPKit

/// A finished file and its place on the SD card, recognized by its content.
public struct Artifact {
    public enum Kind: String { case payload, theme, background, bootlogo }
    public let kind: Kind, source: URL, file: Planned

    public init(_ url: URL) throws {
        source = url
        let data = try Files.read(url), name = Files.safeName(url.lastPathComponent)
        switch url.pathExtension.lowercased() {
        case "bin":
            _ = try Payload(url)
            kind = .payload; file = Planned(path: "bootloader/payloads/" + name, data: data)
        case "nxtheme":
            if !Theme.isZip(data) {
                let problems = try Theme(data).problems
                guard problems.isEmpty else { throw AppError.failed("\(url.lastPathComponent) would not install: \(problems.joined(separator: ", "))") }
            }
            kind = .theme; file = Planned(path: "themes/" + name, data: data)
        case "bmp":
            switch bmpSize(data) {
            case (1280, 720)?: kind = .background; file = Planned(path: "bootloader/res/background.bmp", data: data)
            case (720, 1280)?: kind = .bootlogo; file = Planned(path: "bootloader/bootlogo.bmp", data: data)
            default: throw AppError.failed("hekate can't use \(url.lastPathComponent). Create it with \"macrcm hekate\" first.")
            }
        default:
            throw AppError.failed("Don't know where \(url.lastPathComponent) belongs. Only .bin, .nxtheme and hekate's .bmp files can be sent.")
        }
    }

    /// What is left to do on the console.
    public static func nextSteps(_ list: [Artifact]) -> [String] {
        var out: [String] = []
        let kinds = Set(list.map(\.kind))
        if kinds.contains(.theme) { out.append("Themes: open NXThemes Installer on the console, install them and restart.") }
        if kinds.contains(.background) { out.append("Background: shows up the next time hekate starts.") }
        if kinds.contains(.bootlogo) { out.append("Boot logo: a boot entry with its own logopath= keeps showing that one. bootwait=0 turns logos off.") }
        if kinds.contains(.payload) { out.append("Payloads: in hekate under Payloads.") }
        return out
    }
}

/// A mounted volume that could be the console's SD card.
public struct Card {
    public let url: URL, name: String, free: Int64, isSwitch: Bool, readOnly: Bool

    public init?(_ url: URL) {
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &dir), dir.boolValue,
              let v = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeAvailableCapacityKey, .volumeIsReadOnlyKey]) else { return nil }
        self.url = url
        name = url.lastPathComponent
        free = Int64(v.volumeAvailableCapacity ?? 0)
        readOnly = v.volumeIsReadOnly ?? false
        isSwitch = ["Nintendo", "atmosphere", "bootloader", "switch"].contains {
            var d: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path, isDirectory: &d) && d.boolValue
        }
    }

    /// External volumes, those that look like a Switch card first.
    public static func all() -> [Card] {
        let keys: Set<URLResourceKey> = [.volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey, .volumeIsLocalKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? [])
            .filter { u in
                guard u.path.hasPrefix("/Volumes/"), let v = try? u.resourceValues(forKeys: keys), v.volumeIsLocal == true else { return false }
                return v.volumeIsRemovable == true || v.volumeIsEjectable == true || v.volumeIsInternal == false
            }
            .compactMap(Card.init)
            .sorted { ($0.isSwitch ? 0 : 1, $0.name) < ($1.isSwitch ? 0 : 1, $1.name) }
    }

    /// The only card that looks like it belongs to a Switch. Never guesses between several.
    public static func find() throws -> Card {
        let all = all(), hits = all.filter(\.isSwitch)
        if hits.count == 1 { return hits[0] }
        let list = (hits.isEmpty ? all : hits).map { "\n  " + $0.url.path }.joined()
        if hits.count > 1 { throw AppError.failed("Several cards look like a Switch card. Choose one with --volume:" + list) }
        throw AppError.failed("No Switch SD card found." + (list.isEmpty ? "" : " These volumes are connected; name one with --volume if it is the right one:" + list))
    }

    public func send(_ list: [Artifact], replace: Bool, done: (Planned, Placed) -> Void) throws {
        guard !readOnly else { throw AppError.failed("\(name) is read-only. Is the lock switch of the card set?") }
        let needed = list.reduce(0) { $0 + Int64($1.file.data.count) }
        guard needed <= free else { throw AppError.failed("Not enough space on \(name): \(size(UInt64(needed))) needed, \(size(UInt64(free))) free.") }
        try Files.place(list.map(\.file), under: url, replace: replace, done: done)
    }
}

/// Sending over USB to DBI's MTP responder.
public enum MTP {
    public static func devices() -> [USBDevice] { USBTransport.devices().filter { $0.vendorID == Console.nintendo } }

    /// Same rules as for a card, except that nothing can be replaced: DBI would need a delete, which this tool never does.
    public static func send(_ list: [Artifact], over s: MTPSession, done: (Planned, Placed) -> Void) throws {
        guard let storage = try s.storages().first(where: { $0.plainName.lowercased() == "sd card" && $0.isWritable && $0.installTypes == nil })
        else { throw AppError.failed("The console offers no writable SD card. Is DBI's MTP responder running?") }
        var names: Set<String> = []
        for a in list where !names.insert(a.file.path.lowercased()).inserted { throw AppError.failed("Two files would both become \(a.file.path).") }

        func split(_ path: String) -> (folder: String, name: String) {
            ((path as NSString).deletingLastPathComponent, (path as NSString).lastPathComponent)
        }
        func content(_ i: Item) throws -> Data {
            var d = Data()
            try s.receive(i, progress: { _, _ in }) { d.append($0) }
            return d
        }
        /// Finds a file without creating anything on the way.
        func existing(_ path: String) throws -> Item? {
            var parent: UInt32?
            for part in split(path).folder.split(separator: "/") {
                let entries = try s.list(storage, parent: parent)
                guard let f = entries.items.first(where: { $0.name.lowercased() == part.lowercased() }) else {
                    // An entry that can't be read could be exactly the one looked for.
                    guard entries.unreadable == 0 else { throw AppError.failed("DBI could not describe every entry next to \(part). Nothing was sent.") }
                    return nil
                }
                guard f.isFolder else { throw AppError.failed("'\(part)' on the console is a file, not a folder.") }
                parent = f.handle
            }
            let entries = try s.list(storage, parent: parent)
            if let hit = entries.items.first(where: { $0.name.lowercased() == split(path).name.lowercased() }) { return hit }
            guard entries.unreadable == 0 else { throw AppError.failed("DBI could not describe every entry in \(split(path).folder). Nothing was sent.") }
            return nil
        }

        var conflicts: [String] = [], same: Set<String> = []
        for a in list {
            guard let hit = try existing(a.file.path) else { continue }
            if !hit.isFolder, Int(hit.size) == a.file.data.count, try content(hit) == a.file.data { same.insert(a.file.path) } else { conflicts.append(a.file.path) }
        }
        guard conflicts.isEmpty else { throw AppError.exists(conflicts) }
        let needed = list.filter { !same.contains($0.file.path) }.reduce(UInt64(0)) { $0 + UInt64($1.file.data.count) }
        guard needed <= storage.free else { throw AppError.failed("Not enough space on the console: \(size(needed)) needed, \(size(storage.free)) free.") }

        for a in list {
            if same.contains(a.file.path) { done(a.file, .identical); continue }
            // Send exactly the bytes that were checked, even if the file changed since.
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("macrcm-\(UUID().uuidString)")
            try a.file.data.write(to: temp)
            defer { try? FileManager.default.removeItem(at: temp) }
            let parent = try s.makeFolder(storage, path: split(a.file.path).folder)
            do { try s.send(file: temp, as: split(a.file.path).name, to: storage, parent: parent) { _, _ in } } catch {
                throw AppError.failed("\(error)\n\(a.file.path) may be incomplete on the console. Delete it there before you send it again.")
            }
            guard let hit = try existing(a.file.path), try content(hit) == a.file.data else {
                throw AppError.failed("\(a.file.path) did not arrive correctly. Delete it on the console before you send it again.")
            }
            done(a.file, .written)
        }
    }
}

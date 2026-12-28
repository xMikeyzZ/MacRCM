import Foundation
import MTPKit
import SwitchKit

let home = Home.standard
let library = Library(home)
let crystalID = "cafe.moya.CrystalRCM"

let help = """
macrcm – payloads for a Nintendo Switch

  macrcm                                      interactive menu
  macrcm status                               connected console, SD cards and selected payload

  macrcm payload list                         payloads in the library
  macrcm payload add <file.bin>...            copy payloads into the library
  macrcm payload info <name or file>          kind, size, checksum and warnings
  macrcm payload select <name>                mark the payload to use
  macrcm payload path [name]                  print the path, by default of the selected one
  macrcm payload rename <name> <new name>
  macrcm payload remove <name>                move to the Trash
  macrcm payload launcher [name]              show in the Finder and open CrystalRCM

  macrcm send <name or file>... --sd          copy to the SD card in this Mac
  macrcm send <name or file>... --mtp         copy to a console running DBI's MTP responder

SD card:          --volume <path>              --dry-run
MTP:              --device <number>
Everywhere:       --json for list, info and status

Existing files are never overwritten. --replace moves the old file to a backup folder first; not available with --mtp.
Exit codes: 0 done, 1 failed, 2 wrong usage, 3 a different file is already there.
"""

struct Args {
    var rest: [String]
    init(_ a: [String]) { rest = a }

    mutating func flag(_ name: String) -> Bool {
        guard let i = options.first(where: { rest[$0] == name }) else { return false }
        rest.remove(at: i)
        return true
    }
    mutating func value(_ name: String) throws -> String? {
        guard let i = options.first(where: { rest[$0] == name || rest[$0].hasPrefix(name + "=") }) else { return nil }
        if rest[i] != name { return String(rest.remove(at: i).dropFirst(name.count + 1)) }
        guard i + 1 < rest.count else { throw AppError.usage("\(name) needs a value.") }
        defer { rest.removeSubrange(i...(i + 1)) }
        return rest[i + 1]
    }
    /// Everything after "--" is a file name, even if it starts with a dash.
    private var options: Range<Int> { 0..<(rest.firstIndex(of: "--") ?? rest.count) }

    /// What is left once all options have been taken.
    mutating func words(_ count: ClosedRange<Int>, _ usage: String) throws -> [String] {
        if let bad = options.first(where: { rest[$0].hasPrefix("--") }) { throw AppError.usage("Unknown option here: \(rest[bad])") }
        if let i = rest.firstIndex(of: "--") { rest.remove(at: i) }
        guard count.contains(rest.count) else { throw AppError.usage("Usage: macrcm \(usage)") }
        return rest
    }
}

func fileURL(_ path: String) -> URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }

func json(_ object: Any) throws {
    print(String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), as: UTF8.self))
}

/// Says what happened to one file.
func report(_ file: Planned, _ result: Placed) {
    switch result {
    case .written: print("  ✓ \(file.path)")
    case .identical: print("  – \(file.path) is already there, unchanged")
    case .replaced(let b): print("  ✓ \(file.path)\n    old file: \(b.path)")
    }
}

// MARK: Sending

func openConsole(_ key: String?) throws -> MTPSession {
    let all = MTP.devices()
    guard !all.isEmpty else {
        throw AppError.failed("No console found. Start DBI on the Switch, choose \"Run MTP responder\" and check the cable.")
    }
    var index = 0
    if let key {
        guard let n = Int(key), all.indices.contains(n - 1) else { throw AppError.usage("--device takes a number from 1 to \(all.count).") }
        index = n - 1
    } else if all.count > 1 { throw AppError.usage("Several consoles are connected. Choose one with --device 1 to \(all.count).") }
    return try MTPSession(try USBTransport(all[index]))
}

func sendToCard(_ list: [Artifact], _ card: Card, replace: Bool) throws {
    print("  To the SD card \(card.name):")
    try card.send(list, replace: replace, done: report)
    print("  hekate shows it under Payloads. Eject the card in the Finder before you take it out.")
}

func sendToConsole(_ list: [Artifact], _ key: String?) throws {
    let s = try openConsole(key)
    defer { s.close() }
    print("  To the SD card in \(s.deviceName.isEmpty ? "the console" : s.deviceName), over MTP:")
    try MTP.send(list, over: s, done: report)
    print("  hekate shows it under Payloads.")
}

/// A path, or the name of a payload in the library.
func artifact(_ word: String) throws -> Artifact {
    let url = fileURL(word)
    if FileManager.default.fileExists(atPath: url.path) || word.contains("/") { return try Artifact(url) }
    guard ["", "bin"].contains(url.pathExtension.lowercased()) || (try? library.find(word)) != nil else { throw AppError.failed("File not found: \(url.path)") }
    return try Artifact(try library.find(word).url)
}

func openLauncher(_ p: Payload) throws {
    func open(_ args: [String]) throws -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = args
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
    guard try open(["-b", crystalID]) else { throw AppError.failed("CrystalRCM is not installed.") }
    _ = try open(["-R", p.url.path])
    print("  Choose this file in CrystalRCM: \(p.url.path)")
    print("  If auto-push is on there, it sends its own last payload as soon as a console is in RCM.")
}

// MARK: Commands

func runStatus(_ input: Args) throws {
    var args = input
    let asJSON = args.flag("--json")
    _ = try args.words(0...0, "status [--json]")
    let console = Console.connected(), cards = Card.all(), selected = library.selected()
    if asJSON {
        return try json([
            "console": console.rawValue, "mtp": MTP.devices().count, "home": home.url.path, "selectedPayload": selected?.name as Any? ?? NSNull(),
            "cards": cards.map { ["path": $0.url.path, "looksLikeSwitch": $0.isSwitch, "free": $0.free] as [String: Any] },
        ] as [String: Any])
    }
    statusLines(console, cards, selected).forEach { print("  " + $0) }
}

func statusLines(_ console: Console, _ cards: [Card], _ selected: Payload?) -> [String] {
    let c: String
    switch console {
    case .rcm: c = "in RCM, waiting for a payload"
    case .running: c = "connected" + (MTP.devices().isEmpty ? ", but without MTP. Start DBI's MTP responder to send files." : " and ready for files over MTP")
    case .none: c = "not connected"
    }
    return ["Console    " + c]
        + (cards.isEmpty ? ["SD card    none"] : cards.map { "SD card    \($0.url.path)  \(size(UInt64($0.free))) free" + ($0.isSwitch ? "" : "  (does not look like a Switch card)") })
        + ["Payload    " + (selected.map { "\($0.name)  (\($0.kind))" } ?? "none selected"), "Folder     " + home.url.path]
}

func runPayload(_ input: Args) throws {
    var args = input
    guard let command = args.rest.first else { throw AppError.usage("Usage: macrcm payload list|add|info|select|path|rename|remove|launcher") }
    args.rest.removeFirst()
    func object(_ p: Payload, _ selected: String?) -> [String: Any] {
        ["name": p.name, "path": p.url.path, "kind": p.kind, "size": p.size, "sha256": p.sha256, "warnings": p.warnings, "selected": p.name == selected]
    }
    func chosen(_ w: [String]) throws -> Payload {
        if let n = w.first { return try library.find(n) }
        guard let p = library.selected() else { throw AppError.failed("No payload is selected. Use: macrcm payload select <name>") }
        return p
    }
    switch command {
    case "list":
        let asJSON = args.flag("--json")
        _ = try args.words(0...0, "payload list [--json]")
        let all = try library.all(), selected = library.selected()?.name
        if asJSON { return try json(all.map { object($0, selected) }) }
        if all.isEmpty { print("  No payloads yet. Add one with: macrcm payload add <file.bin>") }
        let width = all.map(\.name.count).max() ?? 0
        for p in all {
            print("  \(p.name == selected ? "•" : " ") " + p.name.padding(toLength: width, withPad: " ", startingAt: 0) + "  \(p.kind)  \(size(UInt64(p.size)))")
        }
    case "add":
        let replace = args.flag("--replace")
        let w = try args.words(1...1000, "payload add <file.bin>... [--replace]")
        try library.add(w.map(fileURL), replace: replace, done: report)
        for u in w { try Payload(fileURL(u)).warnings.forEach { print("  Note: \($0)") } }
    case "info":
        let asJSON = args.flag("--json")
        let w = try args.words(1...1, "payload info <name or file> [--json]")
        let p = try (w[0].contains("/") || FileManager.default.fileExists(atPath: fileURL(w[0]).path)) ? Payload(fileURL(w[0])) : library.find(w[0])
        if asJSON { return try json(object(p, library.selected()?.name)) }
        describe(p).forEach { print("  " + $0) }
    case "select":
        let p = try library.find(try args.words(1...1, "payload select <name>")[0])
        try library.select(p)
        print("  Selected: \(p.name)")
    case "path": print(try chosen(try args.words(0...1, "payload path [name]")).url.path)
    case "rename":
        let w = try args.words(2...2, "payload rename <name> <new name>")
        print("  Now called \(try library.rename(try library.find(w[0]), to: w[1]).name)")
    case "remove":
        let p = try library.find(try args.words(1...1, "payload remove <name>")[0])
        try library.remove(p)
        print("  Moved to the Trash: \(p.name)")
    case "launcher": try openLauncher(try chosen(try args.words(0...1, "payload launcher [name]")))
    default: throw AppError.usage("There is no command 'payload \(command)'. See macrcm help.")
    }
}

func describe(_ p: Payload) -> [String] {
    ["Name       \(p.name)", "Looks like \(p.kind)", "Size       \(p.size) bytes", "SHA-256    \(p.sha256)"] + p.warnings.map { "Note: \($0)" }
}

func runSend(_ input: Args) throws {
    var args = input
    let sd = args.flag("--sd"), mtp = args.flag("--mtp"), replace = args.flag("--replace"), dry = args.flag("--dry-run")
    let volume = try args.value("--volume"), device = try args.value("--device")
    let w = try args.words(1...1000, "send <name or file>... --sd|--mtp")
    guard (sd || volume != nil) != mtp else { throw AppError.usage("Say where to send: --sd or --mtp") }
    guard !mtp || !replace else { throw AppError.usage("--replace does not work with --mtp. Delete the old file on the console first.") }
    guard mtp || device == nil else { throw AppError.usage("--device only works with --mtp.") }
    let list = try w.map(artifact)
    if dry {
        for a in list { print("  \(a.source.lastPathComponent) → \(a.file.path)") }
        print("  Nothing was sent.")
        return
    }
    if mtp { return try sendToConsole(list, device) }
    let card: Card
    if let volume {
        guard let c = Card(fileURL(volume)) else { throw AppError.failed("Not a folder: \(volume)") }
        card = c
    } else { card = try Card.find() }
    try sendToCard(list, card, replace: replace)
}

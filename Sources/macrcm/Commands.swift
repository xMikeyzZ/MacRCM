import Foundation
import MTPKit
import SwitchKit

let home = Home.standard
let library = Library(home)
let crystalID = "cafe.moya.CrystalRCM"

let help = """
macrcm – payloads and backgrounds for a Nintendo Switch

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

  macrcm theme create <image> --menu <home,lock,…|all> [--name <name>] [--author <name>]
  macrcm theme info <file.nxtheme>            check a theme
  macrcm theme menus                          list the menus

  macrcm hekate background <image>            background for hekate's menu
  macrcm hekate bootlogo <image>              boot logo; --already-turned if it is upright 720 × 1280

  macrcm send <file or payload>... --sd       copy to the SD card in this Mac
  macrcm send <file or payload>... --mtp      copy to a console running DBI's MTP responder

Creating images:  --fit fill|contain|stretch   --out <folder>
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

// MARK: Creating

/// Creates themes in `folder` and returns the files.
func createThemes(_ image: URL, _ menus: [ThemeMenu], name: String, author: String, fit: Fit, folder: URL, replace: Bool) throws -> [URL] {
    let picture = try screenPicture(image, fit)
    let files = try menus.map { m in
        Planned(path: "\(Files.safeName(name))-\(m.rawValue).nxtheme", data: try Theme.make(picture, menu: m, name: name, author: author))
    }
    return try save(files, folder, replace)
}

func createHekate(_ image: URL, logo: Bool, alreadyTurned: Bool, fit: Fit, folder: URL, replace: Bool) throws -> [URL] {
    let picture: Picture
    if logo, alreadyTurned {
        picture = try Picture(try Picture.open(image), width: Picture.screen.height, height: Picture.screen.width, fit: fit)
    } else {
        let upright = try screenPicture(image, fit)
        picture = logo ? upright.turnedCounterclockwise() : upright
    }
    let name = Files.safeName(image.deletingPathExtension().lastPathComponent)
    return try save([Planned(path: name + (logo ? "-bootlogo.bmp" : "-background.bmp"), data: picture.bmp)], folder, replace)
}

private func screenPicture(_ url: URL, _ fit: Fit) throws -> Picture {
    let image = try Picture.open(url)
    if image.width < Picture.screen.width, image.height < Picture.screen.height {
        print("  Note: the image is only \(image.width) × \(image.height), so it will look blurry on 1280 × 720.")
    }
    if image.width < image.height { print("  Note: the image is upright, the screen is not. See --fit.") }
    return try Picture(image, width: Picture.screen.width, height: Picture.screen.height, fit: fit)
}

private func save(_ files: [Planned], _ folder: URL, _ replace: Bool) throws -> [URL] {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    print("  In \(folder.path):")
    try Files.place(files, under: folder, replace: replace, done: report)
    return files.map { folder.appendingPathComponent($0.path) }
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
    printNext(list)
    print("  Eject the card in the Finder before you take it out.")
}

func sendToConsole(_ list: [Artifact], _ key: String?) throws {
    let s = try openConsole(key)
    defer { s.close() }
    print("  To the SD card in \(s.deviceName.isEmpty ? "the console" : s.deviceName), over MTP:")
    try MTP.send(list, over: s, done: report)
    printNext(list)
}

private func printNext(_ list: [Artifact]) {
    print("")
    for line in Artifact.nextSteps(list) { print("  " + line) }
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

func describe(_ t: Theme) -> [String] {
    ["Name     \(t.name)", "Author   \(t.author.isEmpty ? "–" : t.author)", "Menu     \(ThemeMenu(rawValue: t.menu)?.title ?? t.menu)", "Version  \(t.version)",
     "Inside   " + t.files.sorted { $0.key < $1.key }.map { "\($0.key) (\(size(UInt64($0.value.count))))" }.joined(separator: ", ")]
}

private func fitOption(_ args: inout Args) throws -> Fit {
    guard let v = try args.value("--fit") else { return .fill }
    guard let f = Fit(rawValue: v) else { throw AppError.usage("--fit takes fill, contain or stretch.") }
    return f
}

func runTheme(_ input: Args) throws {
    var args = input
    guard let command = args.rest.first else { throw AppError.usage("Usage: macrcm theme create|info|menus") }
    args.rest.removeFirst()
    switch command {
    case "menus":
        _ = try args.words(0...0, "theme menus")
        for m in ThemeMenu.allCases { print("  " + m.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0) + m.title) }
    case "info":
        let asJSON = args.flag("--json")
        let t = try Theme(try Files.read(fileURL(try args.words(1...1, "theme info <file.nxtheme> [--json]")[0])))
        if asJSON {
            try json(["name": t.name, "author": t.author, "menu": t.menu, "version": t.version, "files": t.files.mapValues(\.count), "problems": t.problems] as [String: Any])
        } else { describe(t).forEach { print("  " + $0) } }
        if !t.problems.isEmpty { throw AppError.failed("This theme would not install: " + t.problems.joined(separator: ", ")) }
    case "create":
        let fit = try fitOption(&args), replace = args.flag("--replace"), out = try args.value("--out")
        let name = try args.value("--name"), author = try args.value("--author") ?? "", menus = try args.value("--menu")
        let w = try args.words(1...1, "theme create <image> --menu <home,lock,…|all>")
        guard let menus else { throw AppError.usage("Say for which menus, for example --menu home,lock or --menu all") }
        let image = fileURL(w[0])
        _ = try createThemes(image, try ThemeMenu.parse(menus), name: name ?? image.deletingPathExtension().lastPathComponent,
                             author: author, fit: fit, folder: out.map(fileURL) ?? home.themes, replace: replace)
    default: throw AppError.usage("There is no command 'theme \(command)'. See macrcm help.")
    }
}

func runHekate(_ input: Args) throws {
    var args = input
    guard let command = args.rest.first, ["background", "bootlogo"].contains(command) else { throw AppError.usage("Usage: macrcm hekate background|bootlogo <image>") }
    args.rest.removeFirst()
    let logo = command == "bootlogo"
    let fit = try fitOption(&args), replace = args.flag("--replace"), out = try args.value("--out"), turned = logo && args.flag("--already-turned")
    let w = try args.words(1...1, "hekate \(command) <image>")
    _ = try createHekate(fileURL(w[0]), logo: logo, alreadyTurned: turned, fit: fit, folder: out.map(fileURL) ?? home.hekate, replace: replace)
}

func runSend(_ input: Args) throws {
    var args = input
    let sd = args.flag("--sd"), mtp = args.flag("--mtp"), replace = args.flag("--replace"), dry = args.flag("--dry-run")
    let volume = try args.value("--volume"), device = try args.value("--device")
    let w = try args.words(1...1000, "send <file or payload>... --sd|--mtp")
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

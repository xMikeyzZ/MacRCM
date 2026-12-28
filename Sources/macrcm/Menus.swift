import Foundation
import SwitchKit
import TerminalUI

/// The interactive menu. It does the same as the commands and uses the same functions.
struct Menus {
    func run() throws {
        Screen.enter()
        defer { Screen.leave() }
        Screen.reveal()
        var cursor = 0, note: String?
        while true {
            let selected = library.selected()
            let rows = [
                Row("Payloads", selected?.name ?? "none selected"),
                Row("Switch backgrounds", "NXThemes"),
                Row("hekate background", "1280 × 720"),
                Row("hekate boot logo", "720 × 1280"),
                Row("Send files", "SD card or DBI"),
                Row("Connected devices"),
            ]
            guard case .open(let i) = try List.select(["MacRCM"], rows, root: true, note: note, cursor: &cursor) else { continue }
            note = nil
            // An error goes back here and is shown below the list.
            do {
                switch i {
                case 0: try payloads()
                case 1: try themes()
                case 2: try hekate(logo: false)
                case 3: try hekate(logo: true)
                case 4: try finished()
                default: try devices()
                }
            } catch let q as Quit { throw q } catch { note = message(error) }
        }
    }

    // MARK: Payloads

    private func payloads() throws {
        let path = ["MacRCM", "Payloads"]
        var cursor = 0, note: String?
        while true {
            let all = try library.all(), selected = library.selected()?.name
            let rows = all.map { Row($0.name, $0.kind, marked: $0.name == selected) }
            let choice = try List.select(path, rows, keys: [("a", "add")] + (all.isEmpty ? [] : [("s", "send"), ("i", "info"), ("n", "rename"), ("x", "remove"), ("l", "CrystalRCM")]),
                                         enter: "select", empty: "No payloads yet. Press a to add one, for example hekate.", note: note, cursor: &cursor)
            note = nil
            do {
                switch choice {
                case .open(let i): try library.select(all[i])
                case .key("a"):
                    let files = try choose(path + ["Add"], types: ["bin"], multiple: true)
                    guard !files.isEmpty else { continue }
                    if let replace = try confirmReplace(path, { try library.add(files, replace: $0) }) { try library.add(files, replace: replace) }
                    note = try files.flatMap { try Payload($0).warnings }.first
                    // The first payload is most likely the one to use.
                    if library.selected() == nil, let first = try library.all().first { try library.select(first) }
                case .key("s"): try send([all[cursor].url], path)
                case .key("i"): try List.working(path + [all[cursor].name]) { describe(all[cursor]).forEach { print("  " + $0) } }
                case .key("n"):
                    guard let name = try List.ask(path + ["Rename"], ["New name for \(all[cursor].name):"]), !name.isEmpty else { continue }
                    _ = try library.rename(all[cursor], to: name)
                case .key("x"):
                    var c = 0
                    if case .open(0) = try List.select(path + ["Remove"], [Row("Move \(all[cursor].name) to the Trash"), Row("Keep it")], cursor: &c) { try library.remove(all[cursor]) }
                case .key("l"): try List.working(path + ["CrystalRCM"]) { try openLauncher(all[cursor]) }
                default: return
                }
            } catch let q as Quit { throw q } catch { note = message(error) }
        }
    }

    // MARK: Creating

    private func themes() throws {
        let path = ["MacRCM", "Switch backgrounds"]
        guard let image = try choose(path, types: nil, multiple: false).first else { return }
        _ = try Picture.open(image) // complain now, not after all the questions
        var marked: Set<Int> = [], cursor = 0, note: String? = "Mark the menus that get this image."
        let menus = ThemeMenu.allCases
        menu: while true {
            let rows = menus.enumerated().map { Row($1.title, $1.rawValue, marked: marked.contains($0)) }
            switch try List.select(path + [image.lastPathComponent], rows, keys: [(" ", "mark"), ("a", "all"), ("c", "continue")], enter: "mark", note: note, cursor: &cursor) {
            case .open(let i): marked.formSymmetricDifference([i])
            case .key(" "): marked.formSymmetricDifference([cursor]); cursor += 1
            case .key("a"): marked = marked.count == menus.count ? [] : Set(menus.indices)
            case .key("c"):
                if !marked.isEmpty { break menu }
                note = "Mark at least one menu with the space bar."
            default: return
            }
        }
        guard let fit = try chooseFit(path) else { return }
        let suggestion = image.deletingPathExtension().lastPathComponent
        guard let typed = try List.ask(path + ["Name"], ["Name of the theme. Leave it empty for \"\(suggestion)\"."]),
              let author = try List.ask(path + ["Author"], ["Author. Can be left empty."]) else { return }
        let name = typed.trimmingCharacters(in: .whitespaces).isEmpty ? suggestion : typed
        try create(path) { replace in
            try createThemes(image, marked.sorted().map { menus[$0] }, name: name, author: author, fit: fit, folder: home.themes, replace: replace)
        }
    }

    private func hekate(logo: Bool) throws {
        let path = ["MacRCM", logo ? "hekate boot logo" : "hekate background"]
        guard let image = try choose(path, types: nil, multiple: false).first else { return }
        let opened = try Picture.open(image)
        var turned = false
        if logo, opened.width < opened.height {
            var c = 0
            guard case .open(let i) = try List.select(path, [Row("Turn it for me", "the image looks right as it is"), Row("It is already turned", "made for hekate")],
                                                      note: "The image is upright. hekate needs boot logos turned by 90°.", cursor: &c) else { return }
            turned = i == 1
        }
        guard let fit = try chooseFit(path) else { return }
        try create(path) { try createHekate(image, logo: logo, alreadyTurned: turned, fit: fit, folder: home.hekate, replace: $0) }
    }

    private func chooseFit(_ path: [String]) throws -> Fit? {
        var c = 0
        guard case .open(let i) = try List.select(path + ["Size"], Fit.allCases.map { Row($0.rawValue.capitalized, $0.explanation) }, cursor: &c) else { return nil }
        return Fit.allCases[i]
    }

    /// Creates files, asks before replacing, and offers to send the result.
    private func create(_ path: [String], _ work: (Bool) throws -> [URL]) throws {
        var files: [URL] = []
        func attempt(_ replace: Bool) throws { try List.working(path + ["Create"]) { files = try work(replace) } }
        do { try attempt(false) } catch AppError.exists(let names) {
            guard try askReplace(path, names) else { return }
            try attempt(true)
        }
        try send(files, path)
    }

    // MARK: Sending

    private func finished() throws {
        let path = ["MacRCM", "Send files"]
        var marked: Set<URL> = [], cursor = 0
        while true {
            let files = [home.themes, home.hekate].flatMap { f in
                ((try? FileManager.default.contentsOfDirectory(at: f, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
                    .filter { ["nxtheme", "bmp"].contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            }
            let rows = files.map { Row($0.lastPathComponent, $0.deletingLastPathComponent().lastPathComponent, marked: marked.contains($0)) }
            switch try List.select(path, rows, keys: (files.isEmpty ? [] : [(" ", "mark")]) + [("o", "other files")], enter: marked.isEmpty ? "send" : "send marked",
                                   empty: "Nothing created yet. Payloads are sent from their own list.", cursor: &cursor) {
            case .open(let i): try send(marked.isEmpty ? [files[i]] : files.filter(marked.contains), path); marked = []
            case .key(" "): marked.formSymmetricDifference([files[cursor]]); cursor += 1
            case .key("o"):
                let other = try choose(path, types: ["bin", "nxtheme", "bmp"], multiple: true)
                if !other.isEmpty { try send(other, path) }
            default: return
            }
        }
    }

    private func send(_ urls: [URL], _ parent: [String]) throws {
        let list = try urls.map { try Artifact($0) }, path = parent + ["Send"]
        var cursor = 0, note: String?
        while true {
            let cards = Card.all().filter { !$0.readOnly }
            let rows = cards.map { Row("SD card \($0.name)", $0.isSwitch ? $0.url.path : "does not look like a Switch card") }
                + [Row("Console over USB", MTP.devices().isEmpty ? "start DBI's MTP responder" : "ready")]
            switch try List.select(path, rows, keys: [("r", "refresh")], enter: "send", note: note, cursor: &cursor) {
            case .key("r"): note = nil
            case .key: return
            case .open(let i):
                do {
                    guard i < cards.count else { return try List.working(path, ["Keep the console connected.", ""]) { try sendToConsole(list, nil) } }
                    do { try List.working(path) { try sendToCard(list, cards[i], replace: false) } } catch AppError.exists(let names) {
                        guard try askReplace(path, names) else { continue }
                        try List.working(path) { try sendToCard(list, cards[i], replace: true) }
                    }
                    return
                } catch let q as Quit { throw q } catch { note = message(error) }
            }
        }
    }

    private func devices() throws {
        var cursor = 0
        while true {
            let lines = statusLines(Console.connected(), Card.all(), library.selected()).joined(separator: "\n")
            guard case .key("r") = try List.select(["MacRCM", "Connected devices"], [], keys: [("r", "refresh")], empty: lines, cursor: &cursor) else { return }
        }
    }

    // MARK: Questions

    private func askReplace(_ path: [String], _ names: [String]) throws -> Bool {
        var c = 0
        let more = names.count > 4 ? "\nand \(names.count - 4) more" : ""
        return try List.select(path, [Row("Keep the old files"), Row("Replace them", "the old ones go to a backup folder")], enter: "choose",
                               note: "Already there with different content:\n" + names.prefix(4).joined(separator: "\n") + more, cursor: &c) == .open(1)
    }

    /// Tries `work` without replacing. Returns nil if that worked or the user said no, true if it should be repeated with replacing.
    private func confirmReplace(_ path: [String], _ work: (Bool) throws -> Void) throws -> Bool? {
        do { try work(false); return nil } catch AppError.exists(let names) { return try askReplace(path, names) ? true : nil }
    }

    /// Files from the file window, or dragged into the terminal when no window can be shown.
    private func choose(_ path: [String], types: [String]?, multiple: Bool) throws -> [URL] {
        var useWindow = false
        if FilePicker.isAvailable {
            var c = 0
            guard case .open(let i) = try List.select(path, [Row("Choose in a window"), Row("Drag into the terminal", "or type a path")], enter: "choose", cursor: &c) else { return [] }
            useWindow = i == 0
        }
        if useWindow {
            Screen.draw(path, ["  Choose in the window that just opened."])
            return FilePicker.pick(types: types, multiple: multiple, message: multiple ? "Choose files" : "Choose an image")
        }
        let files = splitPaths(try List.ask(path, ["Drag \(multiple ? "files" : "an image") in here, then press Enter."]) ?? "").map { URL(fileURLWithPath: $0) }
        guard multiple || files.count < 2 else { throw AppError.failed("Only one image at a time.") }
        return files
    }
}

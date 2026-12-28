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
                Row("Connected devices"),
            ]
            guard case .open(let i) = try List.select(["MacRCM"], rows, root: true, note: note, cursor: &cursor) else { continue }
            note = nil
            // An error goes back here and is shown below the list.
            do {
                switch i {
                case 0: try payloads()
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
            let choice = try List.select(path, rows, keys: [("a", "add")] + (all.isEmpty ? [] : [("s", "select"), ("i", "info"), ("n", "rename"), ("x", "remove")]),
                                         enter: "send", empty: "No payloads yet. Press a to add one, for example hekate.", note: note, cursor: &cursor)
            note = nil
            do {
                switch choice {
                case .open(let i): try send([all[i].url], path)
                case .key("a"):
                    let files = try choose(path + ["Add"])
                    guard !files.isEmpty else { continue }
                    if let replace = try confirmReplace(path, { try library.add(files, replace: $0) }) { try library.add(files, replace: replace) }
                    note = try files.flatMap { try Payload($0).warnings }.first
                    // The first payload is most likely the one to use.
                    if library.selected() == nil, let first = try library.all().first { try library.select(first) }
                case .key("s"): try library.select(all[cursor])
                case .key("i"): try List.working(path + [all[cursor].name]) { describe(all[cursor]).forEach { print("  " + $0) } }
                case .key("n"):
                    guard let name = try List.ask(path + ["Rename"], ["New name for \(all[cursor].name):"]), !name.isEmpty else { continue }
                    _ = try library.rename(all[cursor], to: name)
                case .key("x"):
                    var c = 0
                    if case .open(0) = try List.select(path + ["Remove"], [Row("Move \(all[cursor].name) to the Trash"), Row("Keep it")], cursor: &c) { try library.remove(all[cursor]) }
                default: return
                }
            } catch let q as Quit { throw q } catch { note = message(error) }
        }
    }

    // MARK: Sending

    private func send(_ urls: [URL], _ parent: [String]) throws {
        let list = try urls.map { try Artifact($0) }, path = parent + ["Send"]
        var cursor = 0, note: String?
        while true {
            let cards = Card.all().filter { !$0.readOnly }
            let rcm = RCM.connected, mtp = !MTP.devices().isEmpty
            let rows = cards.map { Row("SD card \($0.name)", $0.isSwitch ? $0.url.path : "does not look like a Switch card") }
                + [Row("Console in RCM", rcm ? "ready" : "connect while holding volume +"),
                   Row("Console over USB", mtp ? "ready" : "start DBI's MTP responder")]
            let snapshot = (cards.map { $0.url.path }, rcm, mtp)
            let watch = {
                (Card.all().filter { !$0.readOnly }.map { $0.url.path }, RCM.connected, !MTP.devices().isEmpty) != snapshot
            }
            switch try List.select(path, rows, keys: [("r", "refresh")], enter: "send", note: note, watch: watch, cursor: &cursor) {
            case .changed, .key("r"): note = nil
            case .key: return
            case .open(let i):
                do {
                    if i == cards.count {
                        return try List.working(path, ["Keep the console connected.", ""]) { try sendToRCM(list) }
                    }
                    if i == cards.count + 1 {
                        return try List.working(path, ["Keep the console connected.", ""]) { try sendToConsole(list, nil) }
                    }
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
            let console = Console.connected(), cards = Card.all()
            let lines = statusLines(console, cards, library.selected()).joined(separator: "\n")
            let snapshot = (console, cards.map { $0.url.path })
            let watch = { (Console.connected(), Card.all().map { $0.url.path }) != snapshot }
            switch try List.select(["MacRCM", "Connected devices"], [], keys: [("r", "refresh")], empty: lines, watch: watch, cursor: &cursor) {
            case .changed, .key("r"): continue
            default: return
            }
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
    private func choose(_ path: [String]) throws -> [URL] {
        var useWindow = false
        if FilePicker.isAvailable {
            var c = 0
            guard case .open(let i) = try List.select(path, [Row("Choose in a window"), Row("Drag into the terminal", "or type a path")], enter: "choose", cursor: &c) else { return [] }
            useWindow = i == 0
        }
        if useWindow {
            Screen.draw(path, ["  Choose in the window that just opened."])
            return FilePicker.pick(types: ["bin"], message: "Choose payloads")
        }
        return splitPaths(try List.ask(path, ["Drag files in here, then press Enter."]) ?? "").map { URL(fileURLWithPath: $0) }
    }
}

import Foundation

public struct Row {
    public var text: String, detail: String, marked: Bool
    public init(_ text: String, _ detail: String = "", marked: Bool = false) { self.text = text; self.detail = detail; self.marked = marked }
}

public enum Choice: Equatable { case open(Int), key(Character), changed }

public enum List {
    /// Shows a list and waits for a choice. `cursor` survives redraws; `note` is a message, `enter` says what Enter does.
    /// The keys b (back) and q (quit) are always there.
    /// `watch` is polled about twice a second; a true result redraws the list, so it can reflect state that
    /// changes outside the keyboard — a console being plugged in, for instance.
    public static func select(_ path: [String], _ rows: [Row], keys extra: [(Character, String)] = [], enter: String = "open",
                              root: Bool = false, empty: String = "", note: String? = nil, watch: (() -> Bool)? = nil, cursor: inout Int) throws -> Choice {
        let keys = extra + (root ? [] : [("b", "back")]) + [("q", "quit")]
        var typed = ""
        while true {
            let (height, width) = Screen.size
            let foot = note.map { [""] + $0.components(separatedBy: "\n").map { "  " + Style.accent(fit($0, width - 4)) } } ?? []
            var hints = (rows.isEmpty ? [] : [Hint("↑↓", "move"), Hint("⏎", enter)])
                + keys.map { Hint($0.0 == " " ? "space" : String($0.0), $0.1) }
            // Too narrow: give up the obvious hint first, then from the back, but always keep back and quit.
            let fixed = root ? 1 : 2
            while hints.reduce(-3, { $0 + $1.width + 3 }) > width - 4, hints.count > fixed {
                hints.remove(at: hints[0].key == "↑↓" ? 0 : hints.count - fixed - 1)
            }
            let space = max(3, height - Screen.header(path).count - foot.count - 1)
            cursor = min(max(cursor, 0), max(rows.count - 1, 0))
            // Scrolled lists give up two lines for the "more" markers.
            let shown = rows.count <= space ? rows.count : max(1, space - 2)
            let first = min(max(0, cursor - shown / 2), rows.count - shown)
            var body: [String] = rows.isEmpty ? empty.components(separatedBy: "\n").map { "  " + Style.dim($0) } : []
            if rows.count > space { body.append(Style.dim(first > 0 ? "      ↑ \(first) more" : "")) }
            for i in first..<(first + shown) {
                let r = rows[i]
                // The name matters more than the detail, which is shortened or dropped first.
                let detail = fit(r.detail, max(0, width - 11 - r.text.count))
                let marker = r.marked ? "•" : " ", num = String(format: "%2d", i + 1)
                let name = pad(r.text, max(8, width - 9 - detail.count))
                let whole = marker + " " + num + "  " + name + detail + " "
                // The index is a jump-to affordance, not a label: it recedes unless the row is the one in focus.
                if i == cursor { body.append(Style.selected(whole)) }
                else if r.marked { body.append(Style.accent(whole)) }
                else { body.append(marker + " " + Style.dim(num) + "  " + name + detail + " ") }
            }
            let below = rows.count - first - shown
            if rows.count > space { body.append(Style.dim(below > 0 ? "      ↓ \(below) more" : "")) }
            Screen.draw(path, body + foot, hints: hints)

            let key = try Keyboard.key(drawnFor: (height, width), until: watch)
            if key == .resized { continue }
            if key == .updated { return .changed }
            if case .char(let c) = key, let digit = c.wholeNumberValue {
                typed = String((typed + String(digit)).suffix(4))
                if Int(typed).map({ rows.indices.contains($0 - 1) }) != true { typed = String(digit) }
                guard let n = Int(typed), rows.indices.contains(n - 1) else { typed = ""; continue }
                cursor = n - 1
                if rows.count <= 9 { return .open(cursor) } // otherwise the number only moves the cursor
                continue
            }
            typed = ""
            switch key {
            case .up: cursor -= 1
            case .down: cursor += 1
            case .pageUp: cursor -= shown
            case .pageDown: cursor += shown
            case .enter, .right: if rows.indices.contains(cursor) { return .open(cursor) }
            case .escape, .left, .backspace: if !root { return .key("b") }
            case .char(let c):
                let l = Character(c.lowercased())
                guard keys.contains(where: { $0.0 == l }) else { continue }
                if l == "q" { throw Quit() }
                return .key(l)
            case .other, .resized, .updated: break
            }
        }
    }

    /// Asks for one line of text; nil if Esc was pressed.
    public static func ask(_ path: [String], _ question: [String]) throws -> String? {
        try Screen.scrolling(path, question.map { "  " + $0 } + [""], hints: [Hint("⏎", "continue"), Hint("esc", "cancel")]) { try Keyboard.line() }
    }

    /// Runs `work`, which can print, and keeps the result on screen until a key is pressed.
    public static func working(_ path: [String], _ body: [String] = [], _ work: () throws -> Void) throws {
        try Screen.scrolling(path, body.map { "  " + $0 }, hints: [Hint("ctrl-c", "stop")]) {
            Screen.setKeys(signals: true)
            do { defer { Screen.setKeys(signals: false) }; try work() }
            Keyboard.discardInput()
            Screen.hints([Hint("any key", "continue")])
            _ = try Keyboard.key()
        }
    }
}

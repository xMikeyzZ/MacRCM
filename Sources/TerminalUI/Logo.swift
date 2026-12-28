import Foundation

/// The logo in two complete sizes. It is never cropped: a window that can't hold one size gets the next.
struct Logo {
    let art: [String]
    /// One orange per line, from bright letters to dark drips (256-color palette).
    let shades: [Int]

    static let large = Logo(art: """
 ███▄ ▄███▓ ▄▄▄       ▄████▄   ██▀███   ▄████▄   ███▄ ▄███▓
▓██▒▀█▀ ██▒▒████▄    ▒██▀ ▀█  ▓██ ▒ ██▒▒██▀ ▀█  ▓██▒▀█▀ ██▒
▓██    ▓██░▒██  ▀█▄  ▒▓█    ▄ ▓██ ░▄█ ▒▒▓█    ▄ ▓██    ▓██░
▒██    ▒██ ░██▄▄▄▄██ ▒▓▓▄ ▄██▒▒██▀▀█▄  ▒▓▓▄ ▄██▒▒██    ▒██
▒██▒   ░██▒ ▓█   ▓██▒▒ ▓███▀ ░░██▓ ▒██▒▒ ▓███▀ ░▒██▒   ░██▒
░ ▒░   ░  ░ ▒▒   ▓▒█░░ ░▒ ▒  ░░ ▒▓ ░▒▓░░ ░▒ ▒  ░░ ▒░   ░  ░
░  ░      ░  ▒   ▒▒ ░  ░  ▒     ░▒ ░ ▒░  ░  ▒   ░  ░      ░
░      ░     ░   ▒   ░          ░░   ░ ░        ░      ░
       ░         ░  ░░ ░         ░     ░ ░             ░
                     ░                 ░
""".components(separatedBy: "\n"), shades: [220, 214, 214, 208, 208, 202, 166, 130, 94, 94])

    static let small = Logo(art: """
█▄ ▄█ ▄▀▀▄ ▄▀▀▀  █▀▀▄ ▄▀▀▀ █▄ ▄█
█ ▀ █ █▀▀█ █     █▀█  █    █ ▀ █
▓   ▓ ▓  ▓ ▀▄▄▄  ▓  ▓ ▀▄▄▄ ▓   ▓
░   ░ ░     ░    ░  ░  ░   ░   ░
""".components(separatedBy: "\n"), shades: [220, 214, 208, 130])

    /// The logo as colored terminal lines.
    var painted: [String] {
        zip(art, shades).map { "  " + Style.paint($0, "38;5;\($1)") }
    }
}

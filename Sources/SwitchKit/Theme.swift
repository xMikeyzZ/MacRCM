import Foundation

/// The parts of the Switch's home menu that can have their own background.
public enum ThemeMenu: String, CaseIterable {
    case home, lock, apps, set, news, user, psl
    public var title: String {
        switch self {
        case .home: return "Home menu"
        case .lock: return "Lock screen"
        case .apps: return "All software"
        case .set: return "System settings"
        case .news: return "News"
        case .user: return "User page"
        case .psl: return "Player selection"
        }
    }

    /// Reads "home,lock" or "all".
    public static func parse(_ s: String) throws -> [ThemeMenu] {
        if s.lowercased() == "all" { return allCases }
        var out: [ThemeMenu] = []
        for part in s.lowercased().split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            guard let m = ThemeMenu(rawValue: part) else {
                throw AppError.usage("There is no menu '\(part)'. Use all or: " + allCases.map(\.rawValue).joined(separator: ", "))
            }
            if !out.contains(m) { out.append(m) }
        }
        guard !out.isEmpty else { throw AppError.usage("Name at least one menu, for example --menu home,lock") }
        return out
    }
}

public struct Theme {
    public let menu: String, name: String, author: String, version: Int, files: [String: Data]

    /// Version 16 is the last one before ZIP files came in, so older installers accept it too.
    static let version = 16

    public static func make(_ picture: Picture, menu: ThemeMenu, name: String, author: String) throws -> Data {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw AppError.usage("The theme needs a name.") }
        let info: [String: Any] = ["Version": version, "Author": author, "ThemeName": name, "LayoutInfo": "", "Target": menu.rawValue]
        let json = try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])
        let data = Yaz0.compress(SARC.pack(["info.json": json, "image.jpg": try picture.jpeg()]), alignment: 4)
        _ = try Theme(data) // what was written has to be readable
        return data
    }

    public static func isZip(_ d: Data) -> Bool { d.starts(with: [0x50, 0x4B, 3, 4]) }

    public init(_ data: Data) throws {
        guard !Self.isZip(data) else { throw AppError.failed("This theme uses the newer ZIP format. MacRCM can send it, but not look inside.") }
        files = try SARC.unpack(try Yaz0.decompress(data))
        guard let json = files["info.json"], let info = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let v = info["Version"] as? Int, let target = info["Target"] as? String else { throw AppError.failed("The theme has no valid info.json.") }
        version = v; menu = target
        name = info["ThemeName"] as? String ?? ""; author = info["Author"] as? String ?? ""
    }

    /// Reasons why the installer would refuse the theme.
    public var problems: [String] {
        var out: [String] = []
        if ThemeMenu(rawValue: menu) == nil { out.append("unknown menu '\(menu)'") }
        if let j = files["image.jpg"] {
            guard let i = JPEG(j) else { return out + ["image.jpg is not a JPEG"] }
            if (i.width, i.height) != (1280, 720) { out.append("the image is \(i.width) × \(i.height) instead of 1280 × 720") }
            if !i.baseline { out.append("the image is a progressive JPEG") }
        } else if files["image.dds"] == nil, files["layout.json"] == nil { out.append("neither an image nor a layout inside") }
        return out
    }
}

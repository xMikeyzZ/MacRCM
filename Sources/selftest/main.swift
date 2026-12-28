import CoreGraphics
import Foundation
import ImageIO
import MTPKit
import SwitchKit
import TerminalUI

func check(_ ok: Bool, _ what: String, quiet: Bool = false) {
    if !ok || !quiet { print((ok ? "ok    " : "FAIL  ") + what) }
    if !ok { exit(1) }
}
/// Checks that `work` fails with the expected kind of error.
func refuses(_ what: String, _ code: Int32 = 1, _ work: () throws -> Void) {
    do { try work(); check(false, what) } catch let e as AppError { check(e.exitCode == code, what) } catch { check(false, "\(what): \(error)") }
}

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("macrcm-test-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: dir) }
func file(_ name: String, _ d: Data) throws -> URL {
    let u = dir.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    try d.write(to: u)
    return u
}
func noise(_ n: Int) -> Data { var x: UInt32 = 1; return Data((0..<n).map { _ in x = x &* 1_664_525 &+ 1_013_904_223; return UInt8(x >> 24) }) }

// MARK: Archives
for d in [Data(), Data([1]), Data([1, 2, 3]), Data(count: 5000), noise(70_000), Data("abcabcabcabcabcabcabcabcabcabcabcab".utf8), noise(4096) + noise(4096) + noise(5000)] {
    check(try Yaz0.decompress(Yaz0.compress(d)) == d, "Yaz0 round trip, \(d.count) bytes", quiet: true)
}
check(Yaz0.compress(Data(count: 100_000)).count < 2000, "Yaz0 round trips and compresses")
let packed = SARC.pack(["info.json": Data("{}".utf8), "image.jpg": noise(1001), "a": Data()])
check(try SARC.unpack(packed) == ["info.json": Data("{}".utf8), "image.jpg": noise(1001), "a": Data()], "SARC round trip")
for n in stride(from: 0, to: packed.count, by: 97) { _ = try? SARC.unpack(packed.prefix(n)) }
let squeezed = Yaz0.compress(packed)
for n in 0..<min(400, squeezed.count) { var d = squeezed; d[n] ^= 0xFF; _ = (try? Yaz0.decompress(d)).map { try? SARC.unpack($0) } }
check(true, "damaged archives never crash")

// MARK: Pictures
/// 4 × 2 blocks: red top left, green top right, blue bottom left, white bottom right.
func testImage(_ w: Int, _ h: Int, type: String = "public.png", orientation: Int = 1) throws -> URL {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for (x, y, r, g, b) in [(0, 1, 1.0, 0.0, 0.0), (1, 1, 0, 1, 0), (0, 0, 0, 0, 1), (1, 0, 1, 1, 1)] {
        c.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
        c.fill(CGRect(x: x * w / 2, y: y * h / 2, width: w / 2, height: h / 2))
    }
    let u = dir.appendingPathComponent("\(UUID().uuidString).img")
    let d = CGImageDestinationCreateWithURL(u as CFURL, type as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    check(CGImageDestinationFinalize(d), "test image", quiet: true)
    return u
}
func color(_ p: Picture, _ x: Int, _ y: Int) -> [UInt8] { let i = (y * p.width + x) * 4; return Array(p.pixels[i..<(i + 4)]) } // B G R A
func near(_ a: [UInt8], _ b: [UInt8]) -> Bool { zip(a, b).allSatisfy { abs(Int($0) - Int($1)) < 6 } }
let red: [UInt8] = [0, 0, 255, 255], green: [UInt8] = [0, 255, 0, 255], blue: [UInt8] = [255, 0, 0, 255], white: [UInt8] = [255, 255, 255, 255], black: [UInt8] = [0, 0, 0, 255]

let source = try testImage(1280, 720), upright = try Picture(try Picture.open(source), width: 1280, height: 720, fit: .fill)
check(near(color(upright, 5, 5), red) && near(color(upright, 1270, 5), green) && near(color(upright, 5, 710), blue) && near(color(upright, 1270, 710), white), "picture is the right way up, in the right colors")
let square = try Picture.open(try testImage(1000, 1000))
check(near(color(try Picture(square, width: 1280, height: 720, fit: .contain), 5, 300), black), "contain adds black bars")
check(near(color(try Picture(square, width: 1280, height: 720, fit: .fill), 5, 300), red), "fill leaves no bars")
let phone = try Picture(try Picture.open(try testImage(720, 1280, type: "public.jpeg", orientation: 6)), width: 1280, height: 720, fit: .stretch)
check(near(color(phone, 5, 5), blue) && near(color(phone, 1270, 5), red), "camera orientation is respected")

let turned = upright.turnedCounterclockwise()
check((turned.width, turned.height) == (720, 1280) && near(color(turned, 5, 5), green) && near(color(turned, 5, 1270), red) && near(color(turned, 710, 5), white), "boot logo is turned counterclockwise")
for (p, w, h) in [(upright, 1280, 720), (turned, 720, 1280)] {
    let b = p.bmp
    check(b.count == 54 + 1280 * 720 * 4 && b[28] == 32 && bmpSize(b)! == (w, h), "BMP \(w) × \(h), 32 bit")
    check(Array(b[54..<58]) == color(p, 0, h - 1), "BMP starts with the last line")
    check(stride(from: 57, to: b.count, by: 4).allSatisfy { b[$0] == 255 }, "BMP is opaque")
}

// MARK: Themes
let themeData = try Theme.make(upright, menu: .lock, name: "Grün \"1\"", author: "Me"), theme = try Theme(themeData)
check(theme.menu == "lock" && theme.name == "Grün \"1\"" && theme.author == "Me" && theme.version == 16 && theme.problems.isEmpty, "theme is complete")
let jpeg = JPEG(theme.files["image.jpg"]!)!
check((jpeg.width, jpeg.height, jpeg.baseline) == (1280, 720, true), "theme image is a baseline JPEG of 1280 × 720")
check(try ThemeMenu.parse("home, LOCK,home") == [.home, .lock] && ThemeMenu.parse("all").count == 7, "list of menus")
refuses("unknown menu", 2) { _ = try ThemeMenu.parse("home,foo") }

// MARK: Payloads
var hekate = Data([0x08, 0x00, 0x4F, 0xE2, 0x70]) + Data(count: 0x113) + Data("ICTC653\0".utf8) + noise(1000)
let hekateFile = try file("in/hekate ctcaer.bin", hekate)
check(try Payload(hekateFile).kind == "hekate 6.5.3" && Payload(hekateFile).warnings.isEmpty, "hekate and its version are recognized")
check(try Payload(try file("in/f.bin", Data([0xDF, 0xF0, 0x2F, 0xE3, 0x90]))).kind == "Atmosphère fusee", "fusee is recognized")
check(try Payload(try file("in/big.bin", hekate + Data(count: Payload.limit))).warnings.count == 1, "oversized payload is noticed")
refuses("empty payload") { _ = try Payload(try file("in/empty.bin", Data())) }
refuses("wrong file type") { _ = try Payload(try file("in/a.txt", Data([1]))) }

let home = Home(dir.appendingPathComponent("home")), library = Library(home)
try library.add([hekateFile], replace: false)
check(try library.all().map(\.name) == ["hekate-ctcaer.bin"], "payload is added under a safe name")
try library.select(try library.find("HEKATE-ctcaer"))
let other = try file("in2/hekate ctcaer.bin", hekate + Data([1]))
refuses("different payload with the same name", 3) { try library.add([other], replace: false) }
check(try library.find("hekate-ctcaer").size == hekate.count, "the old payload is still there")
var results: [Placed] = []
try library.add([hekateFile], replace: false) { results.append($1) }
check(results == [.identical], "adding the same payload again is fine")
try library.add([other], replace: true) { results.append($1) }
if case .replaced(let b) = results[1] { check(try Data(contentsOf: b) == hekate, "replaced payload is in the backup folder") } else { check(false, "replacing") }
check(try library.all().count == 1, "backups are not listed as payloads")
_ = try library.rename(try library.find("hekate-ctcaer"), to: "../Main")
check(library.selected()?.name == "Main.bin", "renaming keeps the selection and stays in the folder")

// MARK: Placing files
let card = dir.appendingPathComponent("card")
_ = try file("card/bootloader/bootlogo.bmp", Data("mine".utf8))
refuses("nothing is written if one file is in the way", 3) {
    try Files.place([Planned(path: "themes/new.nxtheme", data: Data([1])), Planned(path: "bootloader/bootlogo.bmp", data: Data([2]))], under: card, replace: false)
}
check(!FileManager.default.fileExists(atPath: card.appendingPathComponent("themes").path), "not even the first file")
check(try Data(contentsOf: card.appendingPathComponent("bootloader/bootlogo.bmp")) == Data("mine".utf8), "the file in the way is unchanged")
try FileManager.default.createSymbolicLink(at: card.appendingPathComponent("link.bin"), withDestinationURL: dir.appendingPathComponent("nowhere"))
refuses("broken link counts as existing", 3) { try Files.place([Planned(path: "link.bin", data: Data([1]))], under: card, replace: false) }
refuses("two files for one place") { try Files.place([Planned(path: "a", data: Data()), Planned(path: "A", data: Data())], under: card, replace: true) }
_ = try file("card/folder.bin/x", Data([1]))
refuses("a folder is never replaced") { try Files.place([Planned(path: "folder.bin", data: Data([1]))], under: card, replace: true) }
check(Files.safeName("Größe: Äpfel/日本 .bin") == "Groesse-Aepfel-ri-ben-.bin" && Files.safeName("../..") == "unnamed", "safe names")

// MARK: Sending over MTP
let list = [try file("out/x-home.nxtheme", themeData), try file("out/x-background.bmp", upright.bmp), try file("out/x-bootlogo.bmp", turned.bmp), hekateFile]
let artifacts = try list.map { try Artifact($0) }
let wanted = ["themes/x-home.nxtheme", "bootloader/res/background.bmp", "bootloader/bootlogo.bmp", "bootloader/payloads/hekate-ctcaer.bin"]
check(artifacts.map(\.file.path) == wanted, "every file knows its place")
refuses("24-bit BMP") { var b = upright.bmp; b[28] = 24; _ = try Artifact(try file("out/bad.bmp", b)) }
refuses("damaged theme") { _ = try Artifact(try file("out/bad.nxtheme", themeData.prefix(themeData.count / 2))) }

let console = FakeConsole(), session = try MTPSession(console)
let boot = console.add("Bootloader") // FAT ignores upper and lower case
console.add("hekate_ipl.ini", in: boot, Data("[config]".utf8))
results = []
try MTP.send(artifacts, over: session) { results.append($1) }
check(results == [.written, .written, .written, .written], "everything is sent")
let expected = Dictionary(uniqueKeysWithValues: zip(wanted.map { $0.replacingOccurrences(of: "bootloader", with: "Bootloader") }, artifacts.map(\.file.data)))
check(console.files == expected.merging(["Bootloader/hekate_ipl.ini": Data("[config]".utf8)]) { a, _ in a }, "files arrive unchanged, missing folders are created")
results = []
let count = console.nodes.count
try MTP.send(artifacts, over: session) { results.append($1) }
check(results == [.identical, .identical, .identical, .identical] && console.nodes.count == count, "sending again changes nothing")
hekate.append(7)
let changed = try Artifact(try file("in3/hekate ctcaer.bin", hekate)), fresh = try Artifact(try file("out/new.nxtheme", themeData))
refuses("MTP never overwrites", 3) { try MTP.send([fresh, changed], over: session) { _, _ in } }
check(console.nodes.count == count, "and sends nothing at all then")
console.free = 10
refuses("not enough space") { try MTP.send([fresh], over: session) { _, _ in } }
console.free = 1 << 30
let hidden = console.add("?", in: console.nodes.first { $0.value.name == "themes" }!.key, Data())
console.unreadable = [hidden]
refuses("an unreadable entry could be the same file") { try MTP.send([fresh], over: session) { _, _ in } }
console.unreadable = []
console.damage = true
refuses("damage on the way is noticed") { try MTP.send([fresh], over: session) { _, _ in } }

// Sizes around packet (512) and block (1 MiB) borders, including the 12-byte header.
for n in [1, 499, 500, 501, 512, (1 << 19) - 12, 1 << 19, (1 << 20) - 12, 1 << 20, 3_333_333] {
    let c = FakeConsole(), s = try MTPSession(c), a = try Artifact(try file("sizes/p\(n).bin", noise(n)))
    try MTP.send([a], over: s) { _, _ in }
    check(c.files["bootloader/payloads/p\(n).bin"] == noise(n), "\(n) bytes arrive unchanged", quiet: true)
}
check(true, "sizes around USB packet borders")

// MARK: Rest
check(Console.state([(0x05AC, 1), (0x0955, 0x7321)]) == .rcm && Console.state([(0x057E, 0x201D)]) == .running && Console.state([(0x0955, 1)]) == .none, "console states")
check(splitPaths(#"/a/My\ File.png '/b/it is.bin'"#) == ["/a/My File.png", "/b/it is.bin"], "dragged paths are split correctly")
print("All passed.")

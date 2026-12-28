import Foundation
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
_ = try file("card/bootloader/old.bin", Data("mine".utf8))
refuses("nothing is written if one file is in the way", 3) {
    try Files.place([Planned(path: "new/new.bin", data: Data([1])), Planned(path: "bootloader/old.bin", data: Data([2]))], under: card, replace: false)
}
check(!FileManager.default.fileExists(atPath: card.appendingPathComponent("new").path), "not even the first file")
check(try Data(contentsOf: card.appendingPathComponent("bootloader/old.bin")) == Data("mine".utf8), "the file in the way is unchanged")
try FileManager.default.createSymbolicLink(at: card.appendingPathComponent("link.bin"), withDestinationURL: dir.appendingPathComponent("nowhere"))
refuses("broken link counts as existing", 3) { try Files.place([Planned(path: "link.bin", data: Data([1]))], under: card, replace: false) }
refuses("two files for one place") { try Files.place([Planned(path: "a", data: Data()), Planned(path: "A", data: Data())], under: card, replace: true) }
_ = try file("card/folder.bin/x", Data([1]))
refuses("a folder is never replaced") { try Files.place([Planned(path: "folder.bin", data: Data([1]))], under: card, replace: true) }
check(Files.safeName("Größe: Äpfel/日本 .bin") == "Groesse-Aepfel-ri-ben-.bin" && Files.safeName("../..") == "unnamed", "safe names")

// MARK: Sending over MTP
let fuseeFile = try file("out/fusee.bin", noise(70_000))
let artifacts = [try Artifact(hekateFile), try Artifact(fuseeFile)]
let wanted = ["bootloader/payloads/hekate-ctcaer.bin", "bootloader/payloads/fusee.bin"]
check(artifacts.map(\.file.path) == wanted, "payloads go to hekate's folder")
refuses("only payloads can be sent") { _ = try Artifact(try file("out/x.nxtheme", Data([1]))) }

let console = FakeConsole(), session = try MTPSession(console)
let boot = console.add("Bootloader") // FAT ignores upper and lower case
console.add("hekate_ipl.ini", in: boot, Data("[config]".utf8))
results = []
try MTP.send(artifacts, over: session) { results.append($1) }
check(results == [.written, .written], "everything is sent")
let expected = Dictionary(uniqueKeysWithValues: zip(wanted.map { $0.replacingOccurrences(of: "bootloader", with: "Bootloader") }, artifacts.map(\.file.data)))
check(console.files == expected.merging(["Bootloader/hekate_ipl.ini": Data("[config]".utf8)]) { a, _ in a }, "files arrive unchanged, missing folders are created")
results = []
let count = console.nodes.count
try MTP.send(artifacts, over: session) { results.append($1) }
check(results == [.identical, .identical] && console.nodes.count == count, "sending again changes nothing")
hekate.append(7)
let changed = try Artifact(try file("in3/hekate ctcaer.bin", hekate)), fresh = try Artifact(try file("out/new.bin", noise(3000)))
refuses("MTP never overwrites", 3) { try MTP.send([fresh, changed], over: session) { _, _ in } }
check(console.nodes.count == count, "and sends nothing at all then")
console.free = 10
refuses("not enough space") { try MTP.send([fresh], over: session) { _, _ in } }
console.free = 1 << 30
let hidden = console.add("?", in: console.nodes.first { $0.value.name == "payloads" }!.key, Data())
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

import Foundation
import MTPKit

/// A pretend console: reassembles USB transfers by the short-packet rule and answers like DBI's MTP responder.
/// The real DBI may behave differently; see "Not tested yet" in the README.
final class FakeConsole: Transport {
    struct Node { var name: String, parent: UInt32, storage: UInt32, data: Data? } // no data: a folder
    let maxPacketSize = 512
    let quirks: Quirks
    var nodes: [UInt32: Node] = [:], next: UInt32 = 10
    var unreadable: Set<UInt32> = [], damage = false, free: UInt64 = 1 << 30
    private var replies: [Data] = [], inbox = Data(), current: (op: UInt16, tx: UInt32, p: [UInt32]) = (0, 0, []), pending: UInt32?

    init(_ quirks: Quirks = .dbi) { self.quirks = quirks }

    @discardableResult func add(_ name: String, in parent: UInt32 = .max, _ data: Data? = nil) -> UInt32 {
        nodes[next] = Node(name: name, parent: parent, storage: 1, data: data)
        next += 1
        return next - 1
    }
    /// All files as "folder/name", to compare with what was expected.
    var files: [String: Data] {
        func path(_ n: Node) -> String { (nodes[n.parent].map { path($0) + "/" } ?? "") + n.name }
        return Dictionary(uniqueKeysWithValues: nodes.values.compactMap { n in n.data.map { (path(n), $0) } })
    }

    func close() {}
    func read(max: Int, timeout: TimeInterval) throws -> Data {
        guard !replies.isEmpty else { throw MTPError.usb("test: nothing to read") }
        return replies.removeFirst()
    }
    func write(_ d: Data, timeout: TimeInterval) throws {
        inbox.append(d)
        if d.isEmpty || d.count % maxPacketSize != 0 { let m = inbox; inbox = Data(); try handle(m) }
    }
    private func reply(_ type: UInt16, _ code: UInt16, _ body: Data = Data()) {
        var w = Writer(); w.u32(UInt32(12 + body.count)); w.u16(type); w.u16(code); w.u32(current.tx)
        // Header and body as separate transfers, then a zero-length packet: both are legal.
        if type == 2 { replies += [w.data, body, Data()] } else { replies.append(w.data + body) }
    }
    private func handle(_ m: Data) throws {
        var r = Reader(m)
        let length = try r.u32(), type = try r.u16(), op = try r.u16(), tx = try r.u32()
        if Int(length) != m.count { check(false, "packet length of operation \(op)") }
        if type == 1 {
            current = (op, tx, try (0..<(m.count - 12) / 4).map { _ in try r.u32() })
            if op == 0x100C || op == 0x100D { return } // data follows
        }
        let p = current.p
        var w = Writer()
        switch op {
        case 0x1001:
            w.u16(100); w.u32(6); w.u16(100); w.string(""); w.u16(0)
            for _ in 0..<5 { w.u32(0) }
            w.string("Nintendo"); w.string("Switch")
        case 0x1004: w.u32(2); w.u32(3); w.u32(1)
        case 0x1005:
            w.u16(3); w.u16(2); w.u16(0); w.u64(1 << 34); w.u64(free); w.u32(0)
            w.string(p[0] == 1 ? "1: SD Card" : "3: Nand SYSTEM"); w.string("")
        case 0x1007:
            let hits = nodes.filter { $0.value.storage == p[0] && $0.value.parent == p[2] }.keys.sorted()
            w.u32(UInt32(hits.count)); hits.forEach { w.u32($0) }
        case 0x1008:
            guard let n = nodes[p[0]], !unreadable.contains(p[0]) else { return reply(3, 0x2002) }
            w.u32(n.storage); w.u16(n.data == nil ? 0x3001 : 0x3000); w.u16(0); w.u32(UInt32(n.data?.count ?? 0)); w.u16(0)
            for _ in 0..<7 { w.u32(0) }
            w.u16(0); w.u32(0); w.u32(0); w.string(n.name); w.string(""); w.string("")
        case 0x1009:
            guard let d = nodes[p[0]]?.data else { return reply(3, 0x2009) }
            w.data = d
        case 0x100C:
            _ = try r.u32(); let format = try r.u16(); _ = try r.u16(); _ = try r.u32(); _ = try r.u16()
            for _ in 0..<7 { _ = try r.u32() }
            let association = try r.u16(); _ = try r.u32(); _ = try r.u32()
            check(p[0] == 1, "writing only to the SD card", quiet: true)
            if format == 0x3001 { check(association == 1, "folder is announced as a folder", quiet: true) }
            let h = add(try r.string(), in: p[1], format == 0x3001 ? nil : Data())
            pending = format == 0x3001 ? nil : h
            return reply(3, 0x2001)
        case 0x100D:
            nodes[pending!]!.data = Data(m.dropFirst(12))
            if damage { nodes[pending!]!.data![0] ^= 1 }
            return reply(3, 0x2001)
        default: return reply(3, 0x2001)
        }
        reply(2, op, w.data); reply(3, 0x2001)
    }
}

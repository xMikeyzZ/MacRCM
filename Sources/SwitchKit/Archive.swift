import Foundation

private func bad(_ what: String) -> AppError { .failed("The theme file is damaged: \(what).") }

/// Nintendo's simple LZ compression.
public enum Yaz0 {
    public static func compress(_ data: Data, alignment: UInt32 = 0) -> Data {
        let src = [UInt8](data), n = src.count
        var out = [UInt8]("Yaz0".utf8)
        for v in [UInt32(n), alignment, 0] { for s in [24, 16, 8, 0] { out.append(UInt8(truncatingIfNeeded: v >> UInt32(s))) } }
        // The latest position of every three-byte start, and for each position the one before it.
        var head = [Int32](repeating: -1, count: 1 << 15), previous = [Int32](repeating: -1, count: n)
        func hash(_ i: Int) -> Int { (Int(src[i]) << 10 ^ Int(src[i + 1]) << 5 ^ Int(src[i + 2])) & 0x7FFF }
        func remember(_ i: Int) { if i + 2 < n { let h = hash(i); previous[i] = head[h]; head[h] = Int32(i) } }
        var i = 0
        while i < n {
            let flags = out.count
            out.append(0)
            for bit in 0..<8 where i < n {
                var best = 0, distance = 0
                if i + 2 < n {
                    let longest = min(n - i, 0x111)
                    var c = Int(head[hash(i)]), tries = 48
                    while c >= 0, i - c <= 0x1000, tries > 0 {
                        var l = 0
                        while l < longest, src[c + l] == src[i + l] { l += 1 }
                        if l > best { best = l; distance = i - c; if l == longest { break } }
                        c = Int(previous[c]); tries -= 1
                    }
                }
                if best < 3 {
                    out[flags] |= 0x80 >> UInt8(bit)
                    out.append(src[i])
                    remember(i); i += 1
                    continue
                }
                let d = distance - 1
                if best >= 0x12 { out += [UInt8(d >> 8), UInt8(d & 0xFF), UInt8(best - 0x12)] }
                else { out += [UInt8(d >> 8 | (best - 2) << 4), UInt8(d & 0xFF)] }
                for _ in 0..<best { remember(i); i += 1 }
            }
        }
        while out.count % 4 != 0 { out.append(0) }
        return Data(out)
    }

    public static func decompress(_ data: Data) throws -> Data {
        let b = [UInt8](data)
        guard b.count >= 16, Array(b[0..<4]) == Array("Yaz0".utf8) else { throw bad("not compressed as expected") }
        let size = b[4..<8].reduce(0) { $0 << 8 | Int($1) }
        guard size <= 64 << 20 else { throw bad("too large") }
        var out: [UInt8] = [], i = 16
        out.reserveCapacity(size)
        func next() throws -> Int { guard i < b.count else { throw bad("it ends too early") }; i += 1; return Int(b[i - 1]) }
        while out.count < size {
            var flags = try next()
            for _ in 0..<8 where out.count < size {
                if flags & 0x80 != 0 { out.append(UInt8(try next())) } else {
                    let a = try next(), distance = ((a & 0xF) << 8 | (try next())) + 1
                    let length = a >> 4 == 0 ? (try next()) + 0x12 : (a >> 4) + 2
                    guard distance <= out.count, out.count + length <= size else { throw bad("wrong back reference") }
                    for _ in 0..<length { out.append(out[out.count - distance]) }
                }
                flags <<= 1
            }
        }
        return Data(out)
    }
}

/// Nintendo's archive format: files sorted by the hash of their names.
public enum SARC {
    static func hash(_ name: String) -> UInt32 { name.utf8.reduce(0) { $0 &* 0x65 &+ UInt32($1) } }

    public static func pack(_ files: [String: Data]) -> Data {
        let names = files.keys.sorted { hash($0) < hash($1) }
        var d = Data()
        func u16(_ v: Int) { d.append(UInt8(v & 0xFF)); d.append(UInt8(v >> 8 & 0xFF)) }
        func u32(_ v: Int) { u16(v & 0xFFFF); u16(v >> 16 & 0xFFFF) }
        func align(_ d: inout Data, _ n: Int) { while d.count % n != 0 { d.append(0) } }
        var nameTable = Data(), nameOffsets: [Int] = [], content = Data(), ranges: [(Int, Int)] = []
        for n in names {
            nameOffsets.append(nameTable.count / 4)
            nameTable.append(contentsOf: n.utf8); nameTable.append(0); align(&nameTable, 4)
            align(&content, 4)
            ranges.append((content.count, content.count + files[n]!.count))
            content.append(files[n]!)
        }
        let start = (0x14 + 0xC + names.count * 16 + 8 + nameTable.count + 0xFFF) & ~0xFFF
        d.append(contentsOf: "SARC".utf8); u16(0x14); u16(0xFEFF); u32(start + content.count); u32(start); u16(0x100); u16(0)
        d.append(contentsOf: "SFAT".utf8); u16(0xC); u16(names.count); u32(0x65)
        for (i, n) in names.enumerated() { u32(Int(hash(n))); u32(0x0100_0000 | nameOffsets[i]); u32(ranges[i].0); u32(ranges[i].1) }
        d.append(contentsOf: "SFNT".utf8); u16(8); u16(0)
        d.append(nameTable); align(&d, 0x1000)
        return d + content
    }

    public static func unpack(_ data: Data) throws -> [String: Data] {
        let b = [UInt8](data)
        func u16(_ i: Int) throws -> Int { guard i >= 0, i + 2 <= b.count else { throw bad("it ends too early") }; return Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) throws -> Int { try u16(i) | u16(i + 2) << 16 }
        guard b.count >= 0x20, Array(b[0..<4]) == Array("SARC".utf8), try u16(6) == 0xFEFF, Array(b[0x14..<0x18]) == Array("SFAT".utf8) else { throw bad("not a SARC archive") }
        let start = try u32(0xC), count = try u16(0x1A), names = 0x20 + count * 16 + 8
        var out: [String: Data] = [:]
        for i in 0..<count {
            let n = 0x20 + i * 16
            var p = names + (try u32(n + 4) & 0xFFFF) * 4
            let from = start + (try u32(n + 8)), to = start + (try u32(n + 12))
            guard from <= to, to <= b.count, p < b.count else { throw bad("wrong file position") }
            var name: [UInt8] = []
            while p < b.count, b[p] != 0 { name.append(b[p]); p += 1 }
            out[String(decoding: name, as: UTF8.self)] = Data(b[from..<to])
        }
        return out
    }
}

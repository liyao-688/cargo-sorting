import Foundation
#if canImport(CoreFoundation)
import CoreFoundation
#endif

/// 纯 Swift 的老版 .xls（Excel 97-2003，BIFF8；兼容 BIFF5）离线解析器。
/// 只依赖 Foundation，不联网、无第三方库。输出二维字符串矩阵，交给 TableParser 对齐。
enum XlsReader {

    enum XlsError: LocalizedError {
        case notOle, noWorkbook, corrupt, encrypted
        var errorDescription: String? {
            switch self {
            case .notOle:     return "不是有效的 .xls 文件"
            case .noWorkbook: return "文件中找不到工作簿数据"
            case .corrupt:    return "文件数据损坏或格式不完整"
            case .encrypted:  return "文件已加密，无法直接读取"
            }
        }
    }

    /// OLE2 复合文档魔数（老 .xls 的外壳）
    static func isOleFile(_ data: Data) -> Bool {
        data.count >= 512 && data.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
    }

    /// 读取第一个工作表 → 二维字符串矩阵（行 × 列，空格为 ""）
    static func matrix(from data: Data) throws -> [[String]] {
        let file = try CompoundFile(data: data)
        let stream = try file.workbookStream()
        let book = try BiffBook(stream: stream)
        return try book.firstSheetMatrix()
    }
}

extension String.Encoding {
    /// GB18030（兼容 GBK/GB2312），用于中文 CSV 与 BIFF5 字节串解码
    static let gb18030 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
}

// MARK: - OLE2 复合文档

private struct CompoundFile {
    struct DirEntry {
        var name: String
        var type: UInt8      // 1=目录 2=流 5=根
        var start: UInt32
        var size: Int
    }

    let b: [UInt8]
    let sectorSize: Int
    let miniSectorSize: Int
    let miniCutoff: Int
    var fat: [UInt32] = []
    var miniFat: [UInt32] = []
    var miniStream: [UInt8] = []
    var dirs: [DirEntry] = []

    private func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
    private func u32(_ i: Int) -> UInt32 {
        UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }
    private func need(_ n: Int, at i: Int) throws {
        guard i >= 0 && n >= 0 && i + n <= b.count else { throw XlsReader.XlsError.corrupt }
    }

    init(data: Data) throws {
        guard XlsReader.isOleFile(data) else { throw XlsReader.XlsError.notOle }
        let bytes = [UInt8](data)
        func lu16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func lu32(_ i: Int) -> UInt32 {
            UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
        }
        let ss = lu16(30), mss = lu16(32)
        guard ss >= 7 && ss <= 16 && mss >= 2 && mss < ss else { throw XlsReader.XlsError.corrupt }
        b = bytes
        sectorSize = 1 << ss
        miniSectorSize = 1 << mss
        let cutoff = Int(lu32(56))
        miniCutoff = cutoff > 0 ? cutoff : 4096

        // DIFAT：头部前 109 个 FAT 扇区号 + 后续 DIFAT 链
        var fatSectors: [UInt32] = []
        for k in 0..<109 {
            let v = u32(76 + 4 * k)
            if v < 0xFFFFFFF8 { fatSectors.append(v) }
        }
        var dif = u32(68)
        let difCount = Int(u32(72))
        var hops = 0
        while dif < 0xFFFFFFF8 {
            guard hops <= difCount else { throw XlsReader.XlsError.corrupt }
            let base = (Int(dif) + 1) * sectorSize
            try need(sectorSize, at: base)
            let per = sectorSize / 4 - 1
            for k in 0..<per {
                let v = u32(base + 4 * k)
                if v < 0xFFFFFFF8 { fatSectors.append(v) }
            }
            dif = u32(base + 4 * per)
            hops += 1
        }

        // FAT 表
        for s in fatSectors {
            let base = (Int(s) + 1) * sectorSize
            try need(sectorSize, at: base)
            for k in 0..<(sectorSize / 4) { fat.append(u32(base + 4 * k)) }
        }
        guard !fat.isEmpty else { throw XlsReader.XlsError.corrupt }

        // 目录流
        let dirBytes = try chain(from: u32(48))
        var i = 0
        while i + 128 <= dirBytes.count {
            let nameLen = Int(dirBytes[i + 64]) | Int(dirBytes[i + 65]) << 8
            var name = ""
            if nameLen >= 2 && nameLen <= 64 && i + nameLen <= dirBytes.count {
                var units: [UInt16] = []
                var k = 0
                while k + 1 < nameLen - 1 {
                    units.append(UInt16(dirBytes[i + k]) | UInt16(dirBytes[i + k + 1]) << 8)
                    k += 2
                }
                name = String(decoding: units, as: UTF16.self)
            }
            let type = dirBytes[i + 66]
            let start = UInt32(dirBytes[i + 116]) | UInt32(dirBytes[i + 117]) << 8
                | UInt32(dirBytes[i + 118]) << 16 | UInt32(dirBytes[i + 119]) << 24
            let size = Int(UInt32(dirBytes[i + 120]) | UInt32(dirBytes[i + 121]) << 8
                | UInt32(dirBytes[i + 122]) << 16 | UInt32(dirBytes[i + 123]) << 24)
            if type == 1 || type == 2 || type == 5 {
                dirs.append(DirEntry(name: name, type: type, start: start, size: size))
            }
            i += 128
        }

        // 根目录的流即 MiniStream
        if let root = dirs.first(where: { $0.type == 5 }), root.start < 0xFFFFFFF8 {
            miniStream = try chain(from: root.start)
        }
        // MiniFAT
        let mfStart = u32(60)
        if mfStart < 0xFFFFFFF8 {
            let mfBytes = try chain(from: mfStart)
            var k = 0
            while k + 4 <= mfBytes.count {
                miniFat.append(UInt32(mfBytes[k]) | UInt32(mfBytes[k + 1]) << 8
                    | UInt32(mfBytes[k + 2]) << 16 | UInt32(mfBytes[k + 3]) << 24)
                k += 4
            }
        }
    }

    /// 沿 FAT 链读普通扇区
    private func chain(from start: UInt32) throws -> [UInt8] {
        var out: [UInt8] = []
        var s = start
        var steps = 0
        while s < 0xFFFFFFF8 {
            guard steps <= fat.count, Int(s) < fat.count else { throw XlsReader.XlsError.corrupt }
            let base = (Int(s) + 1) * sectorSize
            try need(sectorSize, at: base)
            out.append(contentsOf: b[base..<base + sectorSize])
            s = fat[Int(s)]
            steps += 1
        }
        return out
    }

    /// 沿 MiniFAT 链读小流
    private func miniChain(from start: UInt32, size: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        var s = start
        var steps = 0
        while s < 0xFFFFFFF8 && out.count < size {
            guard steps <= miniFat.count, Int(s) < miniFat.count else { throw XlsReader.XlsError.corrupt }
            let base = Int(s) * miniSectorSize
            guard base >= 0 && base + miniSectorSize <= miniStream.count else {
                throw XlsReader.XlsError.corrupt
            }
            out.append(contentsOf: miniStream[base..<base + miniSectorSize])
            s = miniFat[Int(s)]
            steps += 1
        }
        guard out.count >= size else { throw XlsReader.XlsError.corrupt }
        return Array(out.prefix(size))
    }

    func workbookStream() throws -> [UInt8] {
        guard let e = dirs.first(where: { $0.type == 2 && ($0.name == "Workbook" || $0.name == "Book") }) else {
            throw XlsReader.XlsError.noWorkbook
        }
        guard e.size > 0 else { throw XlsReader.XlsError.corrupt }
        if e.size < miniCutoff {
            return try miniChain(from: e.start, size: e.size)
        }
        let full = try chain(from: e.start)
        guard full.count >= e.size else { throw XlsReader.XlsError.corrupt }
        return Array(full.prefix(e.size))
    }
}

// MARK: - BIFF 记录流

private struct BiffBook {
    struct Rec {
        var id: Int
        var header: Int   // 记录头在流中的偏移
        var off: Int      // 数据区偏移
        var len: Int
    }

    let b: [UInt8]
    var recs: [Rec] = []

    init(stream: [UInt8]) throws {
        b = stream
        var p = 0
        while p + 4 <= b.count {
            let id = Int(b[p]) | Int(b[p + 1]) << 8
            let len = Int(b[p + 2]) | Int(b[p + 3]) << 8
            guard p + 4 + len <= b.count else { break }  // 尾部截断容错
            recs.append(Rec(id: id, header: p, off: p + 4, len: len))
            p += 4 + len
        }
        guard !recs.isEmpty else { throw XlsReader.XlsError.corrupt }
    }

    private func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
    private func u32(_ i: Int) -> UInt32 {
        UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }
    private func f64(_ i: Int) -> Double {
        var v: UInt64 = 0
        for k in 0..<8 { v |= UInt64(b[i + k]) << (8 * k) }
        return Double(bitPattern: v)
    }

    /// 记录数据 + 紧随其后的 CONTINUE 数据，作为分段列表
    private func segments(of index: Int) -> [[UInt8]] {
        var segs: [[UInt8]] = [Array(b[recs[index].off..<recs[index].off + recs[index].len])]
        var k = index + 1
        while k < recs.count && recs[k].id == 0x003C {
            segs.append(Array(b[recs[k].off..<recs[k].off + recs[k].len]))
            k += 1
        }
        return segs
    }

    /// RK 压缩数字解码
    static func rkValue(_ rk: UInt32) -> Double {
        var v: Double
        if rk & 2 != 0 {
            v = Double(Int32(bitPattern: rk & 0xFFFFFFFC) >> 2)
        } else {
            v = Double(bitPattern: UInt64(rk & 0xFFFFFFFC) << 32)
        }
        if rk & 1 != 0 { v /= 100 }
        return v
    }

    /// 数字 → 干净字符串：65.0 → "65"，18.5 → "18.5"
    static func numText(_ v: Double) -> String {
        guard v.isFinite else { return "" }
        if v == v.rounded() && abs(v) < 1e15 { return String(Int64(v)) }
        return String(v)
    }

    static func encoding(forCodepage cp: Int) -> String.Encoding {
        let cf = CFStringConvertWindowsCodepageToEncoding(UInt32(cp))
        if cf != kCFStringEncodingInvalidId {
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        }
        return .windowsCP1252
    }

    func firstSheetMatrix() throws -> [[String]] {
        // ---- 第一遍：工作簿全局区，取 SST、代码页、工作表目录 ----
        var biff8 = true
        var byteEncoding = String.Encoding.gb18030
        var sst: [String] = []
        struct SheetRef { var header: Int; var visible: Bool; var kind: Int }
        var sheets: [SheetRef] = []

        guard recs[0].id == 0x0809, recs[0].len >= 4 else { throw XlsReader.XlsError.corrupt }
        let ver = u16(recs[0].off)
        biff8 = ver >= 0x0600

        var k = 0
        while k < recs.count {
            let r = recs[k]
            switch r.id {
            case 0x000A: // EOF：全局区结束
                k = recs.count
                continue
            case 0x002F: // FilePass
                throw XlsReader.XlsError.encrypted
            case 0x0042: // CodePage
                if r.len >= 2 { byteEncoding = Self.encoding(forCodepage: u16(r.off)) }
            case 0x00FC: // SST
                sst = try Self.parseSST(segments: segments(of: k), biff8: biff8, encoding: byteEncoding)
            case 0x0085: // BoundSheet8
                if r.len >= 8 {
                    let pos = Int(u32(r.off))
                    let visible = b[r.off + 4] == 0
                    let kind = Int(b[r.off + 5])
                    sheets.append(SheetRef(header: pos, visible: visible, kind: kind))
                }
            default:
                break
            }
            k += 1
        }

        // ---- 收集全部工作表的起始记录（按工作簿目录顺序）----
        var sheetStarts: [(idx: Int, visible: Bool)] = []
        for s in sheets where s.kind == 0 {
            if let idx = recs.firstIndex(where: { $0.header == s.header && $0.id == 0x0809 }) {
                sheetStarts.append((idx, s.visible))
            }
        }
        if sheetStarts.isEmpty {
            // 兜底：扫描所有工作表 BOF（dt = 0x0010）
            for (idx, r) in recs.enumerated() where r.id == 0x0809 && r.len >= 4 {
                if u16(r.off + 2) == 0x0010 { sheetStarts.append((idx, true)) }
            }
        }
        guard !sheetStarts.isEmpty else { throw XlsReader.XlsError.noWorkbook }

        // ---- 第二遍：逐表收集单元格；自动跳过空表，选第一个有数据的可见表 ----
        func collectSheet(from startIndex: Int) throws -> [[String]] {
            var cells: [Int: [Int: String]] = [:]
            var maxRow = -1, maxCol = -1
            var pendingFormula: (row: Int, col: Int)? = nil

            func put(_ row: Int, _ col: Int, _ text: String) {
                guard row >= 0 && row < 65536 && col >= 0 && col < 256, !text.isEmpty else { return }
                cells[row, default: [:]][col] = text
                if row > maxRow { maxRow = row }
                if col > maxCol { maxCol = col }
            }

            var k = startIndex
            while k < recs.count {
                let r = recs[k]
                if r.id == 0x000A { break } // EOF：本工作表结束
                switch r.id {
            case 0x00FD: // LabelSST
                if r.len >= 10 {
                    let idx = Int(u32(r.off + 6))
                    if idx >= 0 && idx < sst.count {
                        put(u16(r.off), u16(r.off + 2), sst[idx])
                    }
                }
            case 0x0203: // Number
                if r.len >= 14 { put(u16(r.off), u16(r.off + 2), Self.numText(f64(r.off + 6))) }
            case 0x027E: // RK
                if r.len >= 10 { put(u16(r.off), u16(r.off + 2), Self.numText(Self.rkValue(u32(r.off + 6)))) }
            case 0x00BD: // MulRk
                if r.len >= 6 {
                    let row = u16(r.off)
                    let colFirst = u16(r.off + 2)
                    let count = (r.len - 6) / 6
                    for j in 0..<count {
                        let rk = u32(r.off + 6 + 6 * j)
                        put(row, colFirst + j, Self.numText(Self.rkValue(rk)))
                    }
                }
            case 0x0204, 0x00D6: // Label / RString
                if r.len >= 8 {
                    let row = u16(r.off), col = u16(r.off + 2)
                    let segs = segments(of: k)
                    let sr = SegReader(segs)
                    try sr.skip(6)
                    if let s = try Self.readString(sr, biff8: biff8, encoding: byteEncoding) {
                        put(row, col, s)
                    }
                }
            case 0x0006: // Formula：取缓存计算结果
                if r.len >= 20 {
                    let row = u16(r.off), col = u16(r.off + 2)
                    let t = r.off + 6
                    if b[t + 6] == 0xFF && b[t + 7] == 0xFF {
                        switch b[t] {
                        case 0: pendingFormula = (row, col)   // 字符串结果在下一条 String 记录
                        case 1: put(row, col, b[t + 2] != 0 ? "TRUE" : "FALSE")
                        default: break                        // 错误 / 空
                        }
                    } else {
                        put(row, col, Self.numText(f64(t)))
                    }
                }
            case 0x0207: // String：上一条 Formula 的字符串结果
                if let pf = pendingFormula {
                    let segs = segments(of: k)
                    let sr = SegReader(segs)
                    if let s = try Self.readString(sr, biff8: biff8, encoding: byteEncoding) {
                        put(pf.row, pf.col, s)
                    }
                    pendingFormula = nil
                }
            default:
                break
                }
                k += 1
            }

            guard maxRow >= 0 && maxCol >= 0 else { return [] }
            guard (maxRow + 1) * (maxCol + 1) <= 4_000_000 else { throw XlsReader.XlsError.corrupt }
            var matrix: [[String]] = []
            matrix.reserveCapacity(maxRow + 1)
            for row in 0...maxRow {
                let line = cells[row] ?? [:]
                var arr = [String](repeating: "", count: maxCol + 1)
                for (col, text) in line { arr[col] = text }
                matrix.append(arr)
            }
            return matrix
        }

        var fallback: [[String]] = []
        for s in sheetStarts {
            let m = try collectSheet(from: s.idx)
            let nonEmpty = m.contains { row in row.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
            if nonEmpty {
                if s.visible { return m }
                if fallback.isEmpty { fallback = m }
            }
        }
        return fallback
    }

    /// 读一个 XLUnicodeString（cch + flags + 字符），BIFF5 为纯字节串
    private static func readString(_ sr: SegReader, biff8: Bool, encoding: String.Encoding) throws -> String? {
        let cch = try sr.u16()
        if biff8 {
            let flags = try sr.u8()
            return try sr.readChars(cch, highByte: flags & 1 == 1)
        }
        let bytes = try sr.take(cch)
        return String(data: Data(bytes), encoding: encoding) ?? String(decoding: bytes, as: UTF8.self)
    }

    /// SST：全部字符串共享表，字符数据可跨 CONTINUE，跨界处重发 flags 字节
    private static func parseSST(segments: [[UInt8]], biff8: Bool, encoding: String.Encoding) throws -> [String] {
        let sr = SegReader(segments)
        _ = try sr.u32()                     // total 引用次数
        let unique = Int(try sr.u32())
        guard unique >= 0 && unique <= 1_000_000 else { throw XlsReader.XlsError.corrupt }
        var out: [String] = []
        out.reserveCapacity(unique)
        for _ in 0..<unique {
            let cch = try sr.u16()
            if biff8 {
                let flags = try sr.u8()
                let rich = flags & 8 == 8
                let ext = flags & 4 == 4
                var runs = 0, extLen = 0
                if rich { runs = Int(try sr.u16()) }
                if ext { extLen = Int(try sr.u32()) }
                out.append(try sr.readChars(cch, highByte: flags & 1 == 1))
                if runs > 0 { try sr.skip(runs * 4) }
                if extLen > 0 { try sr.skip(extLen) }
            } else {
                let bytes = try sr.take(cch)
                out.append(String(data: Data(bytes), encoding: encoding) ?? String(decoding: bytes, as: UTF8.self))
            }
        }
        return out
    }
}

// MARK: - 分段读取器（SST / 长字符串跨 CONTINUE）

private final class SegReader {
    let segs: [[UInt8]]
    var si = 0
    var off = 0

    init(_ segs: [[UInt8]]) { self.segs = segs }

    private func advance() throws {
        off = 0
        si += 1
        guard si < segs.count else { throw XlsReader.XlsError.corrupt }
    }

    /// 头部字段读取：自动跨段（不带 flags）
    func u8() throws -> UInt8 {
        while si < segs.count && off >= segs[si].count { try advance() }
        guard si < segs.count else { throw XlsReader.XlsError.corrupt }
        let v = segs[si][off]
        off += 1
        return v
    }

    func u16() throws -> Int {
        let lo = Int(try u8())
        return lo | Int(try u8()) << 8
    }

    func u32() throws -> UInt32 {
        let lo = UInt32(try u16())
        return lo | UInt32(try u16()) << 16
    }

    func take(_ n: Int) throws -> [UInt8] {
        guard n >= 0 else { throw XlsReader.XlsError.corrupt }
        var out: [UInt8] = []
        out.reserveCapacity(n)
        for _ in 0..<n { out.append(try u8()) }
        return out
    }

    func skip(_ n: Int) throws {
        var left = n
        while left > 0 {
            while si < segs.count && off >= segs[si].count { try advance() }
            guard si < segs.count else { throw XlsReader.XlsError.corrupt }
            let can = min(left, segs[si].count - off)
            off += can
            left -= can
        }
    }

    /// 读 cch 个 UTF-16 码元；跨 CONTINUE 时新段首字节是新的 flags
    func readChars(_ count: Int, highByte: Bool) throws -> String {
        guard count >= 0 else { throw XlsReader.XlsError.corrupt }
        var units: [UInt16] = []
        units.reserveCapacity(count)
        var high = highByte
        var left = count
        while left > 0 {
            if off >= segs[si].count {
                try advance()
                high = (try u8()) & 1 == 1
            }
            let avail = segs[si].count - off
            let can = min(left, high ? avail / 2 : avail)
            if can == 0 {
                // 段内不足一个完整码元：按规范应在码元边界分段，此处容错跳段
                try advance()
                high = (try u8()) & 1 == 1
                continue
            }
            if high {
                for _ in 0..<can {
                    units.append(UInt16(segs[si][off]) | UInt16(segs[si][off + 1]) << 8)
                    off += 2
                }
            } else {
                for _ in 0..<can {
                    units.append(UInt16(segs[si][off]))
                    off += 1
                }
            }
            left -= can
            if left > 0 {
                try advance()
                high = (try u8()) & 1 == 1
            }
        }
        return String(decoding: units, as: UTF16.self)
    }
}
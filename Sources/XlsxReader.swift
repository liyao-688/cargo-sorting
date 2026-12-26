import Foundation

/// 纯 Swift 的 .xlsx（Office Open XML）离线解析器。
/// 自带 ZIP 容器读取、DEFLATE 解压与轻量 XML 扫描，无第三方库、不联网。
/// 输出二维字符串矩阵，交给 TableParser 对齐，规则与 .xls / CSV 导入一致。
enum XlsxReader {

    enum XlsxError: LocalizedError {
        case notZip, corrupt, missingPart(String), unsupported(String)
        var errorDescription: String? {
            switch self {
            case .notZip:             return "不是有效的 .xlsx 文件"
            case .corrupt:            return "文件数据损坏或格式不完整"
            case .missingPart(let p): return "文件中缺少必要组件（\(p)）"
            case .unsupported(let s): return "暂不支持该文件的存储方式（\(s)）"
            }
        }
    }

    static func isZipFile(_ data: Data) -> Bool {
        data.count >= 4 && data.starts(with: [0x50, 0x4B, 0x03, 0x04])
    }

    /// 读取第一个可见工作表 → 二维字符串矩阵
    static func matrix(from data: Data) throws -> [[String]] {
        let zip = try ZipArchive(data: data)
        let wbData = try zip.file("xl/workbook.xml")
        let sheets = try WorkbookSheetsParser.parse(wbData)
        guard !sheets.isEmpty else { throw XlsxError.missingPart("workbook") }

        var rels: [String: String] = [:]
        if let rd = try? zip.file("xl/_rels/workbook.xml.rels") {
            rels = (try? RelsParser.parse(rd)) ?? [:]
        }
        // 可见表优先、隐藏表兜底；自动跳过空表，选第一个有数据的工作表
        let isVisible: (SheetInfo) -> Bool = { $0.state == nil || $0.state == "visible" }
        let ordered = sheets.filter(isVisible) + sheets.filter { !isVisible($0) }
        var shared: [String]? = nil
        var fallback: [[String]] = []
        for s in ordered {
            var path = "xl/worksheets/sheet1.xml"
            if let rid = s.rid, let t = rels[rid] {
                path = t.hasPrefix("/") ? String(t.dropFirst()) : "xl/" + t
            }
            guard let sheetData = try? zip.file(path) else { continue }
            if shared == nil {
                if let sd = try? zip.file("xl/sharedStrings.xml") {
                    shared = (try? SharedStringsParser.parse(sd)) ?? []
                } else {
                    shared = []
                }
            }
            let m = (try? SheetParser.parse(sheetData, shared: shared ?? [])) ?? []
            let nonEmpty = m.contains { row in row.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
            if nonEmpty {
                if isVisible(s) { return m }
                if fallback.isEmpty { fallback = m }
            }
        }
        return fallback
    }

    /// 数字 → 干净字符串：65.0 → "65"，18.5 → "18.5"
    static func numText(_ v: Double) -> String {
        guard v.isFinite else { return "" }
        if v == v.rounded() && abs(v) < 1e15 { return String(Int64(v)) }
        return String(v)
    }
}

// MARK: - ZIP 容器

private struct ZipArchive {
    struct Entry {
        var method: Int
        var compSize: Int
        var uncompSize: Int
        var localOffset: Int
    }

    let b: [UInt8]
    var entries: [String: Entry] = [:]

    private func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
    private func u32(_ i: Int) -> Int {
        Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24
    }
    private func need(_ n: Int, at i: Int) throws {
        guard i >= 0 && n >= 0 && i + n <= b.count else { throw XlsxReader.XlsxError.corrupt }
    }

    init(data: Data) throws {
        guard XlsxReader.isZipFile(data) else { throw XlsxReader.XlsxError.notZip }
        b = [UInt8](data)

        // 从尾部找 EOCD（0x06054b50），注释最长 65535
        var eocd = -1
        var i = b.count - 22
        let lower = max(0, b.count - 22 - 65535)
        while i >= lower {
            if b[i] == 0x50 && b[i + 1] == 0x4B && b[i + 2] == 0x05 && b[i + 3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        guard eocd >= 0 else { throw XlsxReader.XlsxError.corrupt }
        let count = u16(eocd + 10)
        let cdOffset = u32(eocd + 16)
        guard cdOffset < b.count else { throw XlsxReader.XlsxError.corrupt }

        var p = cdOffset
        for _ in 0..<count {
            try need(46, at: p)
            guard b[p] == 0x50 && b[p + 1] == 0x4B && b[p + 2] == 0x01 && b[p + 3] == 0x02 else {
                throw XlsxReader.XlsxError.corrupt
            }
            let method = u16(p + 10)
            let compSize = u32(p + 20)
            let uncompSize = u32(p + 24)
            let nameLen = u16(p + 28)
            let extraLen = u16(p + 30)
            let commentLen = u16(p + 32)
            let localOffset = u32(p + 42)
            try need(nameLen, at: p + 46)
            let name = String(decoding: b[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            if compSize == 0xFFFFFFFF || uncompSize == 0xFFFFFFFF || localOffset == 0xFFFFFFFF {
                throw XlsxReader.XlsxError.unsupported("Zip64")
            }
            entries[name] = Entry(method: method, compSize: compSize,
                                  uncompSize: uncompSize, localOffset: localOffset)
            p += 46 + nameLen + extraLen + commentLen
        }
    }

    func file(_ name: String) throws -> [UInt8] {
        guard let e = entries[name] else { throw XlsxReader.XlsxError.missingPart(name) }
        let p = e.localOffset
        try need(30, at: p)
        guard b[p] == 0x50 && b[p + 1] == 0x4B && b[p + 2] == 0x03 && b[p + 3] == 0x04 else {
            throw XlsxReader.XlsxError.corrupt
        }
        let nameLen = u16(p + 26)
        let extraLen = u16(p + 28)
        let start = p + 30 + nameLen + extraLen
        try need(e.compSize, at: start)
        let raw = Array(b[start..<(start + e.compSize)])
        switch e.method {
        case 0:
            return raw
        case 8:
            let out = try Inflater.inflate(raw, expectedSize: e.uncompSize)
            guard out.count == e.uncompSize else { throw XlsxReader.XlsxError.corrupt }
            return out
        default:
            throw XlsxReader.XlsxError.unsupported("压缩算法 \(e.method)")
        }
    }
}

// MARK: - DEFLATE 解压（RFC 1951，纯 Swift）

private enum Inflater {

    struct BitReader {
        let b: [UInt8]
        var pos = 0
        var buf: UInt64 = 0
        var cnt = 0

        mutating func fill() {
            while cnt <= 56 && pos < b.count {
                buf |= UInt64(b[pos]) << cnt
                pos += 1
                cnt += 8
            }
        }
        mutating func bits(_ n: Int) throws -> Int {
            if cnt < n { fill() }
            guard cnt >= n else { throw XlsxReader.XlsxError.corrupt }
            let v = Int(buf & ((UInt64(1) << n) - 1))
            buf >>= n
            cnt -= n
            return v
        }
        mutating func alignByte() {
            let drop = cnt & 7
            buf >>= drop
            cnt -= drop
        }
        mutating func takeBytes(_ n: Int) throws -> [UInt8] {
            var out: [UInt8] = []
            out.reserveCapacity(n)
            var left = n
            while left > 0 && cnt >= 8 {
                out.append(UInt8(buf & 0xFF))
                buf >>= 8
                cnt -= 8
                left -= 1
            }
            if left > 0 {
                guard pos + left <= b.count else { throw XlsxReader.XlsxError.corrupt }
                out.append(contentsOf: b[pos..<(pos + left)])
                pos += left
            }
            return out
        }
    }

    /// 规范 Huffman：10 位快速表 + 超长码逐位回退
    struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var offs = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []
        var firstCode = [Int](repeating: 0, count: 16)
        var fastSym = [Int16](repeating: -1, count: 1024)
        var fastLen = [UInt8](repeating: 0, count: 1024)

        init(lengths: [UInt8]) {
            for l in lengths { counts[Int(l)] += 1 }
            counts[0] = 0
            for i in 1..<16 { offs[i] = offs[i - 1] + counts[i - 1] }
            symbols = [Int](repeating: 0, count: offs[15] + counts[15])
            var next = offs
            for (s, l) in lengths.enumerated() where l > 0 {
                symbols[next[Int(l)]] = s
                next[Int(l)] += 1
            }
            var code = 0
            for len in 1...15 {
                code = (code + counts[len - 1]) << 1
                firstCode[len] = code
            }
            for len in 1...10 {
                for k in 0..<counts[len] {
                    let c = firstCode[len] + k
                    // 码字按位反转填入快速表（DEFLATE 位序 LSB-first）
                    var rev = 0
                    for bit in 0..<len { rev |= ((c >> (len - 1 - bit)) & 1) << bit }
                    let sym = Int16(symbols[offs[len] + k])
                    var idx = rev
                    while idx < 1024 {
                        fastSym[idx] = sym
                        fastLen[idx] = UInt8(len)
                        idx += 1 << len
                    }
                }
            }
        }

        func decode(_ r: inout BitReader) throws -> Int {
            if r.cnt < 10 { r.fill() }
            if r.cnt >= 10 {
                let idx = Int(r.buf & 1023)
                let len = Int(fastLen[idx])
                if len > 0 {
                    r.buf >>= len
                    r.cnt -= len
                    return Int(fastSym[idx])
                }
            }
            var code = 0
            for len in 1...15 {
                code = (code << 1) | (try r.bits(1))
                let k = code - firstCode[len]
                if k >= 0 && k < counts[len] {
                    return symbols[offs[len] + k]
                }
            }
            throw XlsxReader.XlsxError.corrupt
        }
    }

    static let lenBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
                          35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    static let lenExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
                           3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    static let distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
                           257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
                           8193, 12289, 16385, 24577]
    static let distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
                            7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    static let clOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    static let fixedLit: Huffman = {
        var l = [UInt8](repeating: 8, count: 288)
        for i in 144..<256 { l[i] = 9 }
        for i in 256..<280 { l[i] = 7 }
        return Huffman(lengths: l)
    }()
    static let fixedDist = Huffman(lengths: [UInt8](repeating: 5, count: 30))

    static func inflate(_ src: [UInt8], expectedSize: Int) throws -> [UInt8] {
        var r = BitReader(b: src)
        var out: [UInt8] = []
        out.reserveCapacity(expectedSize > 0 ? expectedSize : 65536)
        let maxOut = max(expectedSize * 2, 1 << 20) + (1 << 26)   // 防解压炸弹上限

        while true {
            let final = try r.bits(1)
            let type = try r.bits(2)
            switch type {
            case 0:  // 存储块
                r.alignByte()
                let len = try r.bits(16)
                _ = try r.bits(16)  // NLEN
                out.append(contentsOf: try r.takeBytes(len))
            case 1, 2:
                var lit = fixedLit
                var dist = fixedDist
                if type == 2 {
                    let hlit = try r.bits(5) + 257
                    let hdist = try r.bits(5) + 1
                    let hclen = try r.bits(4) + 4
                    guard hlit <= 288 && hdist <= 32 else { throw XlsxReader.XlsxError.corrupt }
                    var clLens = [UInt8](repeating: 0, count: 19)
                    for i in 0..<hclen { clLens[clOrder[i]] = UInt8(try r.bits(3)) }
                    let clTree = Huffman(lengths: clLens)
                    var lens: [UInt8] = []
                    lens.reserveCapacity(hlit + hdist)
                    while lens.count < hlit + hdist {
                        let sym = try clTree.decode(&r)
                        switch sym {
                        case 0...15:
                            lens.append(UInt8(sym))
                        case 16:
                            guard let prev = lens.last else { throw XlsxReader.XlsxError.corrupt }
                            let n = 3 + (try r.bits(2))
                            for _ in 0..<n { lens.append(prev) }
                        case 17:
                            let n = 3 + (try r.bits(3))
                            for _ in 0..<n { lens.append(0) }
                        case 18:
                            let n = 11 + (try r.bits(7))
                            for _ in 0..<n { lens.append(0) }
                        default:
                            throw XlsxReader.XlsxError.corrupt
                        }
                    }
                    guard lens.count <= hlit + hdist + 138 else { throw XlsxReader.XlsxError.corrupt }
                    lit = Huffman(lengths: Array(lens[0..<min(hlit, lens.count)]))
                    let distLens = lens.count > hlit ? Array(lens[hlit..<min(lens.count, hlit + hdist)]) : []
                    dist = Huffman(lengths: distLens.isEmpty ? [0] : distLens)
                }
                while true {
                    let sym = try lit.decode(&r)
                    if sym < 256 {
                        out.append(UInt8(sym))
                    } else if sym == 256 {
                        break
                    } else {
                        let li = sym - 257
                        guard li < lenBase.count else { throw XlsxReader.XlsxError.corrupt }
                        let length = lenBase[li] + (try r.bits(lenExtra[li]))
                        let ds = try dist.decode(&r)
                        guard ds < distBase.count else { throw XlsxReader.XlsxError.corrupt }
                        let distance = distBase[ds] + (try r.bits(distExtra[ds]))
                        guard distance <= out.count else { throw XlsxReader.XlsxError.corrupt }
                        var from = out.count - distance
                        for _ in 0..<length {
                            out.append(out[from])
                            from += 1
                        }
                    }
                    guard out.count <= maxOut else { throw XlsxReader.XlsxError.corrupt }
                }
            default:
                throw XlsxReader.XlsxError.corrupt
            }
            if final == 1 { break }
        }
        return out
    }
}

// MARK: - 轻量 XML 事件扫描（跨平台一致，无系统解析器的大文档限制）

private enum XMLEvent {
    case start(String, [String: String])
    case end(String)
    case text(String)
}

private enum MiniXML {

    private static func isWS(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }

    /// 从 s 起找 ASCII 标记串，返回起始下标；找不到返回 -1
    private static func find(_ b: [UInt8], _ s: Int, _ mark: [UInt8]) -> Int {
        var i = s
        while i + mark.count <= b.count {
            var ok = true
            for k in 0..<mark.count where b[i + k] != mark[k] { ok = false; break }
            if ok { return i }
            i += 1
        }
        return -1
    }

    /// 实体解码：&amp; &lt; &gt; &quot; &apos; &#NNN; &#xHHH;
    private static func decodeEntities(_ b: [UInt8], _ s: Int, _ e: Int) -> String {
        var hasAmp = false
        for k in s..<e where b[k] == 0x26 { hasAmp = true; break }
        if !hasAmp { return String(decoding: b[s..<e], as: UTF8.self) }
        var out = ""
        var chunk = s
        var i = s
        while i < e {
            if b[i] == 0x26 {
                var j = i + 1
                while j < e && j - i <= 12 && b[j] != 0x3B { j += 1 }
                if j < e && b[j] == 0x3B {
                    let ent = String(decoding: b[(i + 1)..<j], as: UTF8.self)
                    var rep: String? = nil
                    switch ent {
                    case "amp": rep = "&"
                    case "lt": rep = "<"
                    case "gt": rep = ">"
                    case "quot": rep = "\""
                    case "apos": rep = "'"
                    default:
                        if ent.hasPrefix("#x") || ent.hasPrefix("#X") {
                            if let v = UInt32(ent.dropFirst(2), radix: 16), let sc = Unicode.Scalar(v) {
                                rep = String(sc)
                            }
                        } else if ent.hasPrefix("#") {
                            if let v = UInt32(ent.dropFirst()), let sc = Unicode.Scalar(v) {
                                rep = String(sc)
                            }
                        }
                    }
                    if let rep = rep {
                        if i > chunk { out += String(decoding: b[chunk..<i], as: UTF8.self) }
                        out += rep
                        i = j + 1
                        chunk = i
                        continue
                    }
                }
            }
            i += 1
        }
        if e > chunk { out += String(decoding: b[chunk..<e], as: UTF8.self) }
        return out
    }

    /// 解析开始标签内部：名称 + 属性（属性值做实体解码）
    private static func parseTag(_ b: [UInt8], _ s: Int, _ e: Int) throws -> (String, [String: String]) {
        var i = s
        while i < e && !isWS(b[i]) { i += 1 }
        let name = String(decoding: b[s..<i], as: UTF8.self)
        var attrs: [String: String] = [:]
        while i < e {
            while i < e && isWS(b[i]) { i += 1 }
            if i >= e { break }
            let ns = i
            while i < e && b[i] != 0x3D && !isWS(b[i]) { i += 1 }
            let key = String(decoding: b[ns..<i], as: UTF8.self)
            while i < e && isWS(b[i]) { i += 1 }
            guard i < e && b[i] == 0x3D else { throw XlsxReader.XlsxError.corrupt }
            i += 1
            while i < e && isWS(b[i]) { i += 1 }
            guard i < e && (b[i] == 0x22 || b[i] == 0x27) else { throw XlsxReader.XlsxError.corrupt }
            let q = b[i]
            i += 1
            let vs = i
            while i < e && b[i] != q { i += 1 }
            guard i < e else { throw XlsxReader.XlsxError.corrupt }
            attrs[key] = decodeEntities(b, vs, i)
            i += 1
        }
        return (name, attrs)
    }

    static func parse(_ b: [UInt8], _ emit: (XMLEvent) throws -> Void) throws {
        let n = b.count
        var i = 0
        let xmlDecl: [UInt8] = [0x3C, 0x3F]                 // <?
        let comment: [UInt8] = [0x3C, 0x21, 0x2D, 0x2D]     // <!--
        let cdata: [UInt8] = [0x3C, 0x21, 0x5B, 0x43, 0x44, 0x41, 0x54, 0x41, 0x5B]  // <![CDATA[
        while i < n {
            if b[i] == 0x3C {
                if i + 1 < n && b[i + 1] == 0x3F {
                    let e = find(b, i + 2, [0x3F, 0x3E])   // ?>
                    guard e >= 0 else { throw XlsxReader.XlsxError.corrupt }
                    i = e + 2
                } else if i + 3 < n && b[i + 1] == 0x21 && b[i + 2] == 0x2D && b[i + 3] == 0x2D {
                    let e = find(b, i + 4, [0x2D, 0x2D, 0x3E])  // -->
                    guard e >= 0 else { throw XlsxReader.XlsxError.corrupt }
                    i = e + 3
                } else if i + 8 < n && b[i + 1] == 0x21 && b[i + 2] == 0x5B {
                    var isCDATA = true
                    for k in 0..<cdata.count where b[i + k] != cdata[k] { isCDATA = false; break }
                    if isCDATA {
                        let e = find(b, i + 9, [0x5D, 0x5D, 0x3E])  // ]]>
                        guard e >= 0 else { throw XlsxReader.XlsxError.corrupt }
                        try emit(.text(String(decoding: b[(i + 9)..<e], as: UTF8.self)))
                        i = e + 3
                    } else {
                        // DOCTYPE 等：跳到 '>'
                        var j = i + 1
                        while j < n && b[j] != 0x3E { j += 1 }
                        guard j < n else { throw XlsxReader.XlsxError.corrupt }
                        i = j + 1
                    }
                } else if i + 1 < n && b[i + 1] == 0x2F {
                    var j = i + 2
                    while j < n && b[j] != 0x3E { j += 1 }
                    guard j < n else { throw XlsxReader.XlsxError.corrupt }
                    var e = j
                    while e > i + 2 && isWS(b[e - 1]) { e -= 1 }
                    try emit(.end(String(decoding: b[(i + 2)..<e], as: UTF8.self)))
                    i = j + 1
                } else {
                    // 开始标签：找 '>'，跳过引号内的 '>'
                    var j = i + 1
                    var quote: UInt8 = 0
                    while j < n {
                        let c = b[j]
                        if quote != 0 {
                            if c == quote { quote = 0 }
                        } else if c == 0x22 || c == 0x27 {
                            quote = c
                        } else if c == 0x3E {
                            break
                        }
                        j += 1
                    }
                    guard j < n else { throw XlsxReader.XlsxError.corrupt }
                    var contentEnd = j
                    var selfClose = false
                    if contentEnd > i + 1 && b[contentEnd - 1] == 0x2F {
                        selfClose = true
                        contentEnd -= 1
                    }
                    let (name, attrs) = try parseTag(b, i + 1, contentEnd)
                    try emit(.start(name, attrs))
                    if selfClose { try emit(.end(name)) }
                    i = j + 1
                }
            } else {
                let s = i
                while i < n && b[i] != 0x3C { i += 1 }
                let text = decodeEntities(b, s, i)
                if !text.isEmpty { try emit(.text(text)) }
            }
        }
        _ = xmlDecl
        _ = comment
        _ = cdata
    }
}

// MARK: - 各部件解析

private struct SheetInfo {
    var name: String
    var rid: String?
    var state: String?
}

private enum WorkbookSheetsParser {
    static func parse(_ data: [UInt8]) throws -> [SheetInfo] {
        var sheets: [SheetInfo] = []
        try MiniXML.parse(data) { ev in
            if case .start(let name, let a) = ev, name == "sheet" {
                sheets.append(SheetInfo(name: a["name"] ?? "", rid: a["r:id"], state: a["state"]))
            }
        }
        return sheets
    }
}

private enum RelsParser {
    static func parse(_ data: [UInt8]) throws -> [String: String] {
        var map: [String: String] = [:]
        try MiniXML.parse(data) { ev in
            if case .start(let name, let a) = ev, name == "Relationship",
               let id = a["Id"], let target = a["Target"] {
                map[id] = target
            }
        }
        return map
    }
}

private enum SharedStringsParser {
    static func parse(_ data: [UInt8]) throws -> [String] {
        var strings: [String] = []
        var buf = ""
        var inT = false
        var ph = 0
        try MiniXML.parse(data) { ev in
            switch ev {
            case .start(let name, _):
                switch name {
                case "si": buf = ""
                case "rPh": ph += 1
                case "t": if ph == 0 { inT = true }
                default: break
                }
            case .end(let name):
                switch name {
                case "si": strings.append(buf)
                case "rPh": ph -= 1
                case "t": inT = false
                default: break
                }
            case .text(let s):
                if inT { buf += s }
            }
        }
        return strings
    }
}

private enum SheetParser {

    /// "AB12" → (row 11, col 27)；返回 nil 表示无引用
    private static func parseRef(_ ref: String) -> (Int, Int)? {
        var col = 0
        var row = 0
        var sawLetter = false
        var sawDigit = false
        for ch in ref {
            if let a = ch.asciiValue, a >= 65 && a <= 90 {
                col = col * 26 + Int(a - 64)
                sawLetter = true
            } else if let a = ch.asciiValue, a >= 97 && a <= 122 {
                col = col * 26 + Int(a - 96)
                sawLetter = true
            } else if let d = ch.wholeNumberValue, d >= 0 && d <= 9 {
                row = row * 10 + d
                sawDigit = true
            } else {
                return nil
            }
        }
        guard sawLetter && sawDigit && row >= 1 else { return nil }
        return (row - 1, col - 1)
    }

    static func parse(_ data: [UInt8], shared: [String]) throws -> [[String]] {
        var cells: [Int: [Int: String]] = [:]
        var maxRow = -1
        var maxCol = -1

        var currentRow = -1
        var colCounter = -1
        var cellRow = 0
        var cellCol = 0
        var cellType = ""
        var vBuf = ""
        var isBuf = ""
        var inV = false
        var inIS = false
        var inT = false

        try MiniXML.parse(data) { ev in
            switch ev {
            case .start(let name, let a):
                switch name {
                case "row":
                    if let r = a["r"], let n = Int(r), n >= 1 {
                        currentRow = n - 1
                    } else {
                        currentRow += 1
                    }
                    colCounter = -1
                case "c":
                    cellType = a["t"] ?? ""
                    vBuf = ""
                    isBuf = ""
                    if let ref = a["r"], let (row, col) = parseRef(ref) {
                        cellRow = row
                        cellCol = col
                        currentRow = row
                        colCounter = col
                    } else {
                        colCounter += 1
                        cellRow = max(currentRow, 0)
                        cellCol = colCounter
                    }
                case "v": inV = true
                case "is": inIS = true
                case "t": if inIS { inT = true }
                default: break
                }
            case .end(let name):
                switch name {
                case "v": inV = false
                case "t": inT = false
                case "is": inIS = false
                case "c":
                    var text = ""
                    switch cellType {
                    case "s":
                        if let idx = Int(vBuf.trimmingCharacters(in: .whitespacesAndNewlines)),
                           idx >= 0 && idx < shared.count {
                            text = shared[idx]
                        }
                    case "inlineStr":
                        text = isBuf
                    case "str":
                        text = vBuf
                    case "b":
                        text = vBuf == "1" ? "TRUE" : "FALSE"
                    case "e":
                        text = ""
                    default:
                        let v = vBuf.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let d = Double(v) {
                            text = XlsxReader.numText(d)
                        } else {
                            text = v
                        }
                    }
                    if !text.isEmpty && cellRow >= 0 && cellRow < 1_048_576 && cellCol >= 0 && cellCol < 16384 {
                        cells[cellRow, default: [:]][cellCol] = text
                        if cellRow > maxRow { maxRow = cellRow }
                        if cellCol > maxCol { maxCol = cellCol }
                    }
                default:
                    break
                }
            case .text(let s):
                if inV { vBuf += s }
                else if inT { isBuf += s }
            }
        }

        guard maxRow >= 0 && maxCol >= 0 else { return [] }
        guard (maxRow + 1) * (maxCol + 1) <= 4_000_000 else { throw XlsxReader.XlsxError.corrupt }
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
}
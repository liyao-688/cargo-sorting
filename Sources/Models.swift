import Foundation
import Combine

/// 一个分拣格子：某菜品 → 某档口 → 数量 + 备注 + 包装单位
/// 例：土豆 举3 30 斤，备注「40斤」（表里写 30+40斤）；或 芹菜 冰2 2 筐
struct Cell: Codable, Equatable, Identifiable {
    var item: String
    var stall: String
    var qty: Double
    var note: String
    /// 包装单位：筐、捆、包、箱、袋、盒、提、扎、件、托；空串表示按「斤」计
    var unit: String = ""

    var id: String { item + "|" + stall }

    /// 备注里的追加数量：表里写「3+3」，第二笔 3 落在备注里，这里抽出来当独立一份
    /// 只认按斤的（或不带单位的）数字；「2筐」这种包装数字不算进斤数
    var extraQtys: [Double] {
        guard !note.isEmpty else { return [] }
        var out: [Double] = []
        var i = note.startIndex
        while i < note.endIndex {
            if note[i].isNumber {
                var j = i
                var num = ""
                while j < note.endIndex, note[j].isNumber || note[j] == "." {
                    num.append(note[j])
                    j = note.index(after: j)
                }
                var pkg = false
                if j < note.endIndex, "筐捆包箱袋盒提扎件托".contains(note[j]) { pkg = true; j = note.index(after: j) }
                else if j < note.endIndex, note[j] == "斤" { j = note.index(after: j) }
                if !pkg, let v = Double(num), v > 0 { out.append(v) }
                i = j
            } else {
                i = note.index(after: i)
            }
        }
        return out
    }

    /// 这一格真正要的斤数：主数量 + 备注里的追加数量（3+3 就是 6 斤）
    var foodQty: Double { unit.isEmpty ? qty + extraQtys.reduce(0, +) : qty }

    init(item: String, stall: String, qty: Double, note: String, unit: String = "") {
        self.item = item
        self.stall = stall
        self.qty = qty
        self.note = note
        self.unit = unit
    }

    enum CodingKeys: String, CodingKey { case item, stall, qty, note, unit }

    /// 老版本存档没有 unit 字段，解码时按「斤」处理，保证升级不丢数据
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        item = try c.decode(String.self, forKey: .item)
        stall = try c.decode(String.self, forKey: .stall)
        qty = try c.decode(Double.self, forKey: .qty)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        unit = try c.decodeIfPresent(String.self, forKey: .unit) ?? ""
    }
}

/// 查询结果的一行
struct QueryRow: Identifiable, Equatable {
    var name: String
    var qty: Double
    var note: String
    var unit: String = ""
    var id: String { name }

    /// 数量文字：65 → 「65斤」；2 筐 → 「2筐」
    var text: String { unit.isEmpty ? fmtQty(qty) + "斤" : fmtQty(qty) + unit }
    /// 备注文字：统一加括号、正常字号显示，不再用小灰字
    var noteText: String { note.isEmpty ? "" : "（备注：\(note)）" }
}

/// 到货核对信息：哪些格子只写了备注没写斤数、比上一日少了哪些、哪些档口标了「已到齐」
struct ArrivalInfo: Equatable {
    var day: String
    var stall: String?                 // 为空表示全店核对
    var totalCells: Int                // 涉及格子数（有数量或只有备注）
    var filled: Int                    // 有斤数/件数的格子
    var notedOnly: [QueryRow]          // 只有备注、没数量的格子
    var missing: [QueryRow]            // 上一日有、这天没有的
    var stallsWithData: [String]     // 这天真正录到东西的档口
    var expectedStalls: [String]     // 这天「应该」有货的档口：当日有数据的 + 上一个有数据日的，用来算分母
    var arrivedMarked: [String]
    var arrivedTotal: Int { arrivedMarked.count }
    var unmarked: [String] { expectedStalls.filter { !arrivedMarked.contains($0) } }
    /// 整条没录的档口：上一天有货、这天一条都没有——这是最容易漏货的地方
    var noData: [String] { expectedStalls.filter { !stallsWithData.contains($0) } }
}

/// 一次分货里的一「份」：3 斤、5 斤、30 斤各算一份；表里同一个档口有两个 3 斤，就是两份 3 斤
struct BatchLine: Equatable {
    var qty: Double
    var unit: String
    var stall: String           // 空串表示没有档口要这个规格
    var seq: Int                // 同一规格同一档口里的第几份
    var note: String
    var nearest: [QueryRow]     // 没人要这个规格时的参考
    var exact: Bool

    var text: String { unit.isEmpty ? fmtQty(qty) + "斤" : fmtQty(qty) + unit }
    var stallText: String { seq > 1 ? stall + "（第\(seq)份）" : stall }
}

/// 查询里解析出的一个「数量 + 单位」规格
struct QuerySpec: Equatable {
    var qty: Double
    var unit: String
}

/// 一条分货记录：某天、某个规格的一「份」分给了哪个档口，是否已分
struct Pick: Codable, Identifiable, Equatable {
    var id: String
    var time: String          // HH:mm
    var item: String
    var qty: Double
    var unit: String
    var stall: String
    var done: Bool
    /// 同规格同档口的第几份（表里写 3+3 就是第 1、2 份）
    var seq: Int = 1

    var text: String { unit.isEmpty ? fmtQty(qty) + "斤" : fmtQty(qty) + unit }
    var stallText: String { seq > 1 ? stall + "（第\(seq)份）" : stall }

    enum CodingKeys: String, CodingKey { case id, time, item, qty, unit, stall, done, seq }

    init(id: String, time: String, item: String, qty: Double,
         unit: String, stall: String, done: Bool, seq: Int = 1) {
        self.id = id
        self.time = time
        self.item = item
        self.qty = qty
        self.unit = unit
        self.stall = stall
        self.done = done
        self.seq = seq
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        time = try c.decodeIfPresent(String.self, forKey: .time) ?? ""
        item = try c.decode(String.self, forKey: .item)
        qty = try c.decode(Double.self, forKey: .qty)
        unit = try c.decodeIfPresent(String.self, forKey: .unit) ?? ""
        stall = try c.decode(String.self, forKey: .stall)
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        seq = try c.decodeIfPresent(Int.self, forKey: .seq) ?? 1
    }
}

/// 一次查询的结果
struct QueryResult: Equatable {
    enum Kind { case item, stall, dayTotal, weight, batch, arrival, none }
    var kind: Kind
    var title: String
    var rows: [QueryRow]
    var total: Double
    /// 名字相近的其它菜品（说「土豆」时列出大土豆、小土豆…）
    var nearby: [String] = []
    /// 数量匹配没有完全一致的，取的是最接近的
    var approximate: Bool = false
    /// 到货核对详情
    var arrival: ArrivalInfo? = nil
    /// 这次查询顺带把某个档口标成了「已到齐」（说「举3到齐了」这类陈述句时）
    var didMark: Bool = false
    /// 这次打标涉及的档口名
    var markedStall: String = ""
    /// 一次分一批货的多个规格（说「土豆三斤五斤三十斤」时）
    var lines: [BatchLine] = []
}

/// 数量格式化：65.0 → "65"，18.5 → "18.5"
func fmtQty(_ v: Double) -> String {
    String(format: "%g", v)
}

/// 本地数据存储：按日期保存分拣矩阵，全部存在手机本地 JSON，完全不联网
final class SortingStore: ObservableObject {
    @Published private(set) var days: [String: [Cell]] = [:] { didSet { save() } }
    @Published var extraItems: [String] = [] { didSet { save() } }
    @Published var extraStalls: [String] = [] { didSet { save() } }
    /// 已标「货已到齐」的档口：日期 → 档口列表
    @Published private(set) var arrived: [String: [String]] = [:] { didSet { save() } }
    /// 分货记录：日期 → 这一批货各规格分给了谁、是否已经分好
    @Published private(set) var picks: [String: [Pick]] = [:] { didSet { save() } }

    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("sorting-data.json")
    }()

    private struct Persist: Codable {
        var days: [String: [Cell]]
        var extraItems: [String]
        var extraStalls: [String]
        var arrived: [String: [String]]?
        var picks: [String: [Pick]]?

        enum CodingKeys: String, CodingKey { case days, extraItems, extraStalls, arrived, picks }

        init(days: [String: [Cell]], extraItems: [String], extraStalls: [String],
             arrived: [String: [String]], picks: [String: [Pick]]) {
            self.days = days
            self.extraItems = extraItems
            self.extraStalls = extraStalls
            self.arrived = arrived
            self.picks = picks
        }

        /// 老存档没有 arrived / picks 字段，读成空，升级不丢数据
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            days = try c.decode([String: [Cell]].self, forKey: .days)
            extraItems = try c.decodeIfPresent([String].self, forKey: .extraItems) ?? []
            extraStalls = try c.decodeIfPresent([String].self, forKey: .extraStalls) ?? []
            arrived = try c.decodeIfPresent([String: [String]].self, forKey: .arrived)
            picks = try c.decodeIfPresent([String: [Pick]].self, forKey: .picks)
        }
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        return f
    }()

    init() { load() }

    static func dayKey(of date: Date) -> String { dayFormatter.string(from: date) }

    static func date(fromKey key: String) -> Date? { dayFormatter.date(from: key) }

    var allItems: [String] { BaseData.items + extraItems }
    var allStalls: [String] { BaseData.stalls + extraStalls }

    // MARK: - 日期

    /// 所有有数据的日期（升序）
    var activeDays: [String] { days.filter { !$0.value.isEmpty }.keys.sorted() }

    /// 最近一个（含未来日期）有数据的日子
    var latestDay: String? { activeDays.last }

    /// 打开 App 默认显示的日期：今天有数据就今天，否则跳到最近有数据的那天
    /// （这样提前导入明天/后天的表，打开就能直接看到数据）
    var defaultDay: String {
        let today = SortingStore.dayKey(of: Date())
        if !(days[today] ?? []).isEmpty { return today }
        return latestDay ?? today
    }

    /// 把 yyyy-MM-dd 换成 Date
    func date(forDay key: String) -> Date { SortingStore.date(fromKey: key) ?? Date() }

    // MARK: - 读取

    func cells(on day: String) -> [Cell] { days[day] ?? [] }

    func cell(item: String, stall: String, day: String) -> Cell? {
        days[day]?.first { $0.item == item && $0.stall == stall }
    }

    func unit(item: String, stall: String, day: String) -> String {
        cell(item: item, stall: stall, day: day)?.unit ?? ""
    }

    func qty(item: String, stall: String, day: String) -> Double {
        cell(item: item, stall: stall, day: day)?.qty ?? 0
    }

    func note(item: String, stall: String, day: String) -> String {
        cell(item: item, stall: stall, day: day)?.note ?? ""
    }

    /// 斤数合计只算按斤计的格子；一格写「3+3」按 6 斤算，不漏第二笔
    func itemTotal(_ item: String, day: String) -> Double {
        cells(on: day).filter { $0.item == item && $0.unit.isEmpty }.reduce(0) { $0 + $1.foodQty }
    }

    func stallTotal(_ stall: String, day: String) -> Double {
        cells(on: day).filter { $0.stall == stall && $0.unit.isEmpty }.reduce(0) { $0 + $1.foodQty }
    }

    func dayTotal(_ day: String) -> Double {
        cells(on: day).filter { $0.unit.isEmpty }.reduce(0) { $0 + $1.foodQty }
    }

    /// 当天包装格（筐/捆/包…）的条目数
    func packCount(_ day: String) -> Int {
        cells(on: day).filter { !$0.unit.isEmpty }.count
    }

    func distribution(_ item: String, day: String) -> [QueryRow] {
        cells(on: day)
            .filter { $0.item == item && ($0.qty > 0 || !$0.note.isEmpty) }
            .map { QueryRow(name: $0.stall, qty: $0.foodQty, note: $0.note, unit: $0.unit) }
            .sorted { $0.qty > $1.qty }
    }

    func stallList(_ stall: String, day: String) -> [QueryRow] {
        cells(on: day)
            .filter { $0.stall == stall && ($0.qty > 0 || !$0.note.isEmpty) }
            .map { QueryRow(name: $0.item, qty: $0.foodQty, note: $0.note, unit: $0.unit) }
            .sorted { $0.qty > $1.qty }
    }

    func previousDay(before day: String) -> String? {
        days.keys.filter { $0 < day }.sorted().last
    }

    // MARK: - 写入

    func setCell(item: String, stall: String, day: String, qty: Double, note: String) {
        var list = days[day] ?? []
        let trimmed = note.trimmingCharacters(in: .whitespaces)
        let old = list.first { $0.item == item && $0.stall == stall }
        let changed = old.map { abs($0.qty - qty) > 0.001 || $0.note != trimmed } ?? false
        if qty == 0 && trimmed.isEmpty {
            list.removeAll { $0.item == item && $0.stall == stall }
        } else if let idx = list.firstIndex(where: { $0.item == item && $0.stall == stall }) {
            list[idx].qty = qty
            list[idx].note = trimmed
            // 包装单位保持原样，不会被手工改数量时抹掉
        } else {
            list.append(Cell(item: item, stall: stall, qty: qty, note: trimmed))
        }
        days[day] = list
        // 数量/备注变了，之前按旧数字打的「已到齐」和分货勾选就不作数了，就地清掉
        if changed {
            if var a = arrived[day], a.contains(stall) {
                a.removeAll { $0 == stall }
                arrived[day] = a
            }
            if var p = picks[day], p.contains(where: { $0.item == item && $0.stall == stall }) {
                p.removeAll { $0.item == item && $0.stall == stall }
                picks[day] = p
            }
        }
    }

    func copyDay(from: String, to: String) {
        days[to] = days[from] ?? []
    }

    /// 一键清除某日全部数据（连同到货标记）
    func clearDay(_ day: String) {
        days[day] = []
        arrived[day] = []
        picks[day] = []
    }

    // MARK: - 分货记录

    static func timeKey(of date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: date)
    }

    func pickList(on day: String) -> [Pick] { picks[day] ?? [] }

    /// 落分货记录：按「份」记——同规格同档口第 1 份、第 2 份各记一条；
    /// 同一份重复查只更新时间，不会生出重复条目
    func addPicks(_ list: [Pick], day: String) {
        var cur = picks[day] ?? []
        for p in list {
            if let i = cur.firstIndex(where: { $0.item == p.item && $0.stall == p.stall
                && $0.unit == p.unit && abs($0.qty - p.qty) < 0.01 && $0.seq == p.seq }) {
                cur[i].time = p.time
            } else {
                cur.append(p)
            }
        }
        picks[day] = cur
    }

    func togglePick(_ id: String, day: String) {
        guard var list = picks[day], let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].done.toggle()
        picks[day] = list
    }

    func markAllPicksDone(day: String) {
        var list = picks[day] ?? []
        for i in list.indices { list[i].done = true }
        picks[day] = list
    }

    /// 当天分货汇总：笔数 / 已分笔数 / 合计斤数
    func pickSummary(day: String) -> (count: Int, done: Int, total: Double) {
        let list = picks[day] ?? []
        let done = list.filter { $0.done }.count
        let total = list.filter { $0.unit.isEmpty }.reduce(0) { $0 + $1.qty }
        return (list.count, done, total)
    }

    // MARK: - 到货核对

    func arrivedStalls(_ day: String) -> [String] {
        (arrived[day] ?? []).sorted()
    }

    func isArrived(_ stall: String, day: String) -> Bool {
        (arrived[day] ?? []).contains(stall)
    }

    func setArrived(_ stall: String, day: String, on: Bool) {
        var list = arrived[day] ?? []
        if on {
            if !list.contains(stall) { list.append(stall) }
        } else {
            list.removeAll { $0 == stall }
        }
        arrived[day] = list
    }

    func toggleArrived(_ stall: String, day: String) {
        setArrived(stall, day: day, on: !isArrived(stall, day: day))
    }

    /// 今天有数据的档口
    func stallsWithData(_ day: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for c in cells(on: day) where !seen.contains(c.stall) {
            seen.insert(c.stall)
            out.append(c.stall)
        }
        return out.sorted()
    }

    /// 到货核对：stall 传 nil 表示全店
    func arrivalReport(day: String, stall: String? = nil) -> ArrivalInfo {
        let scope = stall == nil ? cells(on: day) : cells(on: day).filter { $0.stall == stall }
        let all = scope.filter { $0.qty > 0 || !$0.note.isEmpty }
        let notedOnly = all.filter { $0.qty == 0 }
            .map { QueryRow(name: $0.stall + "·" + $0.item, qty: 0, note: $0.note, unit: $0.unit) }
        // 和上一个有数据的日子比：那天有数量、这天没有的
        var missing: [QueryRow] = []
        if let prev = previousDay(before: day) {
            let prevCells = cells(on: prev).filter { c in
                c.qty > 0 && (stall == nil || c.stall == stall)
            }
            let todayKeys = Set(cells(on: day).filter { c in
                c.qty > 0 && (stall == nil || c.stall == stall)
            }.map { $0.item + "|" + $0.stall })
            missing = prevCells
                .filter { !todayKeys.contains($0.item + "|" + $0.stall) }
                .map { QueryRow(name: $0.item, qty: $0.qty, note: $0.stall, unit: $0.unit) }
                .sorted { $0.qty > $1.qty }
        }
        let withData = stallsWithData(day)
        // 分母用「应该有的档口」：当日有数据的 + 上一个有数据日的。
        // 一个档口整条漏录时，它只会出现在上一日的名单里，靠这个才认得出来
        var expected = withData
        if let prev = previousDay(before: day) {
            for s in stallsWithData(prev) where !expected.contains(s) { expected.append(s) }
        }
        expected.sort()
        return ArrivalInfo(day: day,
                           stall: stall,
                           totalCells: all.count,
                           filled: all.filter { $0.qty > 0 }.count,
                           notedOnly: notedOnly,
                           missing: missing,
                           stallsWithData: stall == nil ? withData : [stall ?? ""],
                           expectedStalls: stall == nil ? expected : [stall ?? ""],
                           arrivedMarked: arrivedStalls(day))
    }

    // MARK: - 导入当日表

    struct ImportPayload: Codable {
        var date: String
        var cells: [Cell]
    }

    /// 用转换工具生成的 json 覆盖导入某一天的数据，自动收录新菜品/新档口
    func importDay(_ payload: ImportPayload) -> Int {
        var list: [Cell] = []
        for c in payload.cells {
            let item = c.item.trimmingCharacters(in: .whitespaces)
            let stall = c.stall.trimmingCharacters(in: .whitespaces)
            guard !item.isEmpty, !stall.isEmpty else { continue }
            if !allItems.contains(item) { extraItems.append(item) }
            if !allStalls.contains(stall) { extraStalls.append(stall) }
            list.append(Cell(item: item, stall: stall, qty: c.qty,
                             note: c.note.trimmingCharacters(in: .whitespaces),
                             unit: c.unit))
        }
        days[payload.date] = list
        // 整天的数字都换了，旧的「已到齐」标记不能再算数
        arrived[payload.date] = []
        return list.count
    }

    func addItem(_ name: String) {
        let t = name.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty && !allItems.contains(t) { extraItems.append(t) }
    }

    func addStall(_ name: String) {
        let t = name.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty && !allStalls.contains(t) { extraStalls.append(t) }
    }

    // MARK: - 查询

    static func normalizeQuery(_ raw: String) -> String {
        var s = raw.lowercased()
        let fillers = ["请问一下", "帮我查一下", "帮我查", "说一下", "播报一下", "念一下", "告诉我",
                       "查一下", "查询", "看下", "看看", "一下", "请问", "查", "多少斤两", "多少斤",
                       "多少个", "多少", "几斤", "几样", "一共", "分别", "都分给谁", "分给谁", "要什么",
                       "有哪些", "哪些", "今天的", "今天", "今日", "当日", "现在", "那个", "这个", "这",
                       "给我", "哪里", "哪儿", "在哪个", "谁", "啥", "什么", "的", "了", "吗", "呢", "啊", "呀", "吧"]
        for f in fillers { s = s.replacingOccurrences(of: f, with: "") }
        let remove = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        return s.components(separatedBy: remove).joined()
    }

    /// 把查询里的中文数字转成阿拉伯数字（冰二→冰2、举十一→举11），支持到 99
    static func cnDigits(_ s: String) -> String {
        let map: [Character: Int] = ["零":0,"一":1,"二":2,"两":2,"三":3,"四":4,
                                     "五":5,"六":6,"七":7,"八":8,"九":9]
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            if map[ch] != nil || ch == "十" {
                var j = i
                var run = ""
                while j < s.endIndex, map[s[j]] != nil || s[j] == "十" {
                    run.append(s[j]); j = s.index(after: j)
                }
                out += String(parseCN(run, map: map))
                i = j
            } else {
                out.append(ch)
                i = s.index(after: i)
            }
        }
        return out
    }

    private static func parseCN(_ run: String, map: [Character: Int]) -> Int {
        var total = 0, cur = 0
        for ch in run {
            if ch == "十" { total += (cur == 0 ? 1 : cur) * 10; cur = 0 }
            else if let d = map[ch] { cur = d }
        }
        return total + cur
    }

    /// 从查询里拆出「数量 + 单位」，如 5斤土豆 / 土豆5斤 / 2筐芹菜
    static func weightQuery(_ q: String) -> (w: Double, unit: String, rest: String)? {
        let pattern = "(\\d+(?:\\.\\d+)?)\\s*(斤|筐|捆|包|箱|袋|盒|提|扎|件|托)"
        guard let m = q.range(of: pattern, options: .regularExpression) else { return nil }
        let token = String(q[m])
        let unit = String(token.suffix(1))
        let num = token.dropLast().trimmingCharacters(in: .whitespaces)
        guard let w = Double(num) else { return nil }
        var rest = q
        rest.removeSubrange(m)
        return (w, unit, rest)
    }

    func search(_ raw: String, day: String) -> QueryResult {
        let q0 = Self.normalizeQuery(raw)
        let q = Self.cnDigits(q0)
        // 边说边标：「举3到齐了」「举3没到齐」——带档口名的陈述句，直接打标并回结果
        if let mark = Self.markQuery(q), let stall = matchedStall(in: q) {
            setArrived(stall, day: day, on: mark)
            var r = arrivalResult(day: day, stall: nil)
            r.didMark = true
            r.markedStall = stall
            r.title = stall + (mark ? " 已标到齐" : " 已取消到齐")
            return r
        }
        // 一次送一批同种菜、多个规格：「土豆三斤五斤三十斤」→ 每个规格分别告诉你是哪家
        if let batch = Self.batchQuery(q), let item = matchItem(batch.rest) {
            return batchResult(item: item, specs: batch.specs, day: day)
        }
        // 先按「数量 + 单位 + 菜名」的问法解析：五斤的土豆是谁家的 / 2筐芹菜谁要的
        if let wq = Self.weightQuery(q), let wr = weightResult(wq, day: day) { return wr }
        let r = lookup(q, raw: raw, day: day)
        if r.kind != .none { return r }
        if q0 != q { return lookup(q0, raw: raw, day: day) }
        return r
    }

    /// 语句里出现的档口名（取最长那个，避免「冰1」抢先「冰10」）
    private func matchedStall(in q: String) -> String? {
        allStalls
            .filter { !$0.isEmpty && (q.contains($0) || q.contains(Self.cnDigits($0))) }
            .max { $0.count < $1.count }
    }

    /// 判断是不是「打标」陈述句：true=标到齐，false=取消，nil=不是打标句（含问句）
    private static func markQuery(_ q: String) -> Bool? {
        if q.contains("吗") || q.contains("?") || q.contains("？") || q.contains("几") { return nil }
        if q.contains("没到齐") || q.contains("未到齐") || q.contains("取消到齐")
            || q.contains("取消到货") || q.contains("没到") { return false }
        if q.contains("到齐了") || q.contains("已经到齐") || q.contains("到齐") { return true }
        if q.contains("到了") || q.contains("到货了") || q.contains("已到") { return true }
        return nil
    }

    /// 名称匹配：先精确，再取「最长被包含」，避免 芹菜 抢走 芹菜段
    private func matchItem(_ q: String) -> String? {
        if let e = allItems.first(where: { $0 == q }) { return e }
        let hits = allItems.filter { $0.count >= 2 && q.contains($0) }.sorted { $0.count > $1.count }
        if let h = hits.first { return h }
        return allItems.first(where: { $0.contains(q) })
    }

    private func lookup(_ q: String, raw: String, day: String) -> QueryResult {
        if q.isEmpty || ["合计", "总计", "总量", "总数", "总斤数", "总共", "总"].contains(q) {
            if q.isEmpty && !(raw.contains("合计") || raw.contains("总") || raw.contains("今天") || raw.contains("当日")) {
                return QueryResult(kind: .none, title: "", rows: [], total: 0)
            }
            return QueryResult(kind: .dayTotal, title: "当日合计", rows: [], total: dayTotal(day))
        }

        // 到货核对：「货都到齐了吗」「冰2到齐了吗」
        if raw.contains("到齐") || raw.contains("到货") || raw.contains("齐了") || raw.contains("缺货")
            || (raw.contains("齐") && (raw.contains("吗") || raw.contains("没"))) {
            let stall = allStalls
                .filter { q.contains($0) || q.contains(Self.cnDigits($0)) }
                .max { $0.count < $1.count }
            return arrivalResult(day: day, stall: stall)
        }

        // 「五斤的土豆是谁家的」这类：数量 + 菜品 → 谁要的
        if let wq = Self.weightQuery(q), let r = weightResult(wq, day: day) {
            return r
        }

        if let item = allItems.first(where: { $0 == q }) {
            return itemResult(item, day: day)
        }
        if let stall = allStalls.first(where: { $0 == q }) {
            return QueryResult(kind: .stall, title: stall, rows: stallList(stall, day: day), total: stallTotal(stall, day: day))
        }
        if let item = matchItem(q) {
            return itemResult(item, day: day)
        }
        if let stall = allStalls.first(where: { $0.contains(q) || q.contains($0) }) {
            return QueryResult(kind: .stall, title: stall, rows: stallList(stall, day: day), total: stallTotal(stall, day: day))
        }
        return QueryResult(kind: .none, title: q, rows: [], total: 0)
    }

    /// 菜品结果，附带名字相近的其它菜品（土豆 → 大土豆 / 小土豆 / 土豆片…）
    private func itemResult(_ item: String, day: String) -> QueryResult {
        let nearby = allItems
            .filter { $0 != item && ($0.contains(item) || item.contains($0)) }
            .sorted { $0.count < $1.count }
        return QueryResult(kind: .item, title: item,
                           rows: distribution(item, day: day),
                           total: itemTotal(item, day: day),
                           nearby: Array(nearby.prefix(8)))
    }

    /// 到货核对结果
    private func arrivalResult(day: String, stall: String?) -> QueryResult {
        let info = arrivalReport(day: day, stall: stall)
        var rows: [QueryRow] = []
        if let stall = stall {
            rows = stallList(stall, day: day)
        } else {
            rows = info.unmarked.map { QueryRow(name: $0, qty: 0, note: "") }
        }
        return QueryResult(kind: .arrival,
                           title: stall == nil ? "货都到齐了吗" : stall! + " 到货核对",
                           rows: rows,
                           total: Double(info.filled),
                           arrival: info)
    }

    /// 数量匹配查询：找出拿到这个数量的档口；没有完全一致的时明确标成「最接近」
    private func weightResult(_ wq: (w: Double, unit: String, rest: String), day: String) -> QueryResult? {
        guard !wq.rest.isEmpty, let item = matchItem(wq.rest) else { return nil }
        let sameUnit = cells(on: day).filter { c in
            c.item == item && (wq.unit == "斤" ? c.unit.isEmpty : c.unit == wq.unit)
        }
        var approximate = false
        var rows = sameUnit.filter { c in
            abs(c.qty - wq.w) < 0.01 || c.extraQtys.contains { abs($0 - wq.w) < 0.01 }
        }
            .map { QueryRow(name: $0.stall, qty: wq.w, note: $0.note, unit: $0.unit) }
            .sorted { $0.qty > $1.qty }
        if rows.isEmpty {
            let near = sameUnit
                .filter { abs($0.foodQty - wq.w) <= 1.0 }
                .sorted { abs($0.foodQty - wq.w) < abs($1.foodQty - wq.w) }
            if !near.isEmpty {
                approximate = true
                rows = near.prefix(3).map { QueryRow(name: $0.stall, qty: $0.qty, note: $0.note, unit: $0.unit) }            } else {
                // 连接近的都没有：仍然把今天的实际分配列出来，别让用户空手而归
                let dist = distribution(item, day: day)
                if !dist.isEmpty {
                    approximate = true
                    rows = Array(dist.prefix(5))
                }
            }
        }
        let title = item + " " + fmtQty(wq.w) + wq.unit
        let nearby = allItems
            .filter { $0 != item && ($0.contains(item) || item.contains($0)) }
            .sorted { $0.count < $1.count }
        return QueryResult(kind: .weight, title: title, rows: rows,
                           total: rows.reduce(0) { $0 + $1.qty },
                           nearby: Array(nearby.prefix(6)),
                           approximate: approximate)
    }

    // MARK: - 一次分一批货

    /// 解析一批货里的多个规格：「土豆3斤5斤30斤」→ [3斤, 5斤, 30斤]；少于两个不算一批
    static func batchQuery(_ q: String) -> (specs: [QuerySpec], rest: String)? {
        let pattern = "(\\d+(?:\\.\\d+)?)\\s*(斤|筐|捆|包|箱|袋|盒|提|扎|件|托)"
        var specs: [QuerySpec] = []
        var rest = q
        while let m = rest.range(of: pattern, options: .regularExpression) {
            let token = String(rest[m])
            let unit = String(token.suffix(1))
            let num = token.dropLast().trimmingCharacters(in: .whitespaces)
            rest.removeSubrange(m)
            if let w = Double(num), w > 0 {
                specs.append(QuerySpec(qty: w, unit: unit))
            }
        }
        guard specs.count >= 2 else { return nil }
        return (specs, rest)
    }

    /// 一批货的结果：按「份」列——表里同一档口有两笔 3 斤，就出现两行 3 斤
    private func batchResult(item: String, specs: [QuerySpec], day: String) -> QueryResult {
        var lines: [BatchLine] = []
        var newPicks: [Pick] = []
        let stamp = Self.timeKey(of: Date())
        let all = cells(on: day).filter { $0.item == item }
        for s in specs {
            let cands = all.filter { c in s.unit == "斤" ? c.unit.isEmpty : c.unit == s.unit }
            var found: [(stall: String, note: String, seq: Int)] = []
            for c in cands {
                var seq = 0
                if abs(c.qty - s.qty) < 0.01 {
                    seq += 1
                    found.append((c.stall, c.note, seq))
                }
                for extra in c.extraQtys where abs(extra - s.qty) < 0.01 {
                    seq += 1
                    found.append((c.stall, c.note, seq))
                }
            }
            if found.isEmpty {
                let near = Array(cands
                    .sorted { abs($0.foodQty - s.qty) < abs($1.foodQty - s.qty) }
                    .prefix(2)
                    .map { QueryRow(name: $0.stall, qty: $0.foodQty, note: $0.note, unit: $0.unit) })
                lines.append(BatchLine(qty: s.qty, unit: s.unit, stall: "", seq: 1,
                                       note: "", nearest: near, exact: false))
            } else {
                for f in found {
                    lines.append(BatchLine(qty: s.qty, unit: s.unit, stall: f.stall, seq: f.seq,
                                           note: f.note, nearest: [], exact: true))
                    newPicks.append(Pick(id: UUID().uuidString, time: stamp, item: item,
                                         qty: s.qty, unit: s.unit, stall: f.stall,
                                         done: false, seq: f.seq))
                }
            }
        }
        addPicks(newPicks, day: day)
        let jin = specs.filter { $0.unit == "斤" }.reduce(0) { $0 + $1.qty }
        return QueryResult(kind: .batch, title: item, rows: [], total: jin, lines: lines)
    }

    // MARK: - 持久化

    private func save() {
        do {
            let p = Persist(days: days, extraItems: extraItems, extraStalls: extraStalls,
                            arrived: arrived, picks: picks)
            let data = try JSONEncoder().encode(p)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("保存失败: \(error)")
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let p = try? JSONDecoder().decode(Persist.self, from: data) else { return }
        days = p.days
        extraItems = p.extraItems
        extraStalls = p.extraStalls
        arrived = p.arrived ?? [:]
        picks = p.picks ?? [:]
    }
}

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
    /// 补充提示（到齐情况、没认出来该怎么说）
    var tip: String = ""
    /// 这次问的是哪样菜（作为下一句的上下文，比如先问「柿子」再问「3斤呢」）
    var item: String = ""
}

/// 数量格式化：65.0 → "65"，18.5 → "18.5"
func fmtQty(_ v: Double) -> String {
    String(format: "%g", v)
}

/// 本地数据存储：按日期保存分拣矩阵，全部存在手机本地 JSON，完全不联网
final class SortingStore: ObservableObject {
    @Published private(set) var days: [String: [Cell]] = [:] { didSet { version &+= 1; save() } }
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

    // MARK: - 内存索引（用内存换速度）

    /// 每次 days 变动 +1，索引据此判断要不要重建
    private var version: Int = 0

    /// 某一天预建好的索引：按档口、按菜品分好的组 + 各自斤数合计
    /// 换算一次之后，任一行、任一次查询都是字典取值，不再扫全表
    private struct DayIndex {
        var version: Int
        var byStall: [String: [Cell]]
        var byItem: [String: [Cell]]
        var stallTotal: [String: Double]
        var itemTotal: [String: Double]
        var cellKeys: [String: Cell]        // "菜品|档口" → 格子
        var staffTotal: Double
        var packCells: Int
    }

    private var indexCache: [String: DayIndex] = [:]

    private func index(_ day: String) -> DayIndex {
        if let c = indexCache[day], c.version == version { return c }
        let cells = days[day] ?? []
        var byStall: [String: [Cell]] = [:]
        var byItem: [String: [Cell]] = [:]
        var stallTotal: [String: Double] = [:]
        var itemTotal: [String: Double] = [:]
        var cellKeys: [String: Cell] = [:]
        var total = 0.0
        var pack = 0
        byStall.reserveCapacity(32)
        byItem.reserveCapacity(160)
        for c in cells {
            byStall[c.stall, default: []].append(c)
            byItem[c.item, default: []].append(c)
            cellKeys[c.item + "\u{1}" + c.stall] = c
            if c.unit.isEmpty {
                total += c.foodQty
                stallTotal[c.stall, default: 0] += c.foodQty
                itemTotal[c.item, default: 0] += c.foodQty
            } else {
                pack += 1
            }
        }
        let idx = DayIndex(version: version, byStall: byStall, byItem: byItem,
                           stallTotal: stallTotal, itemTotal: itemTotal,
                           cellKeys: cellKeys, staffTotal: total, packCells: pack)
        indexCache[day] = idx
        return idx
    }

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

    /// 分货记录的指纹：条数 + 已到笔数。目录页据此刷新「已到齐」，
    /// 不和 dataSignature 混在一起，免得勾一下就带着统计页整页重算
    var pickSignature: String {
        var parts: [String] = []
        parts.reserveCapacity(picks.count)
        for key in picks.keys.sorted() {
            let list = picks[key] ?? []
            let done = list.filter { $0.done }.count
            parts.append(key + ":" + String(list.count) + ":" + String(done))
        }
        return parts.joined(separator: "|")
    }

    /// 最近一个（含未来日期）有数据的日子
    var latestDay: String? { activeDays.last }

    /// 数据指纹：日期 + 条数 + 数量总和。分析页据此判断要不要重算，
    /// 免得每次点柱子、切分段都把所有天重新累加一遍（这是分析页卡的原因）
    var dataSignature: String {
        var parts: [String] = []
        parts.reserveCapacity(days.count)
        for key in days.keys.sorted() {
            let list = days[key] ?? []
            var sum = 0.0
            for c in list { sum += c.qty }
            parts.append(key + ":" + String(list.count) + ":" + String(Int(sum * 10)))
        }
        return parts.joined(separator: "|")
    }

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
        index(day).cellKeys[item + "\u{1}" + stall]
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
        index(day).itemTotal[item] ?? 0
    }

    func stallTotal(_ stall: String, day: String) -> Double {
        index(day).stallTotal[stall] ?? 0
    }

    func dayTotal(_ day: String) -> Double {
        index(day).staffTotal
    }

    /// 当天包装格（筐/捆/包…）的条目数
    func packCount(_ day: String) -> Int {
        index(day).packCells
    }

    func distribution(_ item: String, day: String) -> [QueryRow] {
        let list = index(day).byItem[item] ?? []
        return list
            .filter { $0.qty > 0 || !$0.note.isEmpty }
            .map { QueryRow(name: $0.stall, qty: $0.foodQty, note: $0.note, unit: $0.unit) }
            .sorted { $0.qty > $1.qty }
    }

    func stallList(_ stall: String, day: String) -> [QueryRow] {
        let list = index(day).byStall[stall] ?? []
        return list
            .filter { $0.qty > 0 || !$0.note.isEmpty }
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

    /// 清空全部日期（设置页里二次确认后才调）
    func clearAll() {
        days = [:]
        arrived = [:]
        picks = [:]
        flush()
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

    /// 查询结果行直接打勾：有这条分货记录就翻过来；
    /// 没有就补一条并记成「已分」——跟「今日分货」里勾的是同一份数据
    /// 同规格同档口可能有好几份（表里写 3+3），勾一行就把这几份一起翻
    func togglePickDone(item: String, stall: String, qty: Double, unit: String, day: String) {
        var list = picks[day] ?? []
        let hit = list.indices.filter {
            list[$0].item == item && list[$0].stall == stall
                && list[$0].unit == unit && abs(list[$0].qty - qty) < 0.01
        }
        if hit.isEmpty {
            list.append(Pick(id: UUID().uuidString, time: Self.timeKey(of: Date()),
                             item: item, qty: qty, unit: unit, stall: stall,
                             done: true, seq: 1))
        } else {
            let allDone = hit.allSatisfy { list[$0].done }
            for i in hit { list[i].done = !allDone }
        }
        picks[day] = list
    }

    /// 这行是否已经勾掉（全部份数都分完才算勾上）
    func isPickDone(item: String, stall: String, qty: Double, unit: String, day: String) -> Bool {
        let list = (picks[day] ?? []).filter {
            $0.item == item && $0.stall == stall
                && $0.unit == unit && abs($0.qty - qty) < 0.01
        }
        if list.isEmpty { return false }
        return list.allSatisfy { $0.done }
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

    /// 分货记录里已经全部分完的档口：这家当天的货一笔不剩都到了
    /// 目录里的「已到齐」要认这个，不用再让人手动勾一遍
    func pickDoneStalls(_ day: String) -> Set<String> {
        let list = picks[day] ?? []
        guard !list.isEmpty else { return [] }
        var allDone: [String: Bool] = [:]
        for p in list {
            allDone[p.stall] = (allDone[p.stall] ?? true) && p.done
        }
        return Set(allDone.filter { $0.value }.keys)
    }

    func arrivedStalls(_ day: String) -> [String] {
        var set = Set(arrived[day] ?? [])
        set.formUnion(pickDoneStalls(day))
        return set.sorted()
    }

    func isArrived(_ stall: String, day: String) -> Bool {
        if (arrived[day] ?? []).contains(stall) { return true }
        return pickDoneStalls(day).contains(stall)
    }

    /// 勾/取消「已到齐」：分货记录跟着一起变，两边永远说的是同一件事
    /// 标到齐 → 这家当天的分货全算已到；取消 → 全退回未到
    func setArrived(_ stall: String, day: String, on: Bool) {
        var list = arrived[day] ?? []
        if on {
            if !list.contains(stall) { list.append(stall) }
        } else {
            list.removeAll { $0 == stall }
        }
        arrived[day] = list

        if var p = picks[day], !p.isEmpty {
            var changed = false
            for i in p.indices where p[i].stall == stall && p[i].done != on {
                p[i].done = on
                changed = true
            }
            if changed { picks[day] = p }
        }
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
        let fillers = ["请问一下", "帮我查一下", "帮我查查", "帮我查", "帮忙查", "帮我看看", "给我看看",
                       "我想知道", "想知道", "麻烦查", "看一下", "看下", "看看",
                       "播报一下", "念一下", "念下", "报一下", "报下", "说一下", "说下", "告诉我",
                       "查一下", "查查看", "查询", "查查", "请问", "查",
                       "多少斤两", "多少斤", "多少个", "多少", "几斤", "几样",
                       "一共", "分别", "都分给谁", "分给谁", "要什么", "有哪些", "哪些",
                       "今天的", "今天", "今日", "当日", "现在", "刚才",
                       "那个", "这个", "那里", "这里",
                       "在哪个", "哪个", "哪里", "哪儿",
                       "哪个单位的", "哪个单位", "单位要的", "单位要", "单位",
                       "谁家要的", "是谁家", "谁家的", "谁家", "要的",
                       "这是我的", "这是", "这是谁", "这家", "那家",
                       "谁", "啥", "什么",
                       "还有没有", "还有", "都", "给我", "的", "了", "吗", "呢", "啊", "呀", "吧", "哦"]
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
        var total = 0, section = 0, cur = 0
        for ch in run {
            if ch == "万" { total += (section + cur) * 10000; section = 0; cur = 0 }
            else if ch == "千" { section += (cur == 0 ? 1 : cur) * 1000; cur = 0 }
            else if ch == "百" { section += (cur == 0 ? 1 : cur) * 100; cur = 0 }
            else if ch == "十" { section += (cur == 0 ? 1 : cur) * 10; cur = 0 }
            else if let d = map[ch] { cur = d }
        }
        return total + section + cur
    }

    /// 只把「中文数字 + 量词」转成阿拉伯数字（三十斤 → 30斤、两筐 → 2筐）。
    /// 菜名里的数字不动，避免「二刀蒜黄」被改成「2刀蒜黄」而查不到。
    static func arabicUnits(_ s: String) -> String {
        let units: Set<Character> = ["斤", "筐", "捆", "包", "箱", "袋", "盒", "提", "扎", "件", "托", "块", "个"]
        let cnMap: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
                                       "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        var out = ""
        var run = ""
        for ch in s {
            if cnMap[ch] != nil || ch == "十" || ch == "百" || ch == "千" || ch == "万" {
                run.append(ch)
            } else if units.contains(ch), !run.isEmpty {
                out += run == "半" ? "0.5" : String(parseCN(run, map: cnMap))
                run = ""
                out.append(ch)
            } else {
                out += run
                run = ""
                out.append(ch)
            }
        }
        out += run
        return out
    }

    /// 阿拉伯数字转中文（档口名 冰2 → 冰二，用户说「冰二」时也能对上）
    static func toCNDigits(_ s: String) -> String {
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            if ch.isNumber {
                var j = i
                var numStr = ""
                while j < s.endIndex, s[j].isNumber {
                    numStr.append(s[j])
                    j = s.index(after: j)
                }
                if let v = Int(numStr) { out += cnNumber(v) } else { out += numStr }
                i = j
                continue
            }
            out.append(ch)
            i = s.index(after: i)
        }
        return out
    }

    private static func cnNumber(_ v: Int) -> String {
        let d = Array("零一二三四五六七八九")
        if v < 0 || v > 9999 { return String(v) }
        if v < 10 { return String(d[v]) }
        if v < 20 { return "十" + (v % 10 == 0 ? "" : String(d[v % 10])) }
        if v < 100 { return String(d[v / 10]) + "十" + (v % 10 == 0 ? "" : String(d[v % 10])) }
        return String(v)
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

    /// 从 i 起读一段数字（阿拉伯数字或中文数字），返回数值和结束位置。
    /// 注意：Character.isNumber 对「五」「两」也返回 true（Unicode 数值属性），
    /// 所以中文数字必须单独判断，否则「六分之五」会算成「六分之零」
    private static func numRun(_ c: [Character], _ start: Int) -> (v: Double, end: Int)? {
        guard start < c.count else { return nil }
        let cnMap: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3,
                                       "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        func isADigit(_ ch: Character) -> Bool { ch >= "0" && ch <= "9" }
        func isCNNum(_ ch: Character) -> Bool {
            cnMap[ch] != nil || ch == "十" || ch == "百" || ch == "千"
        }
        if isADigit(c[start]) {
            var j = start
            var t = ""
            while j < c.count, isADigit(c[j]) { t.append(c[j]); j += 1 }
            if j + 1 < c.count, c[j] == ".", isADigit(c[j + 1]) {
                t.append(".")
                j += 1
                while j < c.count, isADigit(c[j]) { t.append(c[j]); j += 1 }
            }
            guard let d = Double(t) else { return nil }
            return (d, j)
        }
        if isCNNum(c[start]) {
            var j = start
            var t = ""
            while j < c.count, isCNNum(c[j]) { t.append(c[j]); j += 1 }
            return (Double(parseCN(t, map: cnMap)), j)
        }
        return nil
    }

    /// 把「六分之五」这类分数换成分货单上认的数字：六分之五 → 0.83、二分之一 → 0.5
    /// 中文的「A分之B」里 B 是分子、A 是分母，所以是 B ÷ A
    /// （不然归一化会把「六分之五斤」拆成「六分之」+ 5斤，答非所问）
    static func fractionValue(_ s: String) -> String {
        let c = Array(s)
        var out = ""
        var i = 0
        while i < c.count {
            if let a = numRun(c, i), a.end + 2 < c.count,
               c[a.end] == "分", c[a.end + 1] == "之",
               let b = numRun(c, a.end + 2), a.v > 0 {
                out += trimNum(b.v / a.v)
                i = b.end
                continue
            }
            if let a = numRun(c, i) {
                out += String(c[i..<a.end])
                i = a.end
                continue
            }
            out.append(c[i])
            i += 1
        }
        return out
    }

    /// 读「六两」里的「六」：读到「两」就停（「两」本身是重量单位，不能被当成数字 2）
    private static func liangRun(_ c: [Character], _ start: Int) -> (v: Double, end: Int)? {
        let cnMap: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3,
                                       "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        func isADigit(_ ch: Character) -> Bool { ch >= "0" && ch <= "9" }
        func isCNNum(_ ch: Character) -> Bool {
            cnMap[ch] != nil || ch == "十" || ch == "百" || ch == "千"
        }
        var j = start
        var t = ""
        while j < c.count, isADigit(c[j]) || (isCNNum(c[j]) && c[j] != "两") {
            t.append(c[j]); j += 1
        }
        guard !t.isEmpty, j < c.count, c[j] == "两" else { return nil }
        if let d = Double(t) { return (d, j) }
        return (Double(parseCN(t, map: cnMap)), j)
    }

    /// 「五斤六两」→ 5.6斤（现场最常这么报，以前只认 5 斤，剩下的「六两」被丢掉）
    static func mixedWeight(_ s: String) -> String {
        let c = Array(s)
        var out = ""
        var i = 0
        while i < c.count {
            if let a = numRun(c, i), a.end < c.count, c[a.end] == "斤",
               let b = liangRun(c, a.end + 1) {
                out += trimNum(a.v + b.v / 10) + "斤"
                i = b.end + 1
                continue
            }
            if let a = numRun(c, i) {
                out += String(c[i..<a.end])
                i = a.end
                continue
            }
            out.append(c[i])
            i += 1
        }
        return out
    }

    /// 0.8333 → 0.83；1.0 → 1
    static func trimNum(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        if r == r.rounded() { return String(Int(r)) }
        var t = String(format: "%.2f", r)
        while t.hasSuffix("0") { t.removeLast() }
        if t.hasSuffix(".") { t.removeLast() }
        return t
    }

    /// context：上一句问的菜名，用来接上「3斤呢」「还有5斤的呢」这种省略句
    func search(_ raw: String, day: String, context: String? = nil) -> QueryResult {
        let ctx = (context ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let q0 = Self.normalizeQuery(raw)
        // 半斤先转（三斤半 → 3.5斤），再单位归一 → 分数换算 → 几斤几两合并，顺序不能换
        let q = Self.mixedWeight(Self.fractionValue(
            Self.arabicUnits(TextCorrector.fixHalves(q0))))

        // 陈述句打标：「举3到齐了」；问句「举3到齐了吗」不会走到这里
        if let mark = Self.markQuery(raw: raw, q: q), let stall = matchedStall(in: q) {
            setArrived(stall, day: day, on: mark)
            var r = arrivalResult(day: day, stall: nil)
            r.didMark = true
            r.markedStall = stall
            r.title = stall + (mark ? " 已标到齐" : " 已取消到齐")
            return r
        }

        // 到货核对：「货都到齐了吗」「土豆到齐了吗」「还差哪个档口」
        if Self.arrivalQuery(raw, q) {
            let stall = matchedStall(in: q)
            if stall == nil, let item = matchItem(q) {
                return itemArrivalResult(item: item, day: day)
            }
            return arrivalResult(day: day, stall: stall)
        }

        // 一次送一批同种菜、多个规格：「土豆三斤五斤三十斤」→ 每个规格分别告诉你是哪家
        // 上一句已经在问某样菜时，「三斤五斤三十斤」也能直接接上
        if let batch = Self.batchQuery(q) {
            let rest = batch.rest.isEmpty ? ctx : batch.rest
            if let item = matchItem(rest) {
                return batchResult(item: item, specs: batch.specs, day: day)
            }
        }

        // 先按「数量 + 单位 + 菜名」的问法解析：五斤的土豆是谁家的 / 2筐芹菜谁要的
        if let wq = Self.weightQuery(q) {
            if let wr = weightResult(wq, day: day) { return wr }
            // 省略了菜名（「再来个5斤呢」）：用上一句的菜名补上
            if !ctx.isEmpty, let item = matchItem(ctx) {
                var wq2 = wq
                wq2.rest = item
                if let wr = weightResult(wq2, day: day) { return wr }
            }
        }
        let r = lookup(q, raw: raw, day: day)
        if r.kind != .none { return r }
        // 这句完全没头没尾（「还有呢」「再看看」）：把上一句的结果再说一遍，别答非所问
        if !ctx.isEmpty, let item = matchItem(ctx) {
            var again = itemResult(item, day: day)
            again.tip = "接着说「3斤」「5斤」或某个档口，我就按「" + item + "」继续查"
            return again
        }
        // 认不出来就明确反问，别再硬给一个看起来像答案的结果
        return QueryResult(kind: .none,
                           title: q.isEmpty ? "没听清，请再说一次" : "没找到「\(raw)」",
                           rows: [], total: 0,
                           tip: "可以说：菜名 + 斤数，例如「3斤的土豆谁要的」")
    }

    /// 语句里出现的档口名（取最长那个，避免「冰1」抢先「冰10」）；
    /// 同时支持用户说中文数字（冰二）对上「冰2」这种档口
    private func matchedStall(in q: String) -> String? {
        let qCN = Self.cnDigits(q)
        return allStalls
            .filter { s in
                guard !s.isEmpty else { return false }
                if q.contains(s) { return true }
                if qCN.contains(Self.cnDigits(s)) { return true }
                let cn = Self.toCNDigits(s)
                return cn != s && q.contains(cn)
            }
            .max { $0.count < $1.count }
    }

    /// 这句话是不是在问（而不是在下命令）。语音识别常把问句的尾巴吃掉，
    /// 所以这里尽量宽：只要带一个疑问标记就算问，问句绝不执行打标
    private static func isQuestion(_ raw: String) -> Bool {
        let marks = ["吗", "呢", "没", "几", "多少", "谁", "哪", "什么", "啥", "怎", "?", "？", "不", "么"]
        return marks.contains { raw.contains($0) }
    }

    /// 判断是不是「打标」陈述句：true=标到齐，false=取消，nil=不是打标句。
    /// 关键点：用**原话**判断疑问语气（归一化会把「吗/呢」删掉，以前会把问句当成命令执行）
    private static func markQuery(raw: String, q: String) -> Bool? {
        let plain = raw.trimmingCharacters(in: CharacterSet(charactersIn: "。.!！,， "))
        // 1) 明确的取消：只有整句没有疑问语气时才算命令
        let cancelKeys = ["没到齐", "未到齐", "取消到齐", "取消到货", "退回到齐"]
        if cancelKeys.contains(where: { q.contains($0) }) {
            return isQuestion(raw) ? nil : false
        }
        // 2) 末尾「没到 / 没来」这种陈述（「举3没到」）也算取消
        let negTail = ["没到", "没来", "未到", "没送到", "没到货"]
        if negTail.contains(where: { plain.hasSuffix($0) }) { return false }
        // 3) 问句一律不打标：「货齐了没有」「举3到货了没」都只是问
        if isQuestion(raw) { return nil }
        // 4) 肯定陈述
        if q.contains("到齐") || q.contains("到了") || q.contains("到货")
            || q.contains("已到") || q.contains("齐了") { return true }
        return nil
    }

    /// 是不是在问到货情况（问句、陈述句都算）
    /// 现场说法很杂：货齐了没 / 齐了没有 / 都到了吗 / 还差谁 / 谁还没到 / 够不够 …
    private static func arrivalQuery(_ raw: String, _ q: String) -> Bool {
        let keys = ["到齐", "到货", "齐了", "齐没", "齐不齐", "齐不", "没齐", "缺货", "没到", "没来", "没送",
                    "少货", "到没到", "都到", "全到", "都来", "差谁", "差哪", "缺哪", "缺谁", "来齐",
                    "齐吗", "收齐", "够不够", "还有谁", "谁没", "哪个没", "到完"]
        if keys.contains(where: { q.contains($0) }) { return true }
        // 只要句子里带个「齐」字，就当作到货核对——「货齐了没有」这种最短的口语全靠这一条兜住
        if raw.contains("齐") || q.contains("齐") { return true }
        return false
    }

    /// 常见别称、口语说法 → 表里的标准菜名
    static let itemAliases: [(String, String)] = [
        ("西红柿", "柿子"), ("番茄", "柿子"), ("洋柿子", "柿子"), ("西红市", "柿子"),
        ("马铃薯", "土豆"), ("洋芋", "土豆"), ("地蛋", "土豆"),
        ("洋葱", "黄圆葱"), ("圆葱", "黄圆葱"), ("葱头", "黄圆葱"),
        ("蒜薹", "蒜苔"), ("蒜台", "蒜苔"),
        ("有机花菜", "有机菜花"), ("花菜", "有机菜花"), ("菜花", "有机菜花"),
        ("豆芽", "绿豆芽"),
        ("辣椒", "尖椒"), ("青辣椒", "青椒"),
        ("圆生菜", "球生菜"),
        ("甘蓝", "紫甘蓝"), ("紫包菜", "紫甘蓝"),
        ("萝卜", "白萝卜"), ("水萝卜", "白萝卜"),
        ("莴笋", "莴苣肉"), ("莴苣", "莴苣肉"),
        ("玉米", "鲜黄玉米")
    ]

    private func aliasHit(in q: String) -> String? {
        guard !q.isEmpty else { return nil }
        for pair in Self.itemAliases.sorted(by: { $0.0.count > $1.0.count }) {
            guard q.contains(pair.0) else { continue }
            if let hit = allItems.first(where: { $0 == pair.1 }) { return hit }
            if let hit = allItems.first(where: { $0.contains(pair.1) }) { return hit }
        }
        return nil
    }

    /// 同音兜底匹配：土地 → 土豆、琴菜 → 芹菜
    static func pinyinBest(_ q: String, items: [String]) -> String? {
        let qp = TextCorrector.pinyin(q)
        guard qp.count >= 3 else { return nil }
        var bestWord: String? = nil
        var bestDist = 99
        for w in items where w.count >= 2 {
            let wp = TextCorrector.pinyin(w)
            guard !wp.isEmpty, abs(wp.count - qp.count) <= 1 else { continue }
            let d = TextCorrector.editDistance(qp, wp)
            guard d <= 1, d <= bestDist else { continue }
            if d < bestDist || bestWord == nil || w.count < (bestWord ?? "").count {
                bestDist = d
                bestWord = w
            }
        }
        return bestWord
    }

    /// 名称匹配：精确 → 别名 → 最长被包含 → 菜名包含查询 → 同音兜底
    private func matchItem(_ q: String) -> String? {
        guard !q.isEmpty else { return nil }
        if let e = allItems.first(where: { $0 == q }) { return e }
        if let a = aliasHit(in: q) { return a }
        if let h = allItems.filter({ $0.count >= 2 && q.contains($0) }).max(by: { $0.count < $1.count }) {
            return h
        }
        if let c = allItems.filter({ $0.contains(q) }).min(by: { $0.count < $1.count }) {
            return c
        }
        if q.count >= 2, q.count <= 6, let p = Self.pinyinBest(q, items: allItems) { return p }
        return nil
    }

    private func lookup(_ q: String, raw: String, day: String) -> QueryResult {
        if q.isEmpty || ["合计", "总计", "总量", "总数", "总斤数", "总共", "总"].contains(q) {
            if q.isEmpty && !(raw.contains("合计") || raw.contains("总") || raw.contains("今天") || raw.contains("当日")) {
                return QueryResult(kind: .none, title: "", rows: [], total: 0)
            }
            return QueryResult(kind: .dayTotal, title: "当日合计", rows: [], total: dayTotal(day))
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
        let rows = distribution(item, day: day)
        let nearby = allItems
            .filter { $0 != item && ($0.contains(item) || item.contains($0)) }
            .sorted { $0.count < $1.count }
        var r = QueryResult(kind: .item, title: item,
                            rows: rows,
                            total: itemTotal(item, day: day),
                            nearby: Array(nearby.prefix(8)),
                            item: item)
        if !rows.isEmpty {
            let arrived = rows.filter { isArrived($0.name, day: day) }.count
            r.tip = "已标到齐 " + String(arrived) + "/" + String(rows.count) + " 个档口"
        }
        return r
    }

    /// 「土豆到齐了吗」：按菜品看各档口到齐情况，没到齐的排前面
    private func itemArrivalResult(item: String, day: String) -> QueryResult {
        let rows = distribution(item, day: day).sorted { a, b in
            let am = isArrived(a.name, day: day)
            let bm = isArrived(b.name, day: day)
            if am != bm { return !am }
            return a.name < b.name
        }
        let arrived = rows.filter { isArrived($0.name, day: day) }.count
        var r = QueryResult(kind: .item,
                            title: item + " 到齐 " + String(arrived) + "/" + String(rows.count),
                            rows: rows,
                            total: itemTotal(item, day: day),
                            item: item)
        let pending = rows.filter { !isArrived($0.name, day: day) }.map { $0.name }
        if rows.isEmpty {
            r.tip = "今天没有「" + item + "」的到货记录"
        } else if pending.isEmpty {
            r.tip = "所有档口都已标到齐"
        } else {
            r.tip = "还没标到齐：" + pending.prefix(6).joined(separator: "、")
                + (pending.count > 6 ? " 等 " + String(pending.count) + " 个" : "")
        }
        return r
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
                           approximate: approximate,
                           item: item)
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
        return QueryResult(kind: .batch, title: item, rows: [], total: jin, lines: lines, item: item)
    }

    // MARK: - 持久化

    /// 写盘防抖：改一个数字不再整库编码+落盘（那是输入时卡顿的大头），
    /// 攒 0.4 秒、在后台队列写一次；进后台或退出前会强制 flush，数据不会丢。
    private var pendingSave: DispatchWorkItem?

    private func save() {
        pendingSave?.cancel()
        // 快照值类型，字典是 COW，这里成本极低
        let p = Persist(days: days, extraItems: extraItems, extraStalls: extraStalls,
                        arrived: arrived, picks: picks)
        let url = fileURL
        let work = DispatchWorkItem {
            do {
                let data = try JSONEncoder().encode(p)
                try data.write(to: url, options: .atomic)
            } catch {
                print("保存失败: \(error)")
            }
        }
        pendingSave = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// 立即落盘（切后台、被系统回收前调用）
    func flush() {
        pendingSave?.cancel()
        pendingSave = nil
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

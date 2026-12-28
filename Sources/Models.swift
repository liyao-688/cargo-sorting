import Foundation
import Combine

/// 一个分拣格子：某菜品 → 某档口 → 数量(斤) + 备注(如 补/粉/换粉)
struct Cell: Codable, Equatable, Identifiable {
    var item: String
    var stall: String
    var qty: Double
    var note: String
    var id: String { item + "|" + stall }
}

/// 查询结果的一行
struct QueryRow: Identifiable, Equatable {
    var name: String
    var qty: Double
    var note: String
    var id: String { name }
}

/// 一次查询的结果
struct QueryResult: Equatable {
    enum Kind { case item, stall, dayTotal, none }
    var kind: Kind
    var title: String
    var rows: [QueryRow]
    var total: Double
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

    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("sorting-data.json")
    }()

    private struct Persist: Codable {
        var days: [String: [Cell]]
        var extraItems: [String]
        var extraStalls: [String]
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

    // MARK: - 读取

    func cells(on day: String) -> [Cell] { days[day] ?? [] }

    func cell(item: String, stall: String, day: String) -> Cell? {
        days[day]?.first { $0.item == item && $0.stall == stall }
    }

    func qty(item: String, stall: String, day: String) -> Double {
        cell(item: item, stall: stall, day: day)?.qty ?? 0
    }

    func note(item: String, stall: String, day: String) -> String {
        cell(item: item, stall: stall, day: day)?.note ?? ""
    }

    func itemTotal(_ item: String, day: String) -> Double {
        cells(on: day).filter { $0.item == item }.reduce(0) { $0 + $1.qty }
    }

    func stallTotal(_ stall: String, day: String) -> Double {
        cells(on: day).filter { $0.stall == stall }.reduce(0) { $0 + $1.qty }
    }

    func dayTotal(_ day: String) -> Double {
        cells(on: day).reduce(0) { $0 + $1.qty }
    }

    func distribution(_ item: String, day: String) -> [QueryRow] {
        cells(on: day)
            .filter { $0.item == item && ($0.qty > 0 || !$0.note.isEmpty) }
            .map { QueryRow(name: $0.stall, qty: $0.qty, note: $0.note) }
            .sorted { $0.qty > $1.qty }
    }

    func stallList(_ stall: String, day: String) -> [QueryRow] {
        cells(on: day)
            .filter { $0.stall == stall && ($0.qty > 0 || !$0.note.isEmpty) }
            .map { QueryRow(name: $0.item, qty: $0.qty, note: $0.note) }
            .sorted { $0.qty > $1.qty }
    }

    func previousDay(before day: String) -> String? {
        days.keys.filter { $0 < day }.sorted().last
    }

    // MARK: - 写入

    func setCell(item: String, stall: String, day: String, qty: Double, note: String) {
        var list = days[day] ?? []
        let trimmed = note.trimmingCharacters(in: .whitespaces)
        if qty == 0 && trimmed.isEmpty {
            list.removeAll { $0.item == item && $0.stall == stall }
        } else if let idx = list.firstIndex(where: { $0.item == item && $0.stall == stall }) {
            list[idx].qty = qty
            list[idx].note = trimmed
        } else {
            list.append(Cell(item: item, stall: stall, qty: qty, note: trimmed))
        }
        days[day] = list
    }

    func copyDay(from: String, to: String) {
        days[to] = days[from] ?? []
    }

    /// 一键清除某日全部数据
    func clearDay(_ day: String) {
        days[day] = []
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
                             note: c.note.trimmingCharacters(in: .whitespaces)))
        }
        days[payload.date] = list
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

    func search(_ raw: String, day: String) -> QueryResult {
        let q = Self.normalizeQuery(raw)
        let r = lookup(q, raw: raw, day: day)
        if r.kind != .none { return r }
        let q2 = Self.cnDigits(q)
        if q2 != q { return lookup(q2, raw: raw, day: day) }
        return r
    }

    private func lookup(_ q: String, raw: String, day: String) -> QueryResult {
        if q.isEmpty {
            if raw.contains("合计") || raw.contains("总") || raw.contains("今天") || raw.contains("当日") {
                return QueryResult(kind: .dayTotal, title: "当日合计", rows: [], total: dayTotal(day))
            }
            return QueryResult(kind: .none, title: "", rows: [], total: 0)
        }
        if let item = allItems.first(where: { $0 == q }) {
            return QueryResult(kind: .item, title: item, rows: distribution(item, day: day), total: itemTotal(item, day: day))
        }
        if let stall = allStalls.first(where: { $0 == q }) {
            return QueryResult(kind: .stall, title: stall, rows: stallList(stall, day: day), total: stallTotal(stall, day: day))
        }
        if let item = allItems.first(where: { $0.contains(q) || q.contains($0) }) {
            return QueryResult(kind: .item, title: item, rows: distribution(item, day: day), total: itemTotal(item, day: day))
        }
        if let stall = allStalls.first(where: { $0.contains(q) || q.contains($0) }) {
            return QueryResult(kind: .stall, title: stall, rows: stallList(stall, day: day), total: stallTotal(stall, day: day))
        }
        return QueryResult(kind: .none, title: q, rows: [], total: 0)
    }

    // MARK: - 持久化

    private func save() {
        do {
            let p = Persist(days: days, extraItems: extraItems, extraStalls: extraStalls)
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
    }
}
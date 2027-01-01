import Foundation

/// 表格文档解析器：把从 xlsx / csv / 文本读到的二维矩阵，对齐成 App 的菜品 × 档口数据。
/// 规则与电脑端 tools/convert_xls.py 保持一致，方便手机离线导入每日分拣表。
enum TableParser {

    /// 包装/件数单位：这类格子按「数量 + 单位」显示（2筐、1捆），不再塞进备注
    static let packUnitList: [String] = ["筐", "捆", "包", "箱", "袋", "盒", "提", "扎", "件", "托"]

    private static let skipHeaders: Set<String> = ["项目名称", "项目 名称", "合计", "总计", "名称", "菜品", "货品",
                                                     "备注", "斤数", "数量", "总斤数", "合计斤数", "总合计", "序号", "项目"]

    /// 解析二维矩阵。
    /// - Parameters:
    ///   - matrix: 每行一个数组，单元格为字符串
    ///   - stallNames: 当前可用档口名（内置 + 已新增）
    ///   - fallbackDate: 表内取不到日期时使用的日期（yyyy-MM-dd）
    /// - Returns: 导入载荷；若矩阵为空或识别不到任何档口/菜品则返回 nil
    static func parse(matrix: [[String]], stallNames: [String], fallbackDate: String) -> SortingStore.ImportPayload? {
        let rows = matrix.filter { !$0.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
        guard rows.count >= 2 else { return nil }

        // 档口名归一化映射：去空格 -> 标准名
        var stallMap: [String: String] = [:]
        for name in stallNames {
            stallMap[norm(name)] = name
        }

        // 找表头行：前 5 行里，命中档口名最多的一行
        var headerRow = 0
        var bestHits = -1
        for (idx, row) in rows.prefix(5).enumerated() {
            let hits = row.filter { stallMap[norm($0)] != nil }.count
            if hits > bestHits {
                bestHits = hits
                headerRow = idx
            }
        }
        if bestHits <= 0 {
            // 一个已知档口都没命中：找首格是“项目名称/名称/菜品”且后面有多列内容的行当表头
            var found = false
            for (idx, row) in rows.prefix(5).enumerated() {
                let first = norm(row.first ?? "")
                let others = row.dropFirst().filter { !norm($0).isEmpty }.count
                if skipHeaders.contains(first) && others >= 2 {
                    headerRow = idx
                    found = true
                    break
                }
            }
            guard found else { return nil }
        }

        let header = rows[headerRow]
        var colStall: [Int: String] = [:]
        for (c, cell) in header.enumerated() {
            guard c > 0 else { continue }              // 首列是菜品名
            let n = norm(cell)
            if n.isEmpty || skipHeaders.contains(n) { continue }
            if n.contains("公司") || (n.contains("年") && n.contains("月")) { continue }
            if n.count > 16 { continue }               // 过长的格子不是档口名
            // 已知档口用 App 内标准名；未知档口按表内名称收录（导入时自动新增，名称与表格一致）
            colStall[c] = stallMap[n] ?? n
        }
        guard !colStall.isEmpty else { return nil }

        let title = rows.prefix(3).flatMap { $0 }.joined(separator: " ")
        let date = Self.date(in: title, fallback: fallbackDate)

        var cells: [Cell] = []
        for (r, row) in rows.enumerated() {
            if r <= headerRow { continue }             // 表头及以上（标题/公司/日期行）不录入
            let item = norm(row.first ?? "")
            if item.isEmpty || skipHeaders.contains(item) { continue }
            if item.contains("公司") || item.contains("年") && item.contains("月") { continue }
            if item == "合计" { continue }

            for (c, stall) in colStall {
                guard c < row.count else { continue }
                guard let split = splitCell(row[c]) else { continue }
                if split.qty == 0 && split.note.isEmpty && split.unit.isEmpty { continue }
                cells.append(Cell(item: item, stall: stall, qty: split.qty,
                                  note: split.note, unit: split.unit))
            }
        }
        guard !cells.isEmpty else { return nil }
        return SortingStore.ImportPayload(date: date, cells: cells)
    }

    /// 拆分单个格子：
    /// - 「30」→ 30 斤
    /// - 「30+40斤」→ 30 斤，备注「40斤」（界面显示为「（备注：40斤）」）
    /// - 「30包」「2筐」「一捆」→ 30 包 / 2 筐 / 1 捆（按单位显示，不再当备注）
    /// - 「补」→ 纯备注
    /// 返回 nil 表示空格。
    static func splitCell(_ raw: String) -> (qty: Double, note: String, unit: String)? {
        let s = raw.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return nil }

        // 整格就是「数量 + 包装单位」：30包、2筐、一捆、两箱
        if let p = leadingPack(s) { return (p.qty, "", p.unit) }

        let digits = s.range(of: #"\d+(?:\.\d+)?"#, options: .regularExpression)
        guard let first = digits else { return (0, s, "") }

        let head = String(s[first])
        var rest = String(s[first.upperBound...])
        rest = rest.replacingOccurrences(of: #"^[\s\+/／]+"#, with: "", options: .regularExpression)
        rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: "，,。."))
        // 数字后面直接跟「斤」：不当作备注
        if rest.hasPrefix("斤") { rest.removeFirst() }
        rest = rest.trimmingCharacters(in: .whitespaces)

        return (Double(head) ?? 0, rest, "")
    }

    /// 识别开头的「数量 + 包装单位」，支持阿拉伯数字与中文数字
    private static func leadingPack(_ s: String) -> (qty: Double, unit: String)? {
        let unitGroup = "(筐|捆|包|箱|袋|盒|提|扎|件|托)"
        let arabic = "^(\\d+(?:\\.\\d+)?)\\s*" + unitGroup
        if let m = s.range(of: arabic, options: .regularExpression) {
            let token = String(s[m])
            let unit = String(token.suffix(1))
            let num = token.dropLast().trimmingCharacters(in: .whitespaces)
            if let q = Double(num) { return (q, unit) }
        }
        let chinese = "^([一二两三四五六七八九十]{1,3})\\s*" + unitGroup
        if let m = s.range(of: chinese, options: .regularExpression) {
            let token = String(s[m])
            let unit = String(token.suffix(1))
            let cn = token.dropLast().trimmingCharacters(in: .whitespaces)
            let q = Double(cnNumber(cn))
            if q > 0 { return (q, unit) }
        }
        return nil
    }

    /// 中文数字转阿拉伯数字（一到九十九）
    private static func cnNumber(_ s: String) -> Int {
        let map: [Character: Int] = ["零":0,"一":1,"二":2,"两":2,"三":3,"四":4,
                                     "五":5,"六":6,"七":7,"八":8,"九":9]
        var total = 0, cur = 0
        for ch in s {
            if ch == "十" { total += (cur == 0 ? 1 : cur) * 10; cur = 0 }
            else if let d = map[ch] { cur = d }
        }
        return total + cur
    }

    /// 从文本拆成二维矩阵：按换行分行，行内优先按制表符，其次按逗号/中文逗号分隔。
    static func matrix(from text: String) -> [[String]] {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.filter { !$0.isEmpty }.map { line in
            if line.contains("\t") {
                return line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            }
            if line.contains(",") || line.contains("，") {
                return line.components(separatedBy: CharacterSet(charactersIn: ",，")).map { $0.trimmingCharacters(in: .whitespaces) }
            }
            return [line]
        }
    }

    /// 从文本里提取日期，优先 yyyy年M月d日，其次 yyyy-M-d / M.d
    static func date(in text: String, fallback: String) -> String {
        let patterns = [
            #"(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日"#,
            #"(\d{4})[-/](\d{1,2})[-/](\d{1,2})"#
        ]
        for p in patterns {
            if let m = text.range(of: p, options: .regularExpression) {
                let sub = String(text[m])
                let parts = sub.components(separatedBy: CharacterSet(charactersIn: "年月-/日 ．.")).filter { !$0.isEmpty }
                if parts.count == 3, let y = Int(parts[0]), let mo = Int(parts[1]), let d = Int(parts[2]) {
                    return String(format: "%04d-%02d-%02d", y, mo, d)
                }
            }
        }
        return fallback
    }

    private static func norm(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
    }
}

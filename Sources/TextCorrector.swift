import Foundation

/// 语音识别结果的后处理，专门对付「听得见但听不懂」的现场口语：
/// 1) 半斤 / 一斤半 → 0.5 斤 / 1.5 斤
/// 2) 单位同音：3金→3斤、2框→2筐、1困→1捆、5代→5袋
/// 3) 意图同音：到起/到气→到齐、当口→档口、那家→哪家
/// 4) 菜名/档口名同音纠错：拼音完全相同（芹才→芹菜）或只差一个音节（土地→土豆），
///    首字不同也纠，不再要求「首字必须相同」
/// 全流程只用系统自带的拼音转换（StringTransform），不联网、不引入第三方库
enum TextCorrector {

    // MARK: - 对外入口

    static func corrected(_ text: String, vocab: [String]) -> String {
        guard !text.isEmpty else { return text }
        // 联网识别会顺手加标点，先把标点去掉再纠错/匹配
        var s = stripPunctuation(text)
        // 分数要在去标点之前转：识别爱把「六分之五」写成 5/6，
        // 后面查询归一化会把斜杠当标点删掉，句子就变成「56」了
        s = fixFractions(s)
        s = fixHalves(s)
        s = fixUnits(s)
        s = fixIntentWords(s)
        s = fixWords(s, vocab: vocab)
        return s
    }

    private static let punctuation: Set<Character> =
        Set("。，、？！：；「」『』“”‘’（）《》,.!?:;\"'()[]{}…—-~·　")

    static func stripPunctuation(_ s: String) -> String {
        var out = ""
        for ch in s where !punctuation.contains(ch) { out.append(ch) }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 半斤 / 一斤半

    private static let halfTable: [(String, String)] = [
        ("一斤半", "1.5斤"), ("两斤半", "2.5斤"), ("三斤半", "3.5斤"),
        ("半斤", "0.5斤"), ("半筐", "0.5筐"), ("半箱", "0.5箱"), ("半捆", "0.5捆")
    ]

    static func fixHalves(_ s: String) -> String {
        var out = s
        for item in halfTable { out = out.replacingOccurrences(of: item.0, with: item.1) }
        return out
    }

    // MARK: - 分数：六分之五 / 5/6 / 六分之5

    /// 识别把「六分之五」写成 5/6 时，播报会念成「五杠六」、查询归一化又会把斜杠当标点删成 56。
    /// 这里统一收回中文分数写法：5/6 → 六分之五，「六分之5」→ 六分之五。
    /// 后面查询阶段再由 SortingStore.fractionValue 换算成小数去对货单。
    static func fixFractions(_ s: String) -> String {
        let c = Array(s)
        // 只认阿拉伯数字：Character.isNumber 对「五」「两」也是 true，
        // 用它会把「六分之五」当成「数字分之数字」，改出「六分之零」
        func isADigit(_ ch: Character) -> Bool { ch >= "0" && ch <= "9" }
        var out = ""
        var i = 0
        while i < c.count {
            // A/B（A、B 都是阿拉伯数字）
            var j = i
            while j < c.count, isADigit(c[j]) { j += 1 }
            if j > i, j < c.count, "/／÷∕⁄".contains(c[j]) {
                var k = j + 1
                while k < c.count, isADigit(c[k]) { k += 1 }
                if k > j + 1, j - i <= 3, k - j - 1 <= 3 {
                    let a = String(c[i..<j]), b = String(c[(j + 1)..<k])
                    // 5/6 = 六分之五：分母（后一个）说在前
                    out += cnNumber(Int(b) ?? 0) + "分之" + cnNumber(Int(a) ?? 0)
                    i = k
                    continue
                }
            }
            if j > i { out += String(c[i..<j]); i = j; continue }

            // 「六分之5」：分之后面跟着阿拉伯数字，换成中文
            if c[i] == "分", i + 2 < c.count, c[i + 1] == "之", isADigit(c[i + 2]) {
                var k = i + 2
                while k < c.count, isADigit(c[k]) { k += 1 }
                out += "分之" + cnNumber(Int(String(c[(i + 2)..<k])) ?? 0)
                i = k
                continue
            }
            out.append(c[i])
            i += 1
        }
        return out
    }

    /// 数字转中文读法（分数用，最大到千位）：5 → 五、12 → 十二、100 → 一百
    static func cnNumber(_ v: Int) -> String {
        let digits = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        if v <= 0 { return "零" }
        if v < 10 { return digits[v] }
        if v < 20 { return "十" + (v % 10 == 0 ? "" : digits[v % 10]) }
        if v < 100 {
            let t = v / 10, o = v % 10
            return digits[t] + "十" + (o == 0 ? "" : digits[o])
        }
        if v < 1000 {
            let h = v / 100, rest = v % 100
            var out = digits[h] + "百"
            if rest == 0 { return out }
            if rest < 10 { return out + "零" + digits[rest] }
            out += (rest / 10 == 0 ? "" : digits[rest / 10] + "十")
            if rest % 10 != 0 { out += digits[rest % 10] }
            return out
        }
        return String(v)
    }

    // MARK: - 单位同音

    private static let unitFix: [Character: Character] = [
        "金": "斤", "今": "斤", "劲": "斤", "巾": "斤", "紧": "斤",
        "框": "筐", "况": "筐", "匡": "筐",
        "困": "捆", "昆": "捆",
        "宝": "包", "报": "包",
        "代": "袋", "带": "袋",
        "何": "盒", "核": "盒",
        "乡": "箱", "相": "箱",
        "体": "提", "题": "提",
        "炸": "扎", "建": "件", "见": "件"
    ]

    /// 只有「紧跟在数量后面」的错字才纠正，避免把「金针菇」「合计」改坏
    static func fixUnits(_ s: String) -> String {
        let chars = Array(s)
        guard !chars.isEmpty else { return s }
        var out = ""
        for i in 0..<chars.count {
            let ch = chars[i]
            if let right = unitFix[ch], i > 0, isQuantityChar(chars[i - 1]) {
                out.append(right)
                continue
            }
            out.append(ch)
        }
        return out
    }

    private static func isQuantityChar(_ c: Character) -> Bool {
        if c.isNumber { return true }
        return "零〇一二三四五六七八九十百千万两半".contains(c)
    }

    // MARK: - 意图关键词同音

    private static let intentTable: [(String, String)] = [
        ("到起", "到齐"), ("到气", "到齐"), ("道齐", "到齐"), ("到七", "到齐"),
        ("到其", "到齐"), ("到旗", "到齐"), ("倒齐", "到齐"),
        ("当口", "档口"), ("挡口", "档口"), ("党口", "档口"),
        ("那家", "哪家"), ("拿家", "哪家"), ("呐家", "哪家"),
        ("盒计", "合计"), ("合记", "合计"), ("核计", "合计"),
        ("多少金", "多少斤"), ("几金", "几斤")
    ]

    static func fixIntentWords(_ s: String) -> String {
        var out = s
        for item in intentTable { out = out.replacingOccurrences(of: item.0, with: item.1) }
        return out
    }

    // MARK: - 菜名 / 档口名同音纠错

    /// 这些字是句式骨架，出现在片段里就不当菜名纠，免得把整句改坏
    private static let stopChars: Set<Character> = Set("一二三四五六七八九十百千两斤筐捆包箱袋盒提扎件托的了吗呢是哪个多少谁家要到齐货这那有还都请查说我你他她它和再给分送单位半块个")

    private static func containsDigit(_ s: String) -> Bool {
        s.contains { $0.isNumber }
    }

    /// 词表索引：按词表指纹缓存，只在菜名/档口变化时重建一次
    /// （以前每说一句都重建 200 多个词的拼音字典，这是查询卡顿的主因）
    private final class WordIndex {
        let words: Set<String>
        /// 拼音 → 词（拼音完全一致的快速通道）
        let byPy: [String: [String]]
        /// 拼音长度 → [(拼音, 词)]，只跟长度接近的桶比，省掉大量编辑距离计算
        let byLen: [Int: [(String, String)]]
        /// 词表里出现过的字数，只试这些窗口长度
        let lens: [Int]

        init(_ vocab: [String]) {
            var set = Set<String>()
            for w in vocab where w.count >= 2 && w.count <= 6 && !w.contains(where: { $0.isNumber }) {
                set.insert(w)
            }
            words = set
            var py: [String: [String]] = [:]
            var ln: [Int: [(String, String)]] = [:]
            var ls = Set<Int>()
            for w in set {
                let p = TextCorrector.pinyin(w)
                py[p, default: []].append(w)
                ln[p.count, default: []].append((p, w))
                ls.insert(w.count)
            }
            byPy = py
            byLen = ln
            lens = ls.sorted(by: >)
        }
    }

    private static let lock = NSLock()

    private static func signature(_ vocab: [String]) -> Int {
        var h = vocab.count
        for w in vocab { h = h &* 31 &+ w.hashValue }
        return h
    }

    private static var indexCache: WordIndex? = nil
    private static var indexSig: Int = 0

    private static func index(_ vocab: [String]) -> WordIndex {
        let sig = signature(vocab)
        lock.lock()
        if let c = indexCache, sig == indexSig {
            lock.unlock()
            return c
        }
        lock.unlock()
        let idx = WordIndex(vocab)
        lock.lock()
        indexCache = idx
        indexSig = sig
        lock.unlock()
        return idx
    }

    /// 后台预热：进查询页时先把词表索引算好，第一次说话就不用等了
    static func prepare(_ vocab: [String]) {
        _ = index(vocab)
    }

    static func fixWords(_ text: String, vocab: [String]) -> String {
        let idx = index(vocab)
        guard !idx.words.isEmpty else { return text }

        let chars = Array(text)
        var out = ""
        var i = 0
        while i < chars.count {
            let maxLen = min(6, chars.count - i)
            var done = false
            for len in idx.lens where len <= maxLen {
                let seg = String(chars[i..<(i + len)])
                // 1) 原样命中，直接保留
                if idx.words.contains(seg) {
                    out += seg; i += len; done = true; break
                }
                // 2) 同音 / 近音纠错
                if let fix = bestHomophone(seg, idx: idx) {
                    out += fix; i += len; done = true; break
                }
            }
            if done { continue }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func bestHomophone(_ seg: String, idx: WordIndex) -> String? {
        guard !containsDigit(seg), !seg.contains(where: { stopChars.contains($0) }) else { return nil }
        let py = pinyin(seg)
        guard py.count >= 2 else { return nil }
        // 拼音完全一致：芹才 → 芹菜、土逗 → 土豆
        if let same = idx.byPy[py], !same.isEmpty,
           let w = same.min(by: { abs($0.count - seg.count) < abs($1.count - seg.count) }) {
            return w
        }
        // 拼音只差一个音节：土地 → 土豆、王瓜 → 黄瓜
        var bestWord: String? = nil
        var bestDist = 99
        for bucket in [py.count, py.count - 1, py.count + 1] {
            guard bestDist > 1, let list = idx.byLen[bucket] else { continue }
            for (key, w) in list {
                guard abs(w.count - seg.count) <= 1 else { continue }
                let d = editDistance(py, key)
                guard d <= 1, d < bestDist else { continue }
                // 至少共用一个汉字，避免「三十」这类数字被纠成别的词
                if d == 0 || w.contains(where: { seg.contains($0) }) {
                    bestDist = d
                    bestWord = w
                    if d == 0 { break }
                }
            }
            if bestDist == 0 { break }
        }
        return bestWord
    }

    // MARK: - 拼音

    private static var pyCache: [String: String] = [:]

    /// 无声调拼音：「土豆」→ tudou
    static func pinyin(_ s: String) -> String {
        lock.lock()
        if let c = pyCache[s] { lock.unlock(); return c }
        lock.unlock()

        let latin = s.applyingTransform(StringTransform.toLatin, reverse: false) ?? ""
        let plain = latin.applyingTransform(StringTransform.stripDiacritics, reverse: false) ?? latin
        var out = ""
        for ch in plain.lowercased() where ch.isASCII && ch.isLetter { out.append(ch) }

        lock.lock()
        pyCache[s] = out
        lock.unlock()
        return out
    }

    /// 编辑距离：长度差太大直接判不相似
    static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        if abs(x.count - y.count) > 3 { return 9 }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i]
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost))
            }
            prev = cur
        }
        return prev[y.count]
    }
}

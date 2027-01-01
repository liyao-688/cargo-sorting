import Foundation

/// 语音识别结果的后处理：用菜品 / 档口词表纠正同音、近形错字
/// 规则很保守：只改「长度相同、只差一个字、首字相同、且不含数字/单位/虚词」的片段，
/// 避免把「一斤」误改成「一捆」这类正常词。
enum TextCorrector {

    private static let stopChars: Set<Character> = Set("一二三四五六七八九十百千两斤筐捆包箱袋盒提扎件托的了吗呢是哪个多少谁家要到齐货这那有还都请查说我你他她它和再给")

    static func corrected(_ text: String, vocab: [String]) -> String {
        guard !text.isEmpty else { return text }
        let words = Set(vocab.filter { $0.count >= 2 })
        guard !words.isEmpty else { return text }
        var byLen: [Int: [String]] = [:]
        for w in words { byLen[w.count, default: []].append(w) }

        var out = ""
        var run = ""
        for ch in text {
            if isWordChar(ch) {
                run.append(ch)
            } else {
                out += correctRun(Array(run), words: words, byLen: byLen)
                run = ""
                out.append(ch)
            }
        }
        out += correctRun(Array(run), words: words, byLen: byLen)
        return out
    }

    private static func correctRun(_ chars: [Character], words: Set<String>, byLen: [Int: [String]]) -> String {
        if chars.count < 2 { return String(chars) }
        var out = ""
        var i = 0
        while i < chars.count {
            let maxLen = min(6, chars.count - i)
            var done = false
            // 1) 先找完全命中的词（最长优先），命中就原样保留
            var len = maxLen
            while len >= 2 {
                let seg = String(chars[i..<(i + len)])
                if words.contains(seg) {
                    out += seg
                    i += len
                    done = true
                    break
                }
                len -= 1
            }
            if done { continue }
            // 2) 再尝试纠正一个错字
            len = maxLen
            while len >= 2 {
                let seg = String(chars[i..<(i + len)])
                if !seg.contains(where: { stopChars.contains($0) }),
                   let fix = bestMatch(seg, candidates: byLen[len] ?? []) {
                    out += fix
                    i += len
                    done = true
                    break
                }
                len -= 1
            }
            if done { continue }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func bestMatch(_ seg: String, candidates: [String]) -> String? {
        guard let first = seg.first else { return nil }
        let segDigits = seg.filter { $0.isNumber }
        for w in candidates {
            guard editDistance(seg, w) == 1 else { continue }
            // 首字相同：只改了一个字的同音/近形错
            if w.first == first { return w }
            // 带编号的档口名（冰2 / 举3）：「病2」这种错在首字的也纠正，只要数字一样
            if !segDigits.isEmpty && w.filter({ $0.isNumber }) == segDigits { return w }
        }
        return nil
    }

    /// 只算替换/插入/删除，长度差超过 1 直接判为不相似
    static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        if abs(x.count - y.count) > 1 { return 9 }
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

    /// 汉字、数字、字母都算词内字符：这样「病2」「举3」这类带数字的档口名能整体比对
    private static func isWordChar(_ ch: Character) -> Bool {
        if ch.isNumber { return true }
        if ch.isLetter && ch.isASCII { return true }
        guard let v = ch.unicodeScalars.first?.value else { return false }
        return v >= 0x4E00 && v <= 0x9FFF
    }
}

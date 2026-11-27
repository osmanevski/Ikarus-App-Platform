import Foundation

/// Not gövdesi için basit, satır bazlı Markdown blok ayrıştırıcı.
/// Satır içi biçim (kalın, eğik, kod, bağlantı) blok metninde kalır; ekranda
/// `AttributedString(markdown:)` ile çözülür. Amaç tam CommonMark değil:
/// Notion aynasının ürettiği başlık, liste, alıntı, tablo ve kod bloklarını sade göstermek.
public enum MDBlock: Hashable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    /// `indent`: 0 en dış düzey. `marker`: nil → madde imi, değilse "1." gibi sıra.
    case listItem(indent: Int, marker: String?, text: String, checked: Bool?)
    case quote(String)
    /// İlk satır başlık sayılır (ayırıcı satır `|---|` varsa).
    case table(header: [String]?, rows: [[String]])
    case code(String)
    case rule
}

public enum MarkdownBlocks {
    public static func parse(_ source: String) -> [MDBlock] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [MDBlock] = []
        var para: [String] = []
        var quote: [String] = []
        var table: [String] = []
        var code: [String]? = nil

        func flushPara() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] }
        }
        func flushQuote() {
            if !quote.isEmpty { out.append(.quote(quote.joined(separator: "\n"))); quote = [] }
        }
        func flushTable() {
            guard !table.isEmpty else { return }
            let rows = table.map(splitRow)
            if rows.count >= 2, isSeparator(table[1]) {
                out.append(.table(header: rows[0], rows: Array(rows.dropFirst(2))))
            } else {
                out.append(.table(header: nil, rows: rows.filter { !$0.isEmpty }))
            }
            table = []
        }
        func flushAll() { flushPara(); flushQuote(); flushTable() }

        for raw in lines {
            let line = raw.replacingOccurrences(of: "\t", with: "    ")
            let t = line.trimmingCharacters(in: .whitespaces)

            // Kod bloğu
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil }
                else { flushAll(); code = [] }
                continue
            }
            if code != nil { code!.append(raw); continue }

            // Boş satır ya da tek başına kalmış HTML etiketi (<p />, <br>)
            if t.isEmpty || isLoneTag(t) { flushAll(); continue }

            // Tablo satırı
            if t.hasPrefix("|") {
                flushPara(); flushQuote()
                table.append(t)
                continue
            } else { flushTable() }

            // Alıntı
            if t.hasPrefix(">") {
                flushPara()
                var q = String(t.dropFirst())
                if q.hasPrefix(" ") { q.removeFirst() }
                quote.append(q)
                continue
            } else { flushQuote() }

            // Başlık
            if let h = heading(t) { flushPara(); out.append(h); continue }

            // Yatay çizgi
            if isRule(t) { flushPara(); out.append(.rule); continue }

            // Liste maddesi
            if let item = listItem(line) { flushPara(); out.append(item); continue }

            para.append(t)
        }
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        flushAll()
        return out
    }

    static func heading(_ t: String) -> MDBlock? {
        var level = 0
        for ch in t { if ch == "#" { level += 1 } else { break } }
        guard (1...6).contains(level) else { return nil }
        let rest = t.dropFirst(level)
        guard rest.first == " " else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("#") { text.removeLast() }
        return .heading(level: level, text: text.trimmingCharacters(in: .whitespaces))
    }

    static func isRule(_ t: String) -> Bool {
        let s = t.replacingOccurrences(of: " ", with: "")
        guard s.count >= 3, let f = s.first, "-*_".contains(f) else { return false }
        return s.allSatisfy { $0 == f }
    }

    static func listItem(_ line: String) -> MDBlock? {
        let spaces = line.prefix { $0 == " " }.count
        let t = line.dropFirst(spaces)
        let indent = spaces / 2
        var marker: String? = nil
        var text: Substring
        if let f = t.first, "-*+".contains(f), t.dropFirst().first == " " {
            text = t.dropFirst(2)
        } else {
            let digits = t.prefix { $0.isNumber }
            guard !digits.isEmpty, digits.count <= 3 else { return nil }
            let after = t.dropFirst(digits.count)
            guard let p = after.first, p == "." || p == ")", after.dropFirst().first == " " else { return nil }
            marker = "\(digits)."
            text = after.dropFirst(2)
        }
        var checked: Bool? = nil
        if text.hasPrefix("[ ] ") { checked = false; text = text.dropFirst(4) }
        else if text.hasPrefix("[x] ") || text.hasPrefix("[X] ") { checked = true; text = text.dropFirst(4) }
        return .listItem(indent: indent, marker: marker, text: text.trimmingCharacters(in: .whitespaces), checked: checked)
    }

    static func isLoneTag(_ t: String) -> Bool {
        guard t.hasPrefix("<"), t.hasSuffix(">") else { return false }
        return !t.dropFirst().dropLast().contains("<") && !t.dropFirst().dropLast().contains(">")
            && t.range(of: #"^</?[a-zA-Z][a-zA-Z0-9-]*(\s[^<>]*)?/?>$"#, options: .regularExpression) != nil
    }

    static func isSeparator(_ t: String) -> Bool {
        let cells = splitRow(t)
        return !cells.isEmpty && cells.allSatisfy { c in
            !c.isEmpty && c.allSatisfy { "-: ".contains($0) } && c.contains("-")
        }
    }

    /// `| a | b \| c |` → ["a", "b | c"]. Kaçışlı boru hücreyi bölmez.
    public static func splitRow(_ t: String) -> [String] {
        var s = t.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") && !s.hasSuffix("\\|") { s.removeLast() }
        var cells: [String] = []
        var cur = ""
        var escape = false
        for ch in s {
            if escape { cur.append(ch == "|" ? "|" : "\\\(ch)"); escape = false; continue }
            if ch == "\\" { escape = true; continue }
            if ch == "|" { cells.append(cur.trimmingCharacters(in: .whitespaces)); cur = ""; continue }
            cur.append(ch)
        }
        if escape { cur.append("\\") }
        cells.append(cur.trimmingCharacters(in: .whitespaces))
        return cells
    }

    /// Önizleme için düz metin: Markdown işaretleri ve satır sonları atılır.
    public static func plain(_ md: String, limit: Int = 120) -> String {
        let text = parse(md).map { b -> String in
            switch b {
            case .heading(_, let t), .paragraph(let t), .quote(let t), .code(let t): t
            case .listItem(_, _, let t, _): t
            case .table(let h, let rows): ((h.map { [$0] } ?? []) + rows).map { $0.joined(separator: " ") }.joined(separator: " ")
            case .rule: ""
            }
        }.joined(separator: " ")
        let cleaned = text.replacingOccurrences(of: #"[*_`]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return cleaned.count > limit ? String(cleaned.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…" : cleaned
    }
}

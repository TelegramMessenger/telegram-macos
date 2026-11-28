import Foundation

public struct TableCard {
    public static let maxRows = 300
    public static let maxColumns = 6
    public static let maxCell = 160
    public static let folded = 12

    public var title: String
    public var note: String
    public var columns: [String]
    public var rows: [[String]]

    public init(title: String = "", note: String = "", columns: [String] = [], rows: [[String]] = []) {
        self.title = title
        self.note = note
        self.columns = Array(columns.prefix(TableCard.maxColumns))
        self.rows = rows
    }

    public static func cells(_ value: Any?) -> [[String]] {
        guard let list = value as? [Any] else {
            return []
        }
        return list.compactMap { row -> [String]? in
            let values: [Any]
            if let array = row as? [Any] {
                values = array
            } else if let object = row as? [String: Any] {
                values = object.keys.sorted().compactMap { object[$0] }
            } else {
                values = [row]
            }
            let cells = values.prefix(maxColumns).map(text)
            return cells.allSatisfy({ $0.isEmpty }) ? nil : cells
        }
    }

    static func text(_ value: Any) -> String {
        let raw: String
        switch value {
        case let string as String:
            raw = string
        case let number as NSNumber:
            raw = CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "Yes" : "No") : number.stringValue
        case is NSNull:
            raw = ""
        default:
            raw = "\(value)"
        }
        return raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let linkPattern = try! NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)\s]+)\)|https://[^\s<>"]+"#)

    static func link(_ raw: String) -> String? {
        if raw.hasPrefix("tg://user?id="), let id = Int64(raw.dropFirst("tg://user?id=".count)), id > 0 {
            return "https://t.me/@id\(id)"
        }
        if raw.hasPrefix("tg://resolve?domain="), let name = raw.dropFirst("tg://resolve?domain=".count).split(separator: "&").first, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) {
            return "https://t.me/\(name)"
        }
        guard raw.lowercased().hasPrefix("https://"), let url = URL(string: raw), url.host != nil else {
            return nil
        }
        return url.absoluteString
    }

    static func cellHTML(_ text: String) -> String {
        var html = ""
        var left = maxCell
        let append = { (label: String, url: String?) in
            guard left > 0 else {
                return
            }
            let shown = label.count > left ? String(label.prefix(max(left - 1, 0))) + "…" : label
            left -= label.count
            let escaped = escape(shown)
            if let url {
                html += "<span class=\"link\" data-href=\"\(escape(url))\">\(escaped)</span>"
            } else {
                html += escaped
            }
        }
        let nsText = text as NSString
        var position = 0
        for match in linkPattern.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            append(nsText.substring(with: NSRange(location: position, length: match.range.location - position)), nil)
            if match.range(at: 1).location != NSNotFound {
                let label = nsText.substring(with: match.range(at: 1))
                append(label, link(nsText.substring(with: match.range(at: 2))))
            } else {
                let url = nsText.substring(with: match.range).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)"))
                append(nsText.substring(with: match.range), link(url))
            }
            position = match.range.location + match.range.length
        }
        append(nsText.substring(from: position), nil)
        return html
    }

    var width: Int {
        return max(columns.count, rows.map(\.count).max() ?? 0, 1)
    }

    func numeric(_ column: Int) -> Bool {
        let values = rows.compactMap { column < $0.count ? $0[column] : nil }.filter { !$0.isEmpty }
        return !values.isEmpty && values.allSatisfy { Double($0.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "%", with: "")) != nil }
    }

    public var html: String {
        let width = self.width
        let numbers = (0..<width).map(numeric)
        let align = { (column: Int) -> String in numbers[column] ? " class=\"num\"" : "" }
        var header = ""
        if columns.contains(where: { !$0.isEmpty }) {
            header = "<tr>" + (0..<width).map { "<th\(align($0))>\(escape(column($0)))</th>" }.joined() + "</tr>"
        }
        let budget = GuestWidgets.maxHTMLBytes - TableCard.page.utf8.count - header.utf8.count - title.utf8.count - note.utf8.count - 1_000
        var body = ""
        var shown = 0
        for row in rows.prefix(TableCard.maxRows) {
            let line = "<tr\(shown >= TableCard.folded ? " class=\"more\"" : "")>" + (0..<width).map { "<td\(align($0))>\(TableCard.cellHTML($0 < row.count ? row[$0] : ""))</td>" }.joined() + "</tr>"
            guard body.utf8.count + line.utf8.count <= budget else {
                break
            }
            body += line
            shown += 1
        }
        let hidden = rows.count - shown
        var head = "<div class=\"title\">\(escape(title.isEmpty ? "\(rows.count) items" : title))</div>"
        if !note.isEmpty {
            head += "<div class=\"note\">\(escape(note))</div>"
        }
        var foot = ""
        if shown > TableCard.folded {
            foot += "<button id=\"all\">Show all \(shown)</button>"
        }
        if hidden > 0 {
            foot += "<div class=\"note\">\(hidden) more not shown</div>"
        }
        return TableCard.page.replacingOccurrences(of: "{{HEAD}}", with: head).replacingOccurrences(of: "{{ROWS}}", with: header + body).replacingOccurrences(of: "{{FOOT}}", with: foot)
    }

    private func column(_ index: Int) -> String {
        return index < columns.count ? TableCard.text(columns[index]) : ""
    }

    private func escape(_ value: String) -> String {
        return TableCard.escape(value)
    }

    private static func escape(_ value: String) -> String {
        return value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static let page = """
    <!doctype html><html><head><meta charset="utf-8"><style>
    :root{--text:#0f1419;--hint:#8a8f98;--accent:#3390ec;--link:#3390ec;--soft:rgba(51,144,236,.12);--line:rgba(127,127,127,.18);--card:rgba(127,127,127,.08)}
    *{box-sizing:border-box;margin:0}
    body{font:14px/1.4 -apple-system,system-ui,sans-serif;color:var(--text);background:transparent;padding:2px;-webkit-font-smoothing:antialiased}
    .card{border-radius:16px;padding:12px;display:flex;flex-direction:column;gap:8px;background:var(--card)}
    .title{font-weight:650;font-size:15px;letter-spacing:-.01em}
    .note{color:var(--hint);font-size:12.5px}
    table{width:100%;border-collapse:collapse;table-layout:auto}
    th{color:var(--hint);font-size:12px;font-weight:550;text-align:left;padding:4px 6px}
    td{padding:6px;border-top:1px solid var(--line);border-bottom:0;word-break:break-word;user-select:text}
    tr:first-child td{border-top:0}
    td:first-child,th:first-child{padding-left:0}
    td:last-child,th:last-child{padding-right:0}
    th{border-bottom:0}
    .link{color:var(--link);cursor:pointer}
    .num{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}
    .folded tr.more{display:none}
    button{border:0;border-radius:11px;padding:9px 12px;font:600 13.5px -apple-system,system-ui,sans-serif;min-height:0;color:var(--accent);background:var(--soft);cursor:pointer}
    button:active{transform:scale(.97)}
    </style></head><body><div class="card">{{HEAD}}<table class="folded" id="t">{{ROWS}}</table>{{FOOT}}</div>
    <script>
    var w=window.TelegramWidget;
    function theme(){var p=(w&&w.themeParams)||{},s=document.documentElement.style;
    if(p.text_color)s.setProperty('--text',p.text_color);if(p.hint_color)s.setProperty('--hint',p.hint_color);
    if(p.secondary_bg_color)s.setProperty('--card',p.secondary_bg_color);if(p.link_color)s.setProperty('--link',p.link_color);
    if(p.section_separator_color)s.setProperty('--line',p.section_separator_color);
    if(/^#[0-9a-f]{6}$/i.test(p.button_color||'')){s.setProperty('--accent',p.button_color);s.setProperty('--soft',p.button_color+'1f');}}
    theme();if(w&&w.onEvent)w.onEvent('themeChanged',theme);
    var b=document.getElementById('all'),t=document.getElementById('t');
    var links=document.querySelectorAll('[data-href]');
    for(var i=0;i<links.length;i++)links[i].addEventListener('click',function(e){var u=e.currentTarget.getAttribute('data-href');if(!w||!u)return;
    var h=u.split('/')[2]||'';if(h=='t.me'||h=='telegram.me'||h=='telegram.dog')w.openTelegramLink(u);else w.openLink(u);});
    if(b)b.addEventListener('click',function(){if(w&&w.HapticFeedback)w.HapticFeedback.impactOccurred('light');t.classList.remove('folded');b.remove();});
    </script></body></html>
    """
}

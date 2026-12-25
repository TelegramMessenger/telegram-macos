struct SvgTree {
    typealias Declaration = (name: SvgText, value: SvgText)

    struct Element {
        let name: SvgText
        let attributes: [Declaration]
        let parent: Int?
        private(set) var text: SvgText?
        private(set) var isShape = false, isDrawn = false, isConditional = false, isPicture = false, hasBlend = false
        private(set) var cost = 0
        fileprivate(set) var children: [Int] = []

        init(_ name: SvgText, _ attributes: [Declaration], parent: Int?) {
            (self.name, self.attributes, self.parent) = (name, attributes, parent)
            isShape = isNamed("path", "rect", "circle", "ellipse", "line", "polyline", "polygon")
            isPicture = isNamed("image")
            isDrawn = isShape || isPicture || isNamed("g", "use", "svg", "a", "switch", "text")
            isConditional = self["requiredExtensions"] != nil || self["systemLanguage"] != nil
            let isPicture = isPicture, style = self["style"] ?? []
            hasBlend = style.contains("mix-blend-mode")
            cost = attributes.reduce(SvgTree.cost(name)) { $0 + SvgTree.cost($1.name) + (isPicture && $1.value.starts(with: "data:".utf8) ? 0 : SvgTree.cost($1.value)) } + SvgTree.cost(declarationsIn: style)
        }

        init(text: SvgText, parent: Int?) {
            self.init([], [], parent: parent)
            self.text = text
        }

        subscript(name: String) -> SvgText? { attributes.first { $0.name.elementsEqual(name.utf8) }?.value }
        var link: SvgText? { (self["href"] ?? self["xlink:href"]).flatMap { $0.first == UInt8(ascii: "#") ? $0.dropFirst() : nil } }
        func isNamed(_ names: String...) -> Bool { names.contains { name.elementsEqual($0.utf8) } }
    }

    private struct Rule {
        let name: SvgText?, id: SvgText?, classes: [SvgText]
        let body: SvgText
        let weight: Int, cost: Int, costOfAClass: Int
    }

    private static let mostElements = 1 << 17, mostRules = 1 << 15
    private static let shorthands: Set<SvgText> = [Array("font".utf8)[...], Array("marker".utf8)[...]]
    private static let marks = Set(".#".utf8), relations = Set(">+~:[".utf8)

    private(set) var elements: [Element] = [], hasBlends = false
    private var ids: [SvgText: Int] = [:]
    private var rules: [Rule] = [], rulesOfKey: [SvgText: [Int]] = [:]

    init?(_ bytes: [UInt8]) {
        var open: [Int] = [], sheet: [UInt8] = [], prefix = SvgText(), texts = 0, pieces = 0
        let isRead = SvgMarkup.read(bytes) { event in
            switch event {
            case let .start(name, attributes):
                if elements.isEmpty, let colon = name.firstIndex(of: UInt8(ascii: ":")), colon > name.startIndex { prefix = name[...colon] }
                let isKnown = name.starts(with: prefix) && !name.dropFirst(prefix.count).contains(UInt8(ascii: ":"))
                if let parent = open.last { elements[parent].children.append(elements.count) }
                elements.append(Element(isKnown ? name.dropFirst(prefix.count) : [], attributes.filter { !Self.shorthands.contains($0.name) }.map {
                    ($0.name, ($0.value.contains(UInt8(ascii: "&")) ? SvgMarkup.decoded($0.value)[...] : $0.value).trimmed)
                }, parent: open.last))
                open.append(elements.count - 1)
                if texts > 0 || elements[elements.count - 1].isNamed("text") { texts += 1 }
                if let id = elements[elements.count - 1]["id"], ids[id] == nil { ids[id] = elements.count - 1 }
            case .end:
                open.removeLast()
                texts = max(0, texts - 1)
            case let .text(text, isEscaped):
                if let last = open.last, elements[last].isNamed("style") { sheet += SvgMarkup.decoded(text, isEscaped: isEscaped) }
                if texts > 0, pieces < Self.mostElements, let last = open.last {
                    pieces += 1
                    elements[last].children.append(elements.count)
                    elements.append(Element(text: SvgMarkup.decoded(text, isEscaped: isEscaped)[...], parent: last))
                }
            }
            return elements.count - pieces <= Self.mostElements
        }
        guard isRead, let root = elements.first, root.isNamed("svg") else { return nil }
        hasBlends = sheet[...].contains("mix-blend-mode") || elements.contains(where: \.hasBlend)
        readSheet(Self.withoutComments(sheet))
        guard rules.count <= Self.mostRules else { return nil }
    }

    func element(_ id: SvgText?, named names: String...) -> Int? {
        id.flatMap { ids[$0] }.flatMap { index in names.isEmpty || names.contains { elements[index].isNamed($0) } ? index : nil }
    }

    func declarations(of index: Int, _ allows: (Int) -> Bool) -> [Declaration]? {
        let element = elements[index]
        guard allows(element.cost) else { return nil }
        let classes = rules.isEmpty ? [] : element["class"]?.words ?? [], id = element["id"]
        guard allows(classes.count * 8) else { return nil }
        var result = element.attributes, urgent: [Declaration] = []
        func add(_ body: SvgText) {
            for part in body.split(separator: UInt8(ascii: ";")) {
                guard let colon = part.firstIndex(of: UInt8(ascii: ":")) else { continue }
                let name = part[..<colon].trimmed, value = part[(colon + 1)...]
                if let mark = value.lastIndex(of: UInt8(ascii: "!")) { urgent.append((name, value[..<mark].trimmed)) } else { result.append((name, value.trimmed)) }
            }
        }
        if !rules.isEmpty {
            func key(_ mark: UInt8, _ name: SvgText) -> SvgText { ([mark] + name)[...] }
            let keys: [SvgText] = [key(UInt8(ascii: "*"), []), element.name] + classes.map { key(UInt8(ascii: "."), $0) } + (id.map { [key(UInt8(ascii: "#"), $0)] } ?? [])
            var found = Set<Int>()
            for key in keys {
                for index in rulesOfKey[key] ?? [] {
                    let rule = rules[index]
                    guard allows(rule.cost + rule.costOfAClass * classes.count) else { return nil }
                    if rule.name.map({ $0 == element.name }) ?? true, rule.id.map({ $0 == id }) ?? true, rule.classes.allSatisfy(classes.contains) { found.insert(index) }
                }
            }
            found.sorted { (rules[$0].weight, $0) < (rules[$1].weight, $1) }.forEach { add(rules[$0].body) }
        }
        if let style = element["style"] { add(Self.withoutComments(Array(style))[...]) }
        return result + urgent
    }

    private static func withoutComments(_ text: [UInt8]) -> [UInt8] {
        let open = Array("/*".utf8), close = Array("*/".utf8)
        var result: [UInt8] = [], index = 0
        while index < text.count {
            if text[...].starts(open, at: index) {
                index += 2
                while index < text.count, !text[...].starts(close, at: index) { index += 1 }
                index += 2
            } else {
                result.append(text[index])
                index += 1
            }
        }
        return result
    }

    private mutating func readSheet(_ sheet: [UInt8]) {
        var index = 0
        while let brace = sheet[index...].firstIndex(of: UInt8(ascii: "{")) {
            let head = sheet[index ..< brace].split(separator: UInt8(ascii: ";"), omittingEmptySubsequences: false).last?.trimmed ?? []
            var depth = 1
            index = brace + 1
            while index < sheet.count, depth > 0 {
                if sheet[index] == UInt8(ascii: "{") { depth += 1 }
                if sheet[index] == UInt8(ascii: "}") { depth -= 1 }
                index += 1
            }
            guard head.first != UInt8(ascii: "@") else { continue }
            let body = sheet[(brace + 1) ..< (depth == 0 ? index - 1 : index)], cost = Self.cost(body) + Self.cost(declarationsIn: body)
            for selector in head.split(separator: UInt8(ascii: ",")) where rules.count <= Self.mostRules { add(selector.trimmed, body, cost: cost) }
        }
    }

    private static func cost(_ text: SvgText) -> Int { 4 + text.count / 4 }
    private static func cost(declarationsIn text: SvgText) -> Int { text.reduce(0) { $0 + ($1 == UInt8(ascii: ";") ? 8 : 0) } }

    private mutating func add(_ selector: SvgText, _ body: SvgText, cost: Int) {
        guard !selector.isEmpty, !selector.contains(where: { svgIsSpace($0) || Self.relations.contains($0) }) else { return }
        var name: SvgText?, id: SvgText?, classes: [SvgText] = [], start = selector.startIndex
        while start < selector.endIndex {
            let end = selector[(start + 1)...].firstIndex(where: Self.marks.contains) ?? selector.endIndex
            switch selector[start] {
            case UInt8(ascii: "."): classes.append(selector[(start + 1) ..< end])
            case UInt8(ascii: "#"): id = selector[(start + 1) ..< end]
            case UInt8(ascii: "*"): break
            default: name = selector[start ..< end]
            }
            start = end
        }
        let key = id.map { ([UInt8(ascii: "#")] + $0)[...] } ?? classes.last.map { ([UInt8(ascii: ".")] + $0)[...] } ?? name ?? [UInt8(ascii: "*")]
        rulesOfKey[key, default: []].append(rules.count)
        rules.append(Rule(name: name, id: id, classes: classes, body: body, weight: (id == nil ? 0 : 1 << 40) + classes.count << 8 + (name == nil ? 0 : 1),
                          cost: cost + Self.cost(name ?? []) + Self.cost(id ?? []), costOfAClass: classes.reduce(0) { $0 + Self.cost($1) }))
    }
}

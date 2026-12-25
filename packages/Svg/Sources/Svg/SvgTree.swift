struct SvgTree {
    typealias Declaration = (name: SvgText, value: SvgText)

    struct Element {
        let name: SvgText
        let attributes: [Declaration]
        let parent: Int?
        let id: SvgText?
        let style: SvgText?
        private(set) var text: SvgText?
        private(set) var isShape = false, isDrawn = false, isConditional = false
        private(set) var cost = 0
        fileprivate(set) var children: [Int] = []

        init(_ name: SvgText, _ attributes: [Declaration], parent: Int?, id: SvgText?, style: SvgText?, isConditional: Bool, cost: Int) {
            (self.name, self.attributes, self.parent, self.id, self.style, self.isConditional, self.cost) = (name, attributes, parent, id, style, isConditional, cost)
            isShape = Self.isShapeName(name)
            isDrawn = isShape || Self.isDrawnContainer(name)
        }

        init(text: SvgText, parent: Int?) {
            (name, attributes, self.parent, id, style, self.text, cost) = ([], [], parent, nil, nil, text, SvgTree.cost([]))
        }

        subscript(name: String) -> SvgText? { attributes.first { $0.name.equals(name) }?.value }
        var link: SvgText? { (self["href"] ?? self["xlink:href"]).flatMap { $0.first == UInt8(ascii: "#") ? $0.dropFirst() : nil } }
        func isNamed(_ target: String) -> Bool { name.equals(target) }
        func isNamed(_ a: String, _ b: String) -> Bool { name.equals(a) || name.equals(b) }
        func isNamed(_ a: String, _ b: String, _ c: String) -> Bool { name.equals(a) || name.equals(b) || name.equals(c) }
        var isContainer: Bool {
            switch name.count {
            case 1: name.first == UInt8(ascii: "g") || name.first == UInt8(ascii: "a")
            case 3: name.equals("svg")
            case 4: name.equals("mask")
            case 6: name.equals("symbol") || name.equals("switch") || name.equals("marker")
            case 8: name.equals("clipPath")
            default: false
            }
        }
        var isMarkerShape: Bool {
            switch name.count {
            case 4: name.equals("path") || name.equals("line")
            case 7: name.equals("polygon")
            case 8: name.equals("polyline")
            default: false
            }
        }

        private static func isShapeName(_ name: SvgText) -> Bool {
            switch name.count {
            case 4: name.equals("path") || name.equals("rect") || name.equals("line")
            case 6: name.equals("circle")
            case 7: name.equals("ellipse") || name.equals("polygon")
            case 8: name.equals("polyline")
            default: false
            }
        }

        private static func isDrawnContainer(_ name: SvgText) -> Bool {
            switch name.count {
            case 1: name.first == UInt8(ascii: "g") || name.first == UInt8(ascii: "a")
            case 3: name.equals("use") || name.equals("svg")
            case 4: name.equals("text")
            case 6: name.equals("switch")
            default: false
            }
        }
    }

    private struct Rule {
        let name: SvgText?, id: SvgText?, classes: [SvgText]
        let body: SvgText
        let weight: Int, cost: Int, costOfAClass: Int
    }

    private static let mostElements = 1 << 17, mostRules = 1 << 15
    private static let marks = Set(".#".utf8), relations = Set(">+~:[".utf8)

    private(set) var elements: [Element] = []
    private var ids: [SvgText: Int] = [:]
    private var rules: [Rule] = [], rulesOfKey: [SvgText: [Int]] = [:]

    init?(_ bytes: [UInt8]) {
        var open: [Int] = [], sheet: [UInt8] = [], prefix = SvgText(), texts = 0, pieces = 0
        elements.reserveCapacity(max(8, bytes.count / 96))
        let isRead = SvgMarkup.read(bytes) { event in
            switch event {
            case let .start(nameRange, attributes):
                let name = bytes[nameRange]
                if elements.isEmpty { prefix = name.dropLast(3) }
                let localName: SvgText
                if prefix.isEmpty {
                    localName = name.contains(UInt8(ascii: ":")) ? [] : name
                } else {
                    let isKnown = name.starts(with: prefix) && !name.dropFirst(prefix.count).contains(UInt8(ascii: ":"))
                    localName = isKnown ? name.dropFirst(prefix.count) : []
                }
                if let parent = open.last { elements[parent].children.append(elements.count) }
                var cleaned: [Declaration] = []
                cleaned.reserveCapacity(attributes.count)
                var id: SvgText?, style: SvgText?, isConditional = false, totalCost = Self.cost(localName)
                for attr in attributes {
                    let nr = attr.name
                    if (nr.count == 4 && svgBytesEqual(bytes, nr, "font")) || (nr.count == 6 && svgBytesEqual(bytes, nr, "marker")) { continue }
                    let rawVal = bytes[attr.value]
                    let val = (rawVal.contains(UInt8(ascii: "&")) ? SvgMarkup.decoded(rawVal)[...] : rawVal).trimmed
                    let attrName = bytes[nr]
                    cleaned.append((attrName, val))
                    totalCost &+= Self.cost(attrName) &+ Self.cost(val)
                    if nr.count == 2, svgBytesEqual(bytes, nr, "id") { if id == nil { id = val } }
                    else if nr.count == 5, svgBytesEqual(bytes, nr, "style") { if style == nil { style = val } }
                    else if nr.count == 14, svgBytesEqual(bytes, nr, "systemLanguage") { isConditional = true }
                    else if nr.count == 18, svgBytesEqual(bytes, nr, "requiredExtensions") { isConditional = true }
                }
                if let style { totalCost &+= Self.cost(declarationsIn: style) }
                let index = elements.count
                let element = Element(localName, cleaned, parent: open.last, id: id, style: style, isConditional: isConditional, cost: totalCost)
                elements.append(element)
                open.append(index)
                if texts > 0 || (localName.count == 4 && localName.equals("text")) { texts += 1 }
                if let id, ids[id] == nil { ids[id] = index }
            case .end:
                open.removeLast()
                texts = max(0, texts - 1)
            case let .text(textRange, isEscaped):
                if let last = open.last, elements[last].name.count == 5, elements[last].name.equals("style") { sheet += SvgMarkup.decoded(bytes[textRange], isEscaped: isEscaped) }
                if texts > 0, pieces < Self.mostElements, let last = open.last {
                    pieces += 1
                    elements[last].children.append(elements.count)
                    elements.append(Element(text: SvgMarkup.decoded(bytes[textRange], isEscaped: isEscaped)[...], parent: last))
                }
            }
            return elements.count - pieces <= Self.mostElements
        }
        guard isRead, let root = elements.first, root.isNamed("svg") else { return nil }
        if !sheet.isEmpty { readSheet(Self.withoutComments(sheet)) }
        guard rules.count <= Self.mostRules else { return nil }
    }

    func element(_ id: SvgText?) -> Int? { id.flatMap { ids[$0] } }

    func element(_ id: SvgText?, named target: String) -> Int? {
        id.flatMap { ids[$0] }.flatMap { elements[$0].isNamed(target) ? $0 : nil }
    }

    func element(_ id: SvgText?, named a: String, _ b: String) -> Int? {
        id.flatMap { ids[$0] }.flatMap { elements[$0].isNamed(a, b) ? $0 : nil }
    }

    func declarations(of index: Int, _ allows: (Int) -> Bool) -> [Declaration]? {
        let element = elements[index]
        guard allows(element.cost) else { return nil }
        if rules.isEmpty, element.style == nil { return element.attributes }
        let classes = rules.isEmpty ? [] : element["class"]?.words ?? [], id = element.id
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
        if let style = element.style {
            add(style.contains("/*") ? Self.withoutComments(Array(style))[...] : style)
        }
        return urgent.isEmpty ? result : result + urgent
    }

    private static func withoutComments(_ text: [UInt8]) -> [UInt8] {
        guard text[...].contains("/*") else { return text }
        var result: [UInt8] = [], index = 0
        result.reserveCapacity(text.count)
        while index < text.count {
            if text[index] == UInt8(ascii: "/"), index + 1 < text.count, text[index + 1] == UInt8(ascii: "*") {
                index += 2
                while index < text.count, !(text[index] == UInt8(ascii: "*") && index + 1 < text.count && text[index + 1] == UInt8(ascii: "/")) { index += 1 }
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

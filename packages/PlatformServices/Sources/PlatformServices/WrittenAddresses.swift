struct WrittenAddresses {
    private let text: [Unicode.Scalar]
    private var found: [Range<Int>] = []

    static func removed(from text: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var addresses = WrittenAddresses(text: text)
        addresses.find()
        guard let last = addresses.found.last else { return text }
        var result: [Unicode.Scalar] = [], start = 0
        for address in addresses.found {
            result += text[start ..< address.lowerBound]
            result.append(" ")
            start = address.upperBound
        }
        return result + text[last.upperBound...]
    }

    private init(text: [Unicode.Scalar]) { self.text = text }

    private mutating func find() {
        var start = 0
        while start < text.count {
            let end = self.end(from: start, while: isVisible)
            if end > start { find(in: start ..< end) }
            start = end + 1
        }
    }

    private mutating func find(in run: Range<Int>) {
        if run.dropLast().contains(where: { text[$0] == "@" }) { return found.append(run) }
        var place = run.lowerBound
        if ["#", "/", "$"].contains(text[place]) {
            let end = self.end(from: place + 1, while: { isName($0) || $0 == "_" })
            if end > place + 1, !isWord(at: end) {
                found.append(place ..< end)
                place = end
            }
        }
        while place < run.upperBound {
            let end = self.end(from: place, while: { isName($0) || $0 == "-" || $0 == "." || $0 == "+" })
            if findLinkOrDomains(in: place ..< end, of: run) { return }
            place = end + 1
        }
    }

    private mutating func findLinkOrDomains(in part: Range<Int>, of run: Range<Int>) -> Bool {
        let hasScheme = part.upperBound + 3 < run.upperBound && text[part.upperBound ..< part.upperBound + 3].elementsEqual("://".unicodeScalars)
        var place = part.lowerBound, domains = (dot: place, end: place, limit: place)
        while place < part.upperBound {
            var end = place
            if hasScheme, isLetter(text[place]) {
                end = run.upperBound
            } else if text[place] != ".", text[place] != "+", !isWord(at: place - 1) {
                if place >= domains.limit { domains = lastDomain(from: place, to: part.upperBound) }
                if place + 4 < run.upperBound, text[place ..< place + 4].elementsEqual("www.".unicodeScalars) {
                    end = run.upperBound
                } else if place < domains.dot {
                    end = domains.end < run.upperBound && ["/", "?"].contains(text[domains.end]) ? run.upperBound : domains.end
                }
            }
            if end > place { found.append(place ..< end) }
            if end == run.upperBound { return true }
            place = max(end, place + 1)
        }
        return false
    }

    private func lastDomain(from start: Int, to limit: Int) -> (dot: Int, end: Int, limit: Int) {
        var domain = (dot: start, end: start, limit: start), place = start
        while true {
            let dot = end(from: place, while: { isName($0) || $0 == "-" })
            domain.limit = dot
            guard dot > place, dot < limit, text[dot] == "." else { return domain }
            place = dot + 1
            let end = self.end(from: place, while: isLetter)
            if end > place + 1, !isWord(at: end) { (domain.dot, domain.end) = (dot, end) }
        }
    }

    private func end(from start: Int, while isPart: (Unicode.Scalar) -> Bool) -> Int {
        var end = start
        while end < text.count, isPart(text[end]) { end += 1 }
        return end
    }

    private func isWord(at place: Int) -> Bool {
        guard text.indices.contains(place) else { return false }
        let scalar = text[place], properties = scalar.properties
        if scalar.isASCII { return isName(scalar) || scalar == "_" }
        switch properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .connectorPunctuation: return true
        default: return properties.isAlphabetic || scalar.value == 0x200C || scalar.value == 0x200D
        }
    }

    private func isVisible(_ scalar: Unicode.Scalar) -> Bool { scalar.value > 0x20 && scalar.value < 0x7F }
    private func isLetter(_ scalar: Unicode.Scalar) -> Bool { scalar.value >= 0x61 && scalar.value <= 0x7A }
    private func isName(_ scalar: Unicode.Scalar) -> Bool { isLetter(scalar) || scalar.value >= 0x30 && scalar.value <= 0x39 }
}

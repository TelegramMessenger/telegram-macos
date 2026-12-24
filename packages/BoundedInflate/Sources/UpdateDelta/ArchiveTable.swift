struct ArchiveTable {
    enum Tag: String {
        case xar, toc, file, subdoc, name, type, mode, link, data, delete, extract
        case length, offset, size, encoding
        case binaryDelta = "binary-delta"
        case modPermissions = "mod-permissions"
        case extractedChecksum = "extracted-checksum"
        case archivedChecksum = "archived-checksum"
        case majorVersion = "major-version"
        case beforeTree = "before-tree-sha1"
        case afterTree = "after-tree-sha1"
        case ea, acl, flags, ext2, FinderInfo
    }

    struct Malformed: Error {}

    private struct Element {
        var tag: Tag?
        var attributes: Range<Int>
        var content = 0 ..< 0
        var firstChild = -1
        var next = -1
    }

    private static let maximumDepth = 256
    private static let maximumElements = 4_000_000

    private let bytes: [UInt8]
    private var elements: [Element] = []
    private var position = 0

    init(_ bytes: [UInt8]) throws {
        self.bytes = bytes
        try readDocument()
    }

    var root: Int { 0 }

    func tag(of element: Int) -> Tag? { elements[element].tag }

    func children(of element: Int) -> Children { Children(table: self, upcoming: elements[element].firstChild) }

    struct Children: Sequence, IteratorProtocol {
        let table: ArchiveTable
        var upcoming: Int

        mutating func next() -> Int? {
            guard upcoming >= 0 else { return nil }
            defer { upcoming = table.elements[upcoming].next }
            return upcoming
        }
    }

    func text(of element: Int) -> [UInt8] {
        let content = elements[element].content
        var output: [UInt8] = [], index = content.lowerBound
        while index < content.upperBound {
            guard bytes[index] == 0x3C else {
                index = decode(at: index, into: &output)
                continue
            }
            if starts(with: "<![CDATA[", at: index) {
                index += 9
                while !starts(with: "]]>", at: index) { index = copy(at: index, into: &output) }
                index += 3
            } else if starts(with: "<!--", at: index) {
                index = end(of: "-->", from: index + 4)
            } else if bytes[index + 1] == 0x3F {
                index = end(of: "?>", from: index + 2)
            } else {
                var quote: UInt8 = 0
                while quote != 0 || bytes[index] != 0x3E {
                    let byte = bytes[index]
                    if quote == byte { quote = 0 } else if quote == 0, byte == 0x22 || byte == 0x27 { quote = byte }
                    index += 1
                }
                index += 1
            }
        }
        return output
    }

    func trimmedText(of element: Int) -> [UInt8] {
        let text = text(of: element)
        guard let first = text.firstIndex(where: { !Self.isSpace($0) }), let last = text.lastIndex(where: { !Self.isSpace($0) }) else { return [] }
        return Array(text[first ... last])
    }

    func attribute(_ name: String, of element: Int) -> [UInt8]? {
        var index = elements[element].attributes.lowerBound
        let end = elements[element].attributes.upperBound
        while index < end {
            while index < end, Self.isSpace(bytes[index]) { index += 1 }
            let start = index
            while index < end, Self.isName(bytes[index]) { index += 1 }
            guard index > start else { return nil }
            let found = bytes[start ..< index].elementsEqual(name.utf8)
            while bytes[index] != 0x22, bytes[index] != 0x27 { index += 1 }
            let quote = bytes[index]
            index += 1
            var value: [UInt8] = []
            while bytes[index] != quote {
                if Self.isSpace(bytes[index]) {
                    value.append(0x20)
                    index += starts(with: "\r\n", at: index) ? 2 : 1
                } else {
                    index = decode(at: index, into: &value)
                }
            }
            if found { return value }
            index += 1
        }
        return nil
    }

    private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x0A || byte == 0x09 || byte == 0x0D }

    private static func isNameStart(_ byte: UInt8) -> Bool { (0x61 ... 0x7A).contains(byte | 0x20) || byte == 0x5F }

    private static func isName(_ byte: UInt8) -> Bool { isNameStart(byte) || (0x30 ... 0x3A).contains(byte) || byte == 0x2D || byte == 0x2E }

    private func starts(with text: String, at index: Int) -> Bool {
        let text = text.utf8
        return bytes.count - index >= text.count && bytes[index ..< index + text.count].elementsEqual(text)
    }

    private func end(of text: String, from index: Int) -> Int {
        var index = index
        while !starts(with: text, at: index) { index += 1 }
        return index + text.utf8.count
    }

    private func copy(at index: Int, into output: inout [UInt8]) -> Int {
        guard bytes[index] == 0x0D else {
            output.append(bytes[index])
            return index + 1
        }
        output.append(0x0A)
        return index + (starts(with: "\r\n", at: index) ? 2 : 1)
    }

    private func decode(at index: Int, into output: inout [UInt8]) -> Int {
        guard bytes[index] == 0x26 else { return copy(at: index, into: &output) }
        guard let (scalar, end) = reference(at: index) else { return bytes.count }
        output.append(contentsOf: UTF8.encode(scalar) ?? .init())
        return end
    }

    private func reference(at index: Int) -> (Unicode.Scalar, Int)? {
        var end = index + 1
        while end < bytes.count, end - index <= 16, bytes[end] != 0x3B { end += 1 }
        guard end < bytes.count, bytes[end] == 0x3B else { return nil }
        let name = String(decoding: bytes[index + 1 ..< end], as: UTF8.self)
        let scalar: Unicode.Scalar?
        switch name {
        case "lt": scalar = "<"
        case "gt": scalar = ">"
        case "amp": scalar = "&"
        case "quot": scalar = "\""
        case "apos": scalar = "'"
        default:
            let isHexadecimal = name.hasPrefix("#x"), digits = name.dropFirst(isHexadecimal ? 2 : 1)
            guard name.hasPrefix("#"), let first = digits.first, first != "+", first != "-", let value = UInt32(digits, radix: isHexadecimal ? 16 : 10) else { return nil }
            scalar = Unicode.Scalar(value)
        }
        guard let scalar, Self.isAllowed(scalar.value) else { return nil }
        return (scalar, end + 1)
    }

    private static func isAllowed(_ value: UInt32) -> Bool {
        value >= 0x20 ? !(0xD800 ... 0xDFFF).contains(value) && value != 0xFFFE && value != 0xFFFF && value <= 0x10FFFF : value == 0x09 || value == 0x0A || value == 0x0D
    }

    private mutating func readDocument() throws {
        try checkCharacters()
        if starts(with: "\u{FEFF}", at: 0) { position = 3 }
        if starts(with: "<?xml", at: position), position + 5 < bytes.count, Self.isSpace(bytes[position + 5]) { try readDeclaration() }
        var path: [(element: Int, lastChild: Int, name: Range<Int>)] = []
        var isFinished = false
        while position < bytes.count {
            guard bytes[position] == 0x3C else {
                if path.isEmpty {
                    guard Self.isSpace(bytes[position]) else { throw Malformed() }
                    position += 1
                } else {
                    try skipText()
                }
                continue
            }
            if starts(with: "<!--", at: position) {
                try skip(4, to: "--")
                guard position < bytes.count, bytes[position] == 0x3E else { throw Malformed() }
                position += 1
            } else if starts(with: "<?", at: position) {
                position += 2
                let target = try readName()
                guard String(decoding: bytes[target], as: UTF8.self).lowercased() != "xml" else { throw Malformed() }
                guard position < bytes.count, Self.isSpace(bytes[position]) || starts(with: "?>", at: position) else { throw Malformed() }
                try skip(0, to: "?>")
            } else if starts(with: "<![CDATA[", at: position) {
                guard !path.isEmpty else { throw Malformed() }
                try skip(9, to: "]]>")
            } else if starts(with: "</", at: position) {
                let content = position
                position += 2
                let name = try readName()
                skipSpaces()
                guard let open = path.popLast(), bytes[open.name].elementsEqual(bytes[name]), try readByte() == 0x3E else { throw Malformed() }
                elements[open.element].content = elements[open.element].content.lowerBound ..< content
                isFinished = path.isEmpty
            } else {
                guard !isFinished, elements.count < Self.maximumElements, path.count < Self.maximumDepth else { throw Malformed() }
                position += 1
                let name = try readName()
                guard !bytes[name].contains(0x3A) else { throw Malformed() }
                let (attributes, _) = try readAttributes()
                let isEmpty = position < bytes.count && bytes[position] == 0x2F
                if isEmpty { position += 1 }
                guard try readByte() == 0x3E else { throw Malformed() }
                let element = elements.count
                elements.append(Element(tag: Tag(rawValue: String(decoding: bytes[name], as: UTF8.self)), attributes: attributes, content: position ..< position))
                if let parent = path.last {
                    if parent.lastChild < 0 { elements[parent.element].firstChild = element } else { elements[parent.lastChild].next = element }
                    path[path.count - 1].lastChild = element
                }
                if isEmpty { isFinished = path.isEmpty } else { path.append((element, -1, name)) }
            }
        }
        guard isFinished else { throw Malformed() }
    }

    private mutating func readDeclaration() throws {
        let start = position + 5
        position = start
        let (attributes, names) = try readAttributes()
        guard starts(with: "?>", at: position) else { throw Malformed() }
        var allowed = ["version", "encoding", "standalone"][...]
        for name in names {
            guard let index = allowed.firstIndex(where: { bytes[name].elementsEqual($0.utf8) }) else { throw Malformed() }
            allowed = allowed[(index + 1)...]
        }
        elements = [Element(tag: nil, attributes: attributes)]
        defer { elements = [] }
        guard let version = attribute("version", of: 0), version.starts(with: "1.".utf8), version.count > 2, version.dropFirst(2).allSatisfy({ (0x30 ... 0x39).contains($0) }) else { throw Malformed() }
        if let standalone = attribute("standalone", of: 0), !standalone.elementsEqual("yes".utf8), !standalone.elementsEqual("no".utf8) { throw Malformed() }
        if let encoding = attribute("encoding", of: 0) {
            let name = String(decoding: encoding, as: UTF8.self).uppercased()
            guard name == "UTF-8" || name == "US-ASCII" || name == "ASCII" else { throw Malformed() }
        }
        position += 2
    }

    private mutating func readAttributes() throws -> (Range<Int>, [Range<Int>]) {
        let start = position
        var names: [Range<Int>] = []
        while true {
            let before = position
            skipSpaces()
            guard position < bytes.count else { throw Malformed() }
            guard Self.isNameStart(bytes[position]) else { return (start ..< position, names) }
            guard position > before else { throw Malformed() }
            let name = try readName()
            guard names.count < 64, !names.contains(where: { bytes[$0].elementsEqual(bytes[name]) }) else { throw Malformed() }
            names.append(name)
            skipSpaces()
            guard try readByte() == 0x3D else { throw Malformed() }
            skipSpaces()
            let quote = try readByte()
            guard quote == 0x22 || quote == 0x27 else { throw Malformed() }
            while position < bytes.count, bytes[position] != quote {
                guard bytes[position] != 0x3C else { throw Malformed() }
                try skipCharacter()
            }
            _ = try readByte()
        }
    }

    private mutating func skipText() throws {
        while position < bytes.count, bytes[position] != 0x3C {
            guard bytes[position] != 0x5D || !starts(with: "]]>", at: position) else { throw Malformed() }
            try skipCharacter()
        }
    }

    private mutating func skipCharacter() throws {
        guard bytes[position] == 0x26 else {
            position += 1
            return
        }
        guard let (_, end) = reference(at: position) else { throw Malformed() }
        position = end
    }

    private mutating func skip(_ count: Int, to end: String) throws {
        position += count
        let first = end.utf8.first
        while position < bytes.count {
            if bytes[position] == first, starts(with: end, at: position) {
                position += end.utf8.count
                return
            }
            position += 1
        }
        throw Malformed()
    }

    private mutating func skipSpaces() {
        while position < bytes.count, Self.isSpace(bytes[position]) { position += 1 }
    }

    private mutating func readByte() throws -> UInt8 {
        guard position < bytes.count else { throw Malformed() }
        defer { position += 1 }
        return bytes[position]
    }

    private mutating func readName() throws -> Range<Int> {
        let start = position
        guard position < bytes.count, Self.isNameStart(bytes[position]) else { throw Malformed() }
        while position < bytes.count, Self.isName(bytes[position]) { position += 1 }
        return start ..< position
    }

    private func checkCharacters() throws {
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte < 0x80 {
                guard Self.isAllowed(UInt32(byte)) else { throw Malformed() }
                index += 1
                continue
            }
            let count = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : 2
            guard (0xC2 ... 0xF4).contains(byte), count <= bytes.count - index else { throw Malformed() }
            var value = UInt32(byte) & (0x7F >> UInt32(count))
            for next in bytes[index + 1 ..< index + count] {
                guard next & 0xC0 == 0x80 else { throw Malformed() }
                value = value << 6 | UInt32(next & 0x3F)
            }
            guard value >= [0, 0, 0x80, 0x800, 0x10000][count], Self.isAllowed(value) else { throw Malformed() }
            index += count
        }
    }
}

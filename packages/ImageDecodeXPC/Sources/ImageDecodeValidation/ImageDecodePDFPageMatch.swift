import Foundation

public enum ImageDecodePDFValue<Dictionary, List, Stream, Text> {
    case dictionary(Dictionary)
    case array(List)
    case stream(Stream)
    case name(Text)
    case string(Text)
    case integer(Int)
    case real(Double)
    case boolean(Bool)
    case null
    case missing
    case unreadable
}

public protocol ImageDecodePDFReader {
    associatedtype Dictionary
    associatedtype List
    associatedtype Stream
    associatedtype Text
    associatedtype Content
    typealias Value = ImageDecodePDFValue<Dictionary, List, Stream, Text>

    func identity(_ dictionary: Dictionary) -> UInt
    func identity(_ stream: Stream) -> UInt
    func count(_ dictionary: Dictionary) -> Int
    func count(_ list: List) -> Int
    func forEach(_ dictionary: Dictionary, _ body: (String, Value?) -> Void)
    func value(_ dictionary: Dictionary, _ key: String) -> Value?
    func value(_ list: List, _ index: Int) -> Value?
    func integer(_ dictionary: Dictionary, _ key: String) -> Int?
    func bytes(_ text: Text) -> Data?
    func dictionary(_ stream: Stream) -> Dictionary?
    func rawContent(_ stream: Stream) -> (content: Content, count: Int)?
    func imageContent(_ stream: Stream) -> Data?
    func measure(_ content: Content, offset: Int, limit: Int) -> (length: Int, consumed: Int, complete: Bool)
}

public final class ImageDecodePDFPageMatch<Reader: ImageDecodePDFReader> {
    public static var maximumObjects: Int { 16384 }
    public static var maximumDepth: Int { 64 }

    private let reader: Reader
    private var remainingStreamBytes: Int
    private var identities: [UInt: UInt] = [:]
    private var reverseIdentities: [UInt: UInt] = [:]
    private var streams: [UInt: Reader.Content] = [:]
    private var objects = 0
    private var remainingTextBytes = 4 * 1024 * 1024
    private var valid = true

    public init(reader: Reader, inputBytes: Int) {
        self.reader = reader
        remainingStreamBytes = inputBytes
    }

    public func streams(page: Reader.Dictionary, other: Reader.Dictionary) -> [UInt: Reader.Content]? {
        guard pair(page, other, depth: 0, skipParent: true) else { return nil }
        var ancestor = page
        var otherAncestor = other
        var inherited = Set<UInt>()
        while inherited.insert(reader.identity(ancestor)).inserted {
            guard inherited.count <= Self.maximumDepth else { return nil }
            if let resources = dictionary(ancestor, "Resources") {
                guard let otherResources = dictionary(otherAncestor, "Resources"), pair(resources, otherResources, depth: 0) else { return nil }
                break
            }
            guard let parent = dictionary(ancestor, "Parent") else { break }
            guard let otherParent = dictionary(otherAncestor, "Parent") else { return nil }
            ancestor = parent
            otherAncestor = otherParent
        }
        return valid ? streams : nil
    }

    private func dictionary(_ dictionary: Reader.Dictionary, _ key: String) -> Reader.Dictionary? {
        guard case let .dictionary(value)? = reader.value(dictionary, key) else { return nil }
        return value
    }

    private func pairIdentity(_ original: UInt, _ other: UInt) -> Bool? {
        if let existing = identities[original] { return existing == other ? true : nil }
        guard reverseIdentities[other] == nil else { return nil }
        identities[original] = other
        reverseIdentities[other] = original
        return false
    }

    private func pair(_ dictionary: Reader.Dictionary, _ other: Reader.Dictionary, depth: Int, skipParent: Bool = false, stream: Bool = false) -> Bool {
        guard depth <= Self.maximumDepth, let visited = pairIdentity(reader.identity(dictionary), reader.identity(other)) else { return false }
        if visited { return true }
        let count = reader.count(dictionary)
        guard count == reader.count(other), count <= Self.maximumObjects - objects else { return false }
        reader.forEach(dictionary) { key, value in
            guard valid, !(skipParent && key == "Parent") else { return }
            let hidden = stream && key == "Filter" ? reader.value(other, ImageDecodePDFStreamScan.hiddenFilter) : nil
            valid = pair(value, hidden ?? reader.value(other, key), depth: depth + 1)
        }
        return valid
    }

    private func pair(_ value: Reader.Value?, _ other: Reader.Value?, depth: Int) -> Bool {
        objects += 1
        guard depth <= Self.maximumDepth, objects <= Self.maximumObjects, let value = value, let other = other else { return false }
        switch (value, other) {
        case let (.dictionary(dictionary), .dictionary(otherDictionary)):
            return pair(dictionary, otherDictionary, depth: depth)
        case let (.array(list), .array(otherList)):
            let count = reader.count(list)
            guard count == reader.count(otherList), count <= Self.maximumObjects - objects else { return false }
            return (0 ..< count).allSatisfy { pair(reader.value(list, $0), reader.value(otherList, $0), depth: depth + 1) }
        case let (.stream(stream), .stream(otherStream)):
            return pair(stream, otherStream, depth: depth)
        case let (.name(text), .name(otherText)), let (.string(text), .string(otherText)):
            guard let bytes = reader.bytes(text), bytes.count <= remainingTextBytes else { return false }
            remainingTextBytes -= bytes.count
            return bytes == reader.bytes(otherText)
        case let (.integer(number), .integer(otherNumber)):
            return number == otherNumber
        case let (.real(number), .real(otherNumber)):
            return number == otherNumber
        case let (.boolean(flag), .boolean(otherFlag)):
            return flag == otherFlag
        case (.null, .null):
            return true
        default:
            return false
        }
    }

    private func pair(_ stream: Reader.Stream, _ other: Reader.Stream, depth: Int) -> Bool {
        guard let dictionary = reader.dictionary(stream), let otherDictionary = reader.dictionary(other),
              let visited = pairIdentity(reader.identity(stream), reader.identity(other)) else { return false }
        if visited { return true }
        guard pair(dictionary, otherDictionary, depth: depth + 1, stream: true) else { return false }
        if reader.value(otherDictionary, "Filter") != nil || reader.value(otherDictionary, "F") != nil { return true }
        guard let raw = reader.rawContent(other), raw.count <= remainingStreamBytes else { return false }
        remainingStreamBytes -= raw.count
        if reader.integer(dictionary, "Length") == raw.count {
            streams[reader.identity(stream)] = raw.content
        }
        return true
    }
}

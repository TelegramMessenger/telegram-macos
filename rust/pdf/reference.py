SWIFT = r'''import Foundation

struct Record {
    var bytes = Data()
    mutating func int(_ n: Int) {
        for i in 0..<8 { bytes.append(UInt8(truncatingIfNeeded: n >> (i * 8))) }
    }
    mutating func number(_ n: Double) { int(Int(truncatingIfNeeded: n.bitPattern)) }
    mutating func data<C: Collection>(_ b: C) where C.Element == UInt8 { int(b.count); bytes.append(contentsOf: b) }
    mutating func text(_ s: String) { data(s.utf8) }
    mutating func dict(_ d: [String: PDFObject]) {
        int(d.count)
        for key in d.keys.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
            text(key)
            object(d[key]!)
        }
    }
    mutating func object(_ value: PDFObject) {
        switch value {
        case .null: bytes.append(0)
        case .bool(let b): bytes.append(b ? 2 : 1)
        case .number(let x): bytes.append(3); number(x)
        case .name(let name): bytes.append(4); text(name)
        case .word(let word): bytes.append(5); text(word)
        case .string(let string): bytes.append(6); data(string)
        case .array(let array): bytes.append(7); int(array.count); for value in array { object(value) }
        case .dictionary(let d): bytes.append(8); dict(d)
        case .reference(let ref): bytes.append(9); int(ref.number); int(ref.generation)
        case .stream(let stream):
            bytes.append(10)
            dict(stream.dictionary)
            int(stream.reference!.number)
            int(stream.reference!.generation)
            data(stream.bytes)
        }
    }
    mutating func names() {
        for table in [PDFNames.windows, PDFNames.mac, PDFNames.symbol, PDFNames.dingbats] {
            for i in 0..<256 { int(table[i].map { Int($0.value) } ?? -1) }
        }
        for i in 0..<256 { text(PDFNames.standardCodes[i] ?? "") }
        for name in PDFNames.standard + PDFNames.macOrder { text(name) }
        for key in PDFNames.scalars.keys.sorted() + ["uni0041.alt","uni0000","u1F607","uniD800","u110000",".notdef","unknown"] {
            text(key)
            let scalar = PDFNames.scalar(for: key)
            int(scalar.map { Int($0.value) } ?? -1)
            text(scalar.flatMap(PDFNames.name) ?? "")
        }
    }
    mutating func run(_ mode: UInt8, _ payload: Data) {
        let input: Data
        if mode == 6 {
            let size = (0..<4).reduce(0) { $0 | (Int(payload[$1]) << (8*$1)) }
            input = payload.subdata(in: 4+size ..< payload.count)
        } else { input = payload }
        if mode == 3 { names(); return }
        if mode == 1 || mode == 2 {
            var lexer = PDFLexer(Array(input), hasReferences: mode == 2)
            while let token = lexer.next() { object(token) }
            int(lexer.at)
            int(lexer.made)
            return
        }
        var looks = 0
        guard let file = PDFFile(input, isCancelled: {
            looks += 1
            return mode == 5 || (mode == 4 && looks >= 20)
        }) else { int(-1); int(looks); return }
        int(file.pages.count)
        int(file.budget.left)
        int(file.budget.data)
        dict(file.trailer)
        for page in file.pages {
            for n in [page.box.left,page.box.bottom,page.box.right,page.box.top,page.unit] { number(n) }
            int(page.turns)
            number((page.turns % 2 == 1 ? page.box.height : page.box.width) * page.unit)
            number((page.turns % 2 == 1 ? page.box.width : page.box.height) * page.unit)
            dict(page.dictionary)
            dict(page.resources)
        }
        for i in 1...12 {
            let value = file.resolve(.reference(PDFReference(number: i, generation: 0)))
            object(value)
            if case let .stream(stream) = value { data(file.plain(stream)) }
        }
        int(file.budget.left)
        int(file.budget.data)
        int(looks)
    }
}
let args = CommandLine.arguments

func locked(_ version: Int, _ revision: Int, _ filter: String) -> Data {
    let padding: [UInt8] = [40,191,78,94,78,117,138,65,100,0,78,86,255,250,1,8,46,46,0,182,208,104,62,128,47,12,169,254,100,83,105,122]
    let owner = Array(UInt8(0)..<32)
    let id = Array("sample".utf8)
    let iv = Array(UInt8(0)..<16)
    func hex(_ b: [UInt8]) -> String { "<" + b.map { String(format: "%02x", $0) }.joined() + ">" }
    var user: [UInt8] = [], key: [UInt8] = [], extra = ""
    if version == 5 {
        key = owner
        user = SHA256Digest.hash(iv.prefix(8).map { $0 }) + iv
        let secret = SHA256Digest.hash(Array(iv.suffix(8)))
        extra = "/UE" + hex(PDFBlockCipher(secret).encrypt(key, vector: Array(repeating: 0, count: 16)))
    } else {
        let len = version == 1 ? 5 : 16
        var seed = padding + owner
        seed += [252,255,255,255]
        seed += id
        if revision >= 4 { seed += [255,255,255,255] }
        var digest = PDFDigest.md5(seed)
        if revision >= 3 { for _ in 0..<50 { digest = PDFDigest.md5(Array(digest.prefix(len))) } }
        key = Array(digest.prefix(len))
        if revision == 2 { user = PDFDigest.rc4(key,padding[...]) }
        else {
            user = PDFDigest.md5(padding+id)
            for i in 0..<UInt8(20) { user = PDFDigest.rc4(key.map { $0 ^ i },user[...]) }
        }
    }
    func secret(_ bytes: [UInt8]) -> [UInt8] {
        if filter == "Identity" { return bytes }
        var derived = key
        if version < 5 {
            var input = key + [4,0,0,7,0]
            if filter == "AESV2" { input += Array("sAlT".utf8) }
            derived = Array(PDFDigest.md5(input).prefix(min(16,key.count+5)))
        }
        if filter == "V2" { return PDFDigest.rc4(derived,bytes[...]) }
        let pad = 16 - bytes.count % 16
        return iv + PDFBlockCipher(derived).encrypt(bytes + Array(repeating: UInt8(pad),count: pad),vector: iv)
    }
    let payload = secret(Array("red stream".utf8))
    let meta = secret(Array("inside".utf8))
    let method = filter == "Identity" ? "Identity" : "Std"
    let enc = "<</Filter/Standard/V \(version)/R \(revision)/P -4/O\(hex(owner))/U\(hex(user))/Length 128/EncryptMetadata false/CF<</Std<</CFM/\(filter)>>>>/StmF/\(method)/StrF/\(method)\(extra)>>"
    var result = Data("%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Kids[3 0 R]>>endobj\n3 0 obj<</Type/Page/Contents 4 7 R>>endobj\n4 7 obj<</Info[<</Name\(hex(meta))>>]/Length \(payload.count)>>stream\n".utf8)
    result += Data(payload)
    result += Data("\nendstream endobj\n5 0 obj<</Type/Metadata/Length 4>>stream\nmeta\nendstream endobj\ntrailer<</Root 1 0 R/Encrypt\(enc)/ID[\(hex(id))]>>\n%%EOF".utf8)
    return result
}
if args.count == 1 {
for (v,r,filter) in [(1,2,"V2"),(2,3,"V2"),(4,4,"V2"),(4,4,"AESV2"),(4,4,"Identity"),(5,5,"AESV3")] {
    print("v\(v)r\(r)\(filter)", locked(v,r,filter).base64EncodedString())
}
} else if args.count == 2 {
    let data = try Data(contentsOf: URL(fileURLWithPath: args[1]))
    let start = DispatchTime.now().uptimeNanoseconds
    guard let file = PDFFile(data, isCancelled: { false }) else { fatalError() }
    print(file.pages.count, file.budget.left, DispatchTime.now().uptimeNanoseconds - start)
} else {
    let input = try Data(contentsOf: URL(fileURLWithPath: args[1]))
    let output = FileHandle(forWritingAtPath: args[2])!
    var at = 0, buffer = Data()
    while at < input.count {
        let mode = input[at]
        let n = (0..<4).reduce(0) { $0 | (Int(input[at+1+$1]) << (8*$1)) }
        at += 5
        var record = Record()
        record.run(mode, input.subdata(in: at ..< at+n))
        at += n
        for i in 0..<4 { buffer.append(UInt8(truncatingIfNeeded: record.bytes.count >> (8*i))) }
        buffer.append(record.bytes)
        if buffer.count >= 1 << 20 { try output.write(contentsOf: buffer); buffer.removeAll(keepingCapacity: true) }
    }
    try output.write(contentsOf: buffer)
}
'''

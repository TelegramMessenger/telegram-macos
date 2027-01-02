import TelegramRust

enum PDFNames {
    private static let loaded: (standard: [String], scalars: [String: Unicode.Scalar], names: [Unicode.Scalar: String], standardCodes: [Int: String], windows: [Int: Unicode.Scalar], mac: [Int: Unicode.Scalar], symbol: [Int: Unicode.Scalar], dingbats: [Int: Unicode.Scalar], macOrder: [String]) = {
        guard let bytes = telegram_pdf_names_tables(0, [], 0).bytes else {
            return ([], [:], [:], [:], [:], [:], [:], [:], [])
        }
        var wire = TelegramRustReader(bytes)
        func encoding() -> [Int: Unicode.Scalar] {
            var map: [Int: Unicode.Scalar] = [:]
            for code in 0 ..< 256 {
                if let raw = wire.u32(), raw != UInt32.max, let scalar = Unicode.Scalar(raw) { map[code] = scalar }
            }
            return map
        }
        let standard = (0 ..< Int(wire.u32() ?? 0)).map { _ in wire.string() ?? "" }
        var scalars: [String: Unicode.Scalar] = [:]
        for _ in 0 ..< Int(wire.u32() ?? 0) {
            if let key = wire.string(), let raw = wire.u32(), let scalar = Unicode.Scalar(raw) { scalars[key] = scalar }
        }
        let names = Dictionary(scalars.map { ($1, $0) }, uniquingKeysWith: min)
        var standardCodes: [Int: String] = [:]
        for code in 0 ..< 256 { if let key = wire.string(), !key.isEmpty { standardCodes[code] = key } }
        let (windows, mac, symbol, dingbats) = (encoding(), encoding(), encoding(), encoding())
        let macOrder = (0 ..< Int(wire.u32() ?? 0)).map { _ in wire.string() ?? "" }
        return (standard, scalars, names, standardCodes, windows, mac, symbol, dingbats, macOrder)
    }()

    static var standard: [String] { loaded.standard }
    static var scalars: [String: Unicode.Scalar] { loaded.scalars }
    static var standardCodes: [Int: String] { loaded.standardCodes }
    static var windows: [Int: Unicode.Scalar] { loaded.windows }
    static var mac: [Int: Unicode.Scalar] { loaded.mac }
    static var symbol: [Int: Unicode.Scalar] { loaded.symbol }
    static var dingbats: [Int: Unicode.Scalar] { loaded.dingbats }
    static var macOrder: [String] { loaded.macOrder }

    static func name(for scalar: Unicode.Scalar) -> String? { loaded.names[scalar] }
    static func placed(_ glyph: Int) -> Unicode.Scalar? { macOrder.indices.contains(glyph) ? scalar(for: macOrder[glyph]) : nil }

    static func scalar(for name: String) -> Unicode.Scalar? {
        if let scalar = scalars[name] { return scalar }
        if let dot = name.firstIndex(of: "."), dot > name.startIndex { return scalar(for: String(name[..<dot])) }
        for (prefix, sizes) in [("uni", 4 ... 4), ("u", 4 ... 6)] where name.hasPrefix(prefix) {
            let digits = name.dropFirst(prefix.count).prefix(prefix == "uni" ? 4 : 6)
            if sizes.contains(digits.count), let value = UInt32(digits, radix: 16) { return Unicode.Scalar(value) }
        }
        return nil
    }
}

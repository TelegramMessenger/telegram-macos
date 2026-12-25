enum DocumentHTMLReference {
    static let longestName = 8
    private static let longestStandardName = 31

    static func scalar(named name: ArraySlice<UInt8>) -> Unicode.Scalar? {
        name.count <= longestName ? named[name.reduce(0) { $0 << 8 | UInt64($1) }] : nil
    }

    static func decode(_ bytes: [UInt8], at position: Int, inAttribute: Bool) -> (value: Unicode.Scalar, end: Int)? {
        guard position + 1 < bytes.count else { return nil }
        if bytes[position + 1] == UInt8(ascii: "#") { return numeric(bytes, from: position + 2) }
        var name: UInt64 = 0
        var cursor = position + 1
        var unterminated: (value: Unicode.Scalar, end: Int)?
        while cursor < bytes.count, cursor <= position + longestName, isAlphanumeric(bytes[cursor]) {
            name = name << 8 | UInt64(bytes[cursor])
            cursor += 1
            guard let value = named[name] else { continue }
            if cursor < bytes.count, bytes[cursor] == UInt8(ascii: ";") { return (value, cursor + 1) }
            if value.value < 0x100, value != "'" { unterminated = (value, cursor) }
        }
        guard let end = unterminated?.end, end < bytes.count else { return unterminated }
        let isUnknownName = bytes[end...].prefix(longestStandardName).first { !isAlphanumeric($0) } == UInt8(ascii: ";")
        let isQueryItem = inAttribute && (bytes[end] == UInt8(ascii: "=") || isAlphanumeric(bytes[end]))
        return isUnknownName || isQueryItem ? nil : unterminated
    }

    private static func numeric(_ bytes: [UInt8], from start: Int) -> (value: Unicode.Scalar, end: Int)? {
        let isHex = start < bytes.count && (bytes[start] == UInt8(ascii: "x") || bytes[start] == UInt8(ascii: "X"))
        let digits = start + (isHex ? 1 : 0)
        var cursor = digits
        var code: UInt32 = 0
        while cursor < bytes.count, let digit = digit(bytes[cursor]), isHex || digit < 10 {
            code = min(code * (isHex ? 16 : 10) + UInt32(digit), 0x110000)
            cursor += 1
        }
        guard cursor > digits else { return nil }
        if cursor < bytes.count, bytes[cursor] == UInt8(ascii: ";") { cursor += 1 }
        if (0x80 ... 0x9f).contains(code) { code = windows1252[Int(code) - 0x80] }
        return (code == 0 ? "\u{fffd}" : Unicode.Scalar(code) ?? "\u{fffd}", cursor)
    }

    private static func digit(_ byte: UInt8) -> Int? {
        byte < 0x80 ? Character(Unicode.Scalar(byte)).hexDigitValue : nil
    }

    private static func isAlphanumeric(_ byte: UInt8) -> Bool {
        (byte | 0x20) &- 0x61 < 26 || byte &- 0x30 < 10
    }

    private static let windows1252: [UInt32] = [
        0x20ac, 0x0081, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021, 0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008d, 0x017d, 0x008f,
        0x0090, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x009d, 0x017e, 0x0178,
    ]

    private static func key<Name: StringProtocol>(_ name: Name) -> UInt64 {
        name.utf8.reduce(0) { $0 << 8 | UInt64($1) }
    }

    private static let named: [UInt64: Unicode.Scalar] = {
        var result: [UInt64: Unicode.Scalar] = [key("AMP"): "&", key("LT"): "<", key("GT"): ">", key("QUOT"): "\"", key("COPY"): "\u{a9}", key("REG"): "\u{ae}"]
        for (offset, name) in latin1.split(whereSeparator: \.isWhitespace).enumerated() {
            result[key(name)] = Unicode.Scalar(UInt8(0xa0 + offset))
        }
        for entry in symbols.split(whereSeparator: \.isWhitespace) {
            let parts = entry.split(separator: ":")
            result[key(parts[0])] = UInt32(parts[1], radix: 16).flatMap(Unicode.Scalar.init)
        }
        return result
    }()

    private static let latin1 = """
        nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute
        micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring
        AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml
        times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil
        egrave eacute ecirc euml igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash
        ugrave uacute ucirc uuml yacute thorn yuml
        """

    private static let symbols = """
        quot:22 amp:26 apos:27 lt:3c gt:3e OElig:152 oelig:153 Scaron:160 scaron:161 Yuml:178 fnof:192 circ:2c6
        tilde:2dc Alpha:391 Beta:392 Gamma:393 Delta:394 Epsilon:395 Zeta:396 Eta:397 Theta:398 Iota:399 Kappa:39a
        Lambda:39b Mu:39c Nu:39d Xi:39e Omicron:39f Pi:3a0 Rho:3a1 Sigma:3a3 Tau:3a4 Upsilon:3a5 Phi:3a6 Chi:3a7
        Psi:3a8 Omega:3a9 alpha:3b1 beta:3b2 gamma:3b3 delta:3b4 epsilon:3b5 zeta:3b6 eta:3b7 theta:3b8 iota:3b9
        kappa:3ba lambda:3bb mu:3bc nu:3bd xi:3be omicron:3bf pi:3c0 rho:3c1 sigmaf:3c2 sigma:3c3 tau:3c4 upsilon:3c5
        phi:3c6 chi:3c7 psi:3c8 omega:3c9 thetasym:3d1 upsih:3d2 piv:3d6 ensp:2002 emsp:2003 thinsp:2009 zwnj:200c
        zwj:200d lrm:200e rlm:200f ndash:2013 mdash:2014 lsquo:2018 rsquo:2019 sbquo:201a ldquo:201c rdquo:201d
        bdquo:201e dagger:2020 Dagger:2021 bull:2022 hellip:2026 permil:2030 prime:2032 Prime:2033 lsaquo:2039
        rsaquo:203a oline:203e frasl:2044 euro:20ac image:2111 weierp:2118 real:211c trade:2122 alefsym:2135 larr:2190
        uarr:2191 rarr:2192 darr:2193 harr:2194 crarr:21b5 lArr:21d0 uArr:21d1 rArr:21d2 dArr:21d3 hArr:21d4
        forall:2200 part:2202 exist:2203 empty:2205 nabla:2207 isin:2208 notin:2209 ni:220b prod:220f sum:2211
        minus:2212 lowast:2217 radic:221a prop:221d infin:221e ang:2220 and:2227 or:2228 cap:2229 cup:222a int:222b
        there4:2234 sim:223c cong:2245 asymp:2248 ne:2260 equiv:2261 le:2264 ge:2265 sub:2282 sup:2283 nsub:2284
        sube:2286 supe:2287 oplus:2295 otimes:2297 perp:22a5 sdot:22c5 lceil:2308 rceil:2309 lfloor:230a rfloor:230b
        loz:25ca spades:2660 clubs:2663 hearts:2665 diams:2666 lang:27e8 rang:27e9
        """
}

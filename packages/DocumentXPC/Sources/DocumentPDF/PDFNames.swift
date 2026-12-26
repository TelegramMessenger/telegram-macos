enum PDFNames {
    static let standard = """
    space exclam quotedbl numbersign dollar percent ampersand quoteright parenleft parenright asterisk plus comma hyphen period slash zero one two three four five six seven eight nine colon semicolon less equal greater question at \
    A B C D E F G H I J K L M N O P Q R S T U V W X Y Z bracketleft backslash bracketright asciicircum underscore quoteleft a b c d e f g h i j k l m n o p q r s t u v w x y z braceleft bar braceright asciitilde \
    exclamdown cent sterling fraction yen florin section currency quotesingle quotedblleft guillemotleft guilsinglleft guilsinglright fi fl endash dagger daggerdbl periodcentered paragraph bullet quotesinglbase quotedblbase quotedblright guillemotright ellipsis perthousand questiondown \
    grave acute circumflex tilde macron breve dotaccent dieresis ring cedilla hungarumlaut ogonek caron emdash AE ordfeminine Lslash Oslash OE ordmasculine ae dotlessi lslash oslash oe germandbls \
    onesuperior logicalnot mu trademark Eth onehalf plusminus Thorn onequarter divide brokenbar degree thorn threequarters twosuperior registered minus eth multiply threesuperior copyright \
    Aacute Acircumflex Adieresis Agrave Aring Atilde Ccedilla Eacute Ecircumflex Edieresis Egrave Iacute Icircumflex Idieresis Igrave Ntilde Oacute Ocircumflex Odieresis Ograve Otilde Scaron Uacute Ucircumflex Udieresis Ugrave Yacute Ydieresis Zcaron \
    aacute acircumflex adieresis agrave aring atilde ccedilla eacute ecircumflex edieresis egrave iacute icircumflex idieresis igrave ntilde oacute ocircumflex odieresis ograve otilde scaron uacute ucircumflex udieresis ugrave yacute ydieresis zcaron
    """.split(separator: " ").map(String.init)

    private static let standardText = " !\"#$%&’()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_‘abcdefghijklmnopqrstuvwxyz{|}~¡¢£⁄¥ƒ§¤'“«‹›ﬁﬂ–†‡·¶•‚„”»…‰¿`´ˆ˜¯˘˙¨˚¸˝˛ˇ—ÆªŁØŒºæıłøœß¹¬µ™Ð½±Þ¼÷¦°þ¾²®−ð×³©ÁÂÄÀÅÃÇÉÊËÈÍÎÏÌÑÓÔÖÒÕŠÚÛÜÙÝŸŽáâäàåãçéêëèíîïìñóôöòõšúûüùýÿž"

    private static let others = """
    notequal ≠ infinity ∞ lessequal ≤ greaterequal ≥ partialdiff ∂ summation ∑ product ∏ pi π integral ∫ Omega Ω radical √ approxequal ≈ Delta ∆ lozenge ◊ Euro € Gbreve Ğ gbreve ğ Idotaccent İ Scedilla Ş scedilla ş Cacute Ć cacute ć Ccaron Č ccaron č dcroat đ Dcroat Đ \
    Abreve Ă abreve ă Aogonek Ą aogonek ą Dcaron Ď dcaron ď Ecaron Ě ecaron ě Eogonek Ę eogonek ę Lacute Ĺ lacute ĺ Lcaron Ľ lcaron ľ Nacute Ń nacute ń Ncaron Ň ncaron ň Ohungarumlaut Ő ohungarumlaut ő Racute Ŕ racute ŕ Rcaron Ř rcaron ř Sacute Ś sacute ś Tcaron Ť tcaron ť \
    Tcommaaccent Ţ tcommaaccent ţ Uhungarumlaut Ű uhungarumlaut ű Uring Ů uring ů Zacute Ź zacute ź Zdotaccent Ż zdotaccent ż Amacron Ā amacron ā Emacron Ē emacron ē Imacron Ī imacron ī Omacron Ō omacron ō Umacron Ū umacron ū \
    Alpha Α Beta Β Gamma Γ Epsilon Ε Zeta Ζ Eta Η Theta Θ Iota Ι Kappa Κ Lambda Λ Mu Μ Nu Ν Xi Ξ Omicron Ο Pi Π Rho Ρ Sigma Σ Tau Τ Upsilon Υ Phi Φ Chi Χ Psi Ψ alpha α beta β gamma γ delta δ epsilon ε epsilon1 ϵ zeta ζ eta η theta θ theta1 ϑ iota ι kappa κ lambda λ nu ν xi ξ \
    omicron ο rho ρ rho1 ϱ sigma σ sigma1 ς tau τ upsilon υ phi φ phi1 ϕ chi χ psi ψ omega ω omega1 ϖ Upsilon1 ϒ universal ∀ existential ∃ suchthat ∋ asteriskmath ∗ congruent ≅ therefore ∴ perpendicular ⊥ similar ∼ minute ′ second ″ club ♣ diamond ♦ heart ♥ spade ♠ \
    arrowboth ↔ arrowleft ← arrowup ↑ arrowright → arrowdown ↓ proportional ∝ equivalence ≡ aleph ℵ Ifraktur ℑ Rfraktur ℜ weierstrass ℘ circlemultiply ⊗ circleplus ⊕ emptyset ∅ intersection ∩ union ∪ propersuperset ⊃ reflexsuperset ⊇ notsubset ⊄ propersubset ⊂ reflexsubset ⊆ element ∈ notelement ∉ \
    angle ∠ gradient ∇ dotmath ⋅ logicaland ∧ logicalor ∨ arrowdblboth ⇔ arrowdblleft ⇐ arrowdblup ⇑ arrowdblright ⇒ arrowdbldown ⇓ angleleft 〈 angleright 〉 ff ﬀ ffi ﬃ ffl ﬄ nbspace \u{A0} sfthyphen \u{AD} dotlessj ȷ afii61352 № checkmark ✓ filledbox ■ H18533 ■ openbullet ◦ apple \u{F8FF} franc ₣
    """.split(separator: " ").map(String.init)

    static let scalars: [String: Unicode.Scalar] = {
        var known = Dictionary(zip(standard, standardText.unicodeScalars), uniquingKeysWith: { first, _ in first })
        for index in stride(from: 0, to: others.count - 1, by: 2) { known[others[index]] = others[index + 1].unicodeScalars.first }
        return known
    }()

    private static let names: [Unicode.Scalar: String] = Dictionary(scalars.map { ($1, $0) }, uniquingKeysWith: min)

    private static let macText = "ÄÅÇÉÑÖÜáàâäãåçéèêëíìîïñóòôöõúùûü†°¢£§•¶ß®©™´¨≠ÆØ∞±≤≥¥µ∂∑∏π∫ªºΩæø¿¡¬√ƒ≈∆«»…\u{A0}ÀÃÕŒœ–—“”‘’÷◊ÿŸ⁄¤‹›ﬁﬂ‡·‚„‰ÂÊÁËÈÍÎÏÌÓÔ\u{F8FF}ÒÚÛÙıˆ˜¯˘˙˚¸˝˛ˇ"
    private static let windowsText = "€•‚ƒ„…†‡ˆ‰Š‹Œ•Ž••‘’“”•–—˜™š›œ•žŸ"
    private static let symbolText = " !∀#∃%&∋()∗+,−./0123456789:;<=>?≅ΑΒΧ∆ΕΦΓΗΙϑΚΛΜΝΟΠΘΡΣΤΥςΩΞΨΖ[∴]⊥_‾αβχδεφγηιϕκλµνοπθρστυϖωξψζ{|}∼"
    private static let symbolRest = "€ϒ′≤⁄∞ƒ♣♦♥♠↔←↑→↓°±″≥×∝∂•÷≠≡≈…⏐⎯↵ℵℑℜ℘⊗⊕∅∩∪⊃⊇⊄⊂⊆∈∉∠∇®©™∏√⋅¬∧∨⇔⇐⇑⇒⇓◊〈®©™∑⎛⎜⎝⎡⎢⎣⎧⎨⎩⎪ 〉∫⌠⎮⌡⎞⎟⎠⎤⎥⎦⎫⎬⎭"

    static let standardCodes: [Int: String] = {
        let parts = [32 ... 126, 161 ... 175, 177 ... 180, 182 ... 189, 191 ... 191, 193 ... 200, 202 ... 203, 205 ... 208, 225 ... 225, 227 ... 227, 232 ... 235, 241 ... 241, 245 ... 245, 248 ... 251]
        return Dictionary(uniqueKeysWithValues: zip(parts.flatMap { $0 }, standard))
    }()

    private static func codes(_ first: String, at start: Int, _ rest: [(Int, String)]) -> [Int: Unicode.Scalar] {
        var codes: [Int: Unicode.Scalar] = [:]
        for (place, text) in [(start, first)] + rest { for (index, scalar) in text.unicodeScalars.enumerated() { codes[place + index] = scalar } }
        return codes
    }

    private static let plain = String(String.UnicodeScalarView((32 ... 126).map { Unicode.Scalar(UInt8($0)) }))
    static let windows = codes(plain, at: 32, [(128, windowsText), (160, String(String.UnicodeScalarView((160 ... 255).map { Unicode.Scalar(UInt8($0)) })))])
    static let mac = codes(plain, at: 32, [(128, macText)])
    static let symbol = codes(symbolText, at: 32, [(160, symbolRest)])

    static let dingbats: [Int: Unicode.Scalar] = {
        var codes: [Int: Unicode.Scalar] = [32: " "]
        func add(_ range: ClosedRange<Int>, _ start: UInt32) { for code in range { codes[code] = Unicode.Scalar(start + UInt32(code - range.lowerBound)) } }
        add(33 ... 126, 0x2701)
        for (code, scalar) in [(0x25, 0x260E), (0x2A, 0x261B), (0x2B, 0x261E), (0x48, 0x2605), (0x6C, 0x25CF), (0x6E, 0x25A0), (0x73, 0x25B2), (0x74, 0x25BC), (0x75, 0x25C6), (0x77, 0x25D7), (0xA8, 0x2663), (0xA9, 0x2666), (0xAA, 0x2665), (0xAB, 0x2660), (0xD5, 0x2192), (0xD6, 0x2194), (0xD7, 0x2195)] as [(Int, UInt32)] { codes[code] = Unicode.Scalar(scalar) }
        add(0xA1 ... 0xA7, 0x2761)
        add(0xAC ... 0xB5, 0x2460)
        add(0xB6 ... 0xD4, 0x2776)
        add(0xD8 ... 0xEF, 0x2798)
        add(0xF1 ... 0xFE, 0x27B1)
        return codes
    }()

    static let macOrder: [String] = {
        let first = (32 ... 255).compactMap { mac[$0] }.map { name(for: $0) ?? "" }
        let rest = "Lslash lslash Scaron scaron Zcaron zcaron brokenbar Eth eth Yacute yacute Thorn thorn minus multiply onesuperior twosuperior threesuperior onehalf onequarter threequarters franc Gbreve gbreve Idotaccent Scedilla scedilla Cacute cacute Ccaron ccaron dcroat"
        return [".notdef", ".null", "nonmarkingreturn"] + first + rest.split(separator: " ").map(String.init)
    }()

    static func name(for scalar: Unicode.Scalar) -> String? { names[scalar] }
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

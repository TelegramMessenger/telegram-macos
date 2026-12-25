public enum NumberPluralizationForm: String {
    case zero, one, two, few, many, other
}

enum PluralRule: String, CaseIterable {
    case one = "af an asa ast az bal bem bez bg brx ce cgg chr ckb da de dv ee el en eo et eu fi fo fur fy gsw ha haw hu ia ie io jgo jmc ka kaj kcg kk kkj kl ks ksb ku ky lb lg lij mas mgo ml mn mr nah nb nd ne nl nn nnh no nr ny nyn om or os pap ps rm rof rwk saq sc sd sdh seh sn so sq ss ssy st sv sw syr ta te teo tig tk tn tr ts ug ur uz ve vo vun wae xh xog yi"
    case oneAndMillions = "ca es it gl lld scn vec"
    case zeroOrOne = "ak am as bh bho bn csw doi fa ff gu guw hi hy kab kn kok ln mg nso pa pcm si tg ti vi wa zu"
    case filipino = "ceb fil tl"
    case oneTwo = "iu naq sat se sma smi smj smn sms"
    case zeroOne = "ksh lag"
    case eastSlavic = "be ru uk"
    case southSlavic = "bs hr sh sr"
    case czech = "cs sk"
    case icelandic = "is mk"
    case romanian = "mo ro"
    case portuguese = "pt", europeanPortuguese = "pt-pt"
    case arabic = "ar ars", breton = "br", french = "fr", irish = "ga", gaelic = "gd", hebrew = "he", latvian = "lv prg", lithuanian = "lt", maltese = "mt"
    case manx = "gv", cornish = "kw", polish = "pl", slovenian = "sl", tachelhit = "shi", tamazight = "tzm", welsh = "cy"

    static let ofLanguage: [UInt32: PluralRule] = Dictionary(uniqueKeysWithValues: allCases.flatMap { rule in
        rule.rawValue.split(separator: " ").map { (languageHash($0), rule) }
    })

    func form(_ n: Int32) -> NumberPluralizationForm {
        let ten = n % 10, hundred = n % 100
        switch self {
        case .one: return n == 1 ? .one : .other
        case .oneAndMillions: return isMillions(n) ? .many : n == 1 ? .one : .other
        case .zeroOrOne: return 0...1 ~= n ? .one : .other
        case .french: return isMillions(n) ? .many : 0...1 ~= n ? .one : .other
        case .portuguese: return isMillions(n) ? .many : -1...1 ~= n ? .one : .other
        case .europeanPortuguese: return isMillions(n) ? .many : n == 1 || n == -1 ? .one : .other
        case .oneTwo: return n == 1 ? .one : n == 2 ? .two : .other
        case .zeroOne: return n == 0 ? .zero : n == 1 ? .one : .other
        case .czech: return n == 1 ? .one : 2...4 ~= n ? .few : .other
        case .icelandic: return ten == 1 && hundred != 11 ? .one : .other
        case .tamazight: return 0...1 ~= n || 11...99 ~= n ? .one : .other
        case .tachelhit: return 0...1 ~= n ? .one : 2...10 ~= n ? .few : .other
        case .slovenian: return hundred == 1 ? .one : hundred == 2 ? .two : 3...4 ~= hundred ? .few : .other
        case .hebrew: return n == 1 ? .one : n == 2 ? .two : n != 0 && ten == 0 ? .many : .other
        case .irish: return n == 1 ? .one : n == 2 ? .two : 3...6 ~= n ? .few : 7...10 ~= n ? .many : .other
        case .romanian: return n == 1 ? .one : n == 0 || 1...19 ~= hundred ? .few : .other
        case .lithuanian:
            if 11...19 ~= hundred { return .other }
            return ten == 1 ? .one : 2...9 ~= ten ? .few : .other
        case .latvian:
            if n >= 0, ten == 0 || 11...19 ~= hundred { return .zero }
            return ten == 1 && hundred != 11 ? .one : .other
        case .eastSlavic, .southSlavic:
            if ten == 1, hundred != 11 { return .one }
            if 2...4 ~= ten, !(12...14 ~= hundred) { return .few }
            return self == .eastSlavic && ten >= 0 ? .many : .other
        case .polish:
            if n == 1 { return .one }
            if 2...4 ~= ten, !(12...14 ~= hundred) { return .few }
            return ten >= 0 ? .many : .other
        case .gaelic:
            switch n {
            case 1, 11: return .one
            case 2, 12: return .two
            case 3...10, 13...19: return .few
            default: return .other
            }
        case .welsh:
            switch n {
            case 0: return .zero
            case 1: return .one
            case 2: return .two
            case 3: return .few
            case 6: return .many
            default: return .other
            }
        case .maltese:
            if n == 1 { return .one }
            if n == 2 { return .two }
            return n == 0 || 3...10 ~= hundred ? .few : 11...19 ~= hundred ? .many : .other
        case .filipino:
            return ten == 4 || ten == 6 || ten == 9 ? .other : .one
        case .cornish:
            switch n {
            case 0: return .zero
            case 1: return .one
            default:
                if hundred == 2 || hundred == 22 || hundred == 42 || hundred == 62 || hundred == 82 { return .two }
                let m = n % 100_000
                if n % 1000 == 0, m >= 1000, m <= 20_000 { return .two }
                if m == 40_000 || m == 60_000 || m == 80_000 { return .two }
                if n != 0, n % 1_000_000 == 100_000 { return .two }
                if hundred == 3 || hundred == 23 || hundred == 43 || hundred == 63 || hundred == 83 { return .few }
                if n != 1, hundred == 1 || hundred == 21 || hundred == 41 || hundred == 61 || hundred == 81 { return .many }
                return .other
            }
        case .manx:
            if ten == 1 { return .one }
            if ten == 2 { return .two }
            return hundred % 20 == 0 ? .few : .other
        case .arabic:
            if 0...2 ~= n { return n == 0 ? .zero : n == 1 ? .one : .two }
            return 3...10 ~= hundred ? .few : 11...99 ~= hundred ? .many : .other
        case .breton:
            if isMillions(n) { return .many }
            if 10...19 ~= hundred || 70...79 ~= hundred || 90...99 ~= hundred { return .other }
            return ten == 1 ? .one : ten == 2 ? .two : 3...4 ~= ten || ten == 9 ? .few : .other
        }
    }

    private func isMillions(_ n: Int32) -> Bool { n != 0 && n % 1_000_000 == 0 }
}

func languageHash<Code: StringProtocol>(_ code: Code) -> UInt32 {
    code.utf8.prefix { $0 != 0 }.reduce(0) { $0 << 8 &+ UInt32(truncatingIfNeeded: Int8(bitPattern: $1)) }
}

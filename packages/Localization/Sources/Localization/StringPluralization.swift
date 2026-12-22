import NumberPluralization
enum PluralizationForm {
    case zero
    case one
    case two
    case few
    case many
    case other
    
    var name: String {
        switch self {
            case .zero:
                return "zero"
            case .one:
                return "one"
            case .two:
                return "two"
            case .few:
                return "few"
            case .many:
                return "many"
            case .other:
                return "other"
        }
    }
}

func languagePluralizationForm(_ lc: UInt32, _ value: Int32) -> PluralizationForm {
    switch numberPluralizationForm(lc, value) {
        case .zero:
            return .zero
        case .one:
            return .one
        case .two:
            return .two
        case .few:
            return .few
        case .many:
            return .many
        case .other:
            return .other
        @unknown default:
            return .one
    }
}

func presentationStringsPluralizationForm(_ lc: UInt32, _ value: Int32) -> PluralizationForm {
    if value == 0 {
        return .zero
    }
    return languagePluralizationForm(lc, value)
}



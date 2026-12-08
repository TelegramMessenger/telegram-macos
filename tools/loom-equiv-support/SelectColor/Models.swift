import Localization

func localizedString(_ key: String) -> String {
    _NSLocalizedString(key)
}

struct PeerNameColor {
    let rawValue: Int32
}

enum PeerColor {
    case preset(PeerNameColor)
}

enum PeerNameColors {
    struct Hue {
        let accessibilityHueKey: String
    }

    struct Colors {
        let main: Hue
        let secondary: Hue?
        let tertiary: Hue?

        init(_ main: String, _ secondary: String? = nil, _ tertiary: String? = nil) {
            func hue(_ name: String) -> Hue { Hue(accessibilityHueKey: "VoiceOver.Color." + name) }
            self.main = hue(main)
            self.secondary = secondary.map(hue)
            self.tertiary = tertiary.map(hue)
        }
    }
}

struct SwatchFixture {
    let palette: [PeerNameColors.Colors]

    func getColor(_ color: PeerColor, _ type: SelectColorType) -> PeerNameColors.Colors {
        switch color {
        case let .preset(value): return palette[Int(value.rawValue)]
        }
    }
}

enum StarGift {
    struct Gift: Equatable {
        struct File: Equatable {
            struct Id: Equatable { let id: Int64 }
            let fileId: Id
        }

        let id: Int64
        let title: String?
        let file: File
    }
}

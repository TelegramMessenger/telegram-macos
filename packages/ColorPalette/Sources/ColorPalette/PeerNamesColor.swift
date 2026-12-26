import Foundation
import Colors
import Strings

public class PeerNameColors: ValueEquatable {
    public enum Subject {
        case background
        case palette
        case stories
    }
    
    public struct Colors: Equatable {
        public let main: PlatformColor
        public let secondary: PlatformColor?
        public let tertiary: PlatformColor?
        
        public init(main: PlatformColor, secondary: PlatformColor?, tertiary: PlatformColor?) {
            self.main = main
            self.secondary = secondary
            self.tertiary = tertiary
        }
        
        public init(main: PlatformColor) {
            self.init(main: main, secondary: nil, tertiary: nil)
        }

        public init?(colors: [PlatformColor]) {
            guard let first = colors.first else { return nil }
            self.init(main: first, secondary: (2...3).contains(colors.count) ? colors[1] : nil,
                      tertiary: colors.count == 3 ? colors[2] : nil)
        }
    }
    
    private static let presets: [Int32: (rgb: UInt32, role: PaletteColor)] = [
        0: (0xcc5049, .groupPeerNameRed),
        1: (0xd67722, .groupPeerNameOrange),
        2: (0x955cdb, .groupPeerNameViolet),
        3: (0x40a920, .groupPeerNameGreen),
        4: (0x309eba, .groupPeerNameCyan),
        5: (0x368ad1, .groupPeerNameLightBlue),
        6: (0xc7508b, .groupPeerNameBlue)
    ]

    public static let defaultSingleColors = presets.mapValues { Colors(main: PlatformColor(rgb: $0.rgb)) }
    public static let groupNameRoles = presets.mapValues { $0.role }
    
    public static var defaultValue: PeerNameColors {
        return PeerNameColors(
            colors: defaultSingleColors,
            darkColors: [:],
            displayOrder: [5, 3, 1, 0, 2, 4, 6],
            profileColors: [:],
            profileDarkColors: [:],
            profilePaletteColors: [:],
            profilePaletteDarkColors: [:],
            profileStoryColors: [:],
            profileStoryDarkColors: [:],
            profileDisplayOrder: [],
            nameColorsChannelMinRequiredBoostLevel: [:],
            nameColorsGroupMinRequiredBoostLevel: [:]
        )
    }
    
    public let colors: [Int32: Colors]
    public let darkColors: [Int32: Colors]
    public let displayOrder: [Int32]
    
    public let profileColors: [Int32: Colors]
    public let profileDarkColors: [Int32: Colors]
    public let profilePaletteColors: [Int32: Colors]
    public let profilePaletteDarkColors: [Int32: Colors]
    public let profileStoryColors: [Int32: Colors]
    public let profileStoryDarkColors: [Int32: Colors]
    public let profileDisplayOrder: [Int32]
    
    public let nameColorsChannelMinRequiredBoostLevel: [Int32: Int32]
    public let nameColorsGroupMinRequiredBoostLevel: [Int32: Int32]
    
    
    public init(
        colors: [Int32: Colors],
        darkColors: [Int32: Colors],
        displayOrder: [Int32],
        profileColors: [Int32: Colors],
        profileDarkColors: [Int32: Colors],
        profilePaletteColors: [Int32: Colors],
        profilePaletteDarkColors: [Int32: Colors],
        profileStoryColors: [Int32: Colors],
        profileStoryDarkColors: [Int32: Colors],
        profileDisplayOrder: [Int32],
        nameColorsChannelMinRequiredBoostLevel: [Int32: Int32],
        nameColorsGroupMinRequiredBoostLevel: [Int32: Int32]
    ) {
        self.colors = colors
        self.darkColors = darkColors
        self.displayOrder = displayOrder
        self.profileColors = profileColors
        self.profileDarkColors = profileDarkColors
        self.profilePaletteColors = profilePaletteColors
        self.profilePaletteDarkColors = profilePaletteDarkColors
        self.profileStoryColors = profileStoryColors
        self.profileStoryDarkColors = profileStoryDarkColors
        self.profileDisplayOrder = profileDisplayOrder
        self.nameColorsChannelMinRequiredBoostLevel = nameColorsChannelMinRequiredBoostLevel
        self.nameColorsGroupMinRequiredBoostLevel = nameColorsGroupMinRequiredBoostLevel
    }
    
    
    public func isValueEqual(to rhs: PeerNameColors) -> Bool {
        colors == rhs.colors && darkColors == rhs.darkColors && displayOrder == rhs.displayOrder
            && profileColors == rhs.profileColors && profileDarkColors == rhs.profileDarkColors
            && profilePaletteColors == rhs.profilePaletteColors && profilePaletteDarkColors == rhs.profilePaletteDarkColors
            && profileStoryColors == rhs.profileStoryColors && profileStoryDarkColors == rhs.profileStoryDarkColors
            && profileDisplayOrder == rhs.profileDisplayOrder && nameColorsChannelMinRequiredBoostLevel == rhs.nameColorsChannelMinRequiredBoostLevel
            && nameColorsGroupMinRequiredBoostLevel == rhs.nameColorsGroupMinRequiredBoostLevel
    }
}

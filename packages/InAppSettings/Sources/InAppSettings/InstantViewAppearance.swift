import Cocoa

import Postbox
import SwiftSignalKit
import IdentifiedEquatable

public enum InstantPageThemeType: Int32 {
    case light = 0
    case dark = 1
    case sepia = 2
    case gray = 3
}

public enum InstantPagePresentationFontSize: Int32 {
    case small = 0
    case standard = 1
    case large = 2
    case xlarge = 3
    case xxlarge = 4
}




public struct IVReadState : Codable, Equatable {
    public let blockId:Int32
    public let blockOffset: Int32
    public init(blockId:Int32, blockOffset: Int32) {
        self.blockId = blockId
        self.blockOffset = blockOffset
    }
}

public struct InstantViewAppearance: Codable, ValueEquatable {
    public let fontSerif: Bool
    public let state:[MediaId: IVReadState]
    public static var defaultSettings: InstantViewAppearance {
        return InstantViewAppearance(fontSerif: false, state: [:])
    }
    
    public init(fontSerif: Bool, state: [MediaId: IVReadState]) {
        self.fontSerif = fontSerif
        self.state = state
    }
    
    
    public func isValueEqual(to rhs: InstantViewAppearance) -> Bool {
    
    
        let lhs = self
        return lhs.fontSerif == rhs.fontSerif && lhs.state == rhs.state
    }
    
    public func withUpdatedFontSerif(_ fontSerif: Bool) -> InstantViewAppearance {
        return InstantViewAppearance(fontSerif: fontSerif, state: self.state)
    }
}

public func updateInstantViewAppearanceSettingsInteractively(postbox: Postbox, _ f: @escaping (InstantViewAppearance) -> InstantViewAppearance) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.instantViewAppearance, { entry in
            let currentSettings: InstantViewAppearance
            if let entry = entry?.get(InstantViewAppearance.self) {
                currentSettings = entry
            } else {
                currentSettings = InstantViewAppearance.defaultSettings
            }
            return PreferencesEntry(f(currentSettings))
        })
    }
}

public func ivAppearance(postbox: Postbox) -> Signal<InstantViewAppearance, NoError> {
    return postbox.preferencesView(keys: [ApplicationSpecificPreferencesKeys.instantViewAppearance]) |> map { preferences in
        return preferences.values[ApplicationSpecificPreferencesKeys.instantViewAppearance]?.get(InstantViewAppearance.self) ?? InstantViewAppearance.defaultSettings
    }
}

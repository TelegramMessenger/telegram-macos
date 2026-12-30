import Foundation
import PlatformServices
import SwiftSignalKit

private let desktopScale = Atomic(value: 100)
private let rightToLeftInterfaceKey = "kRightToLeftInterface"
private let rightToLeftInterfacePromise = ValuePromise<Bool>(DeviceSettings.rightToLeftInterfaceEnabled, ignoreRepeated: true)

extension DeviceSettings {
    public static func prepareWindow(in folder: URL) {
        DesktopSettingsBackend.prepareWindow(in: folder)
        scaleChanges.set(interfaceScale)
        rightToLeftInterfacePromise.set(rightToLeftInterfaceEnabled)
        Platform.accessibilityTreeEnabled = accessibilityTreeEffective
    }

    public static var rightToLeftInterfaceEnabled: Bool {
        get { store.value(rightToLeftInterfaceKey) ?? false }
        set {
            store.set(newValue, for: rightToLeftInterfaceKey)
            rightToLeftInterfacePromise.set(newValue)
        }
    }

    public static var rightToLeftInterfaceEnabledSignal: Signal<Bool, NoError> { rightToLeftInterfacePromise.get() }

    public static let interfaceScales = [0] + Array(stride(from: 50, through: 200, by: 5))
    private static let scaleChanges = ValuePromise<Int>(interfaceScale, ignoreRepeated: true)
    public static var interfaceScaleSignal: Signal<Int, NoError> { scaleChanges.get() }
    private static var chosenScale: Int? { store.value(SettingsMigration.scaleKey).flatMap { interfaceScales.contains($0) ? $0 : nil } }

    public static func followDesktopTextScale(_ factor: Double) {
        let percent = factor.isFinite ? Int((min(max(factor, 0.5), 2) * 20).rounded()) * 5 : 100
        _ = desktopScale.swap(percent)
        scaleChanges.set(interfaceScale)
    }

    public static var manualInterfaceScale: String {
        get { store.value(SettingsMigration.manualScaleKey) ?? "100" }
        set { store.set(newValue, for: SettingsMigration.manualScaleKey) }
    }

    public static var interfaceScale: Int {
        get { chosenScale ?? desktopScale.with { $0 } }
        set {
            guard interfaceScales.contains(newValue), newValue != chosenScale else { return }
            store.set(newValue, for: SettingsMigration.scaleKey)
            scaleChanges.set(newValue)
        }
    }
}

public enum InterfaceRules {
    public static func steppedScale(_ selected: Int, displayed: Int, step: Int) -> Int {
        if step == 0 { return selected == 0 ? 0 : desktopScale.with { $0 } }
        let current = selected == 0 ? displayed : selected
        let manual = [100, 110, 125, 150, 175, 200]
        return (step > 0 ? manual.first { $0 > current } : manual.last { $0 < current }) ?? selected
    }

    public static func checkSendingAbility(for event: PlatformInputEvent) -> Bool { event.isReturn(withCommand: DeviceSettings.sendingType == .cmdEnter) }
    public static func isRightToLeftLanguage(_ codes: [String]) -> Bool {
        codes.contains { code in
            guard let base = code.split(separator: "-").first else { return false }
            return Locale.characterDirection(forLanguage: code) == .rightToLeft || Locale.characterDirection(forLanguage: String(base)) == .rightToLeft
        }
    }
}

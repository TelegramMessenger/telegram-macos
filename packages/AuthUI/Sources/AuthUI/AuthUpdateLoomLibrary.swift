import Cocoa
import LoomCore
import SwiftSignalKit
import TelegramTheme
import TGUIKit

public enum AuthUpdateLoomLibrary {
    public enum Phase: String {
        case unavailable
        case ready
        case critical
        case installing
    }

    public struct Context {
        let status: Signal<Phase, NoError>
        let install: () -> Void
        let agesUpdate: Bool

        public init(status: Signal<Phase, NoError>, install: @escaping () -> Void, agesUpdate: Bool = true) {
            self.status = status
            self.install = install
            self.agesUpdate = agesUpdate
        }
    }

    static func status(_ phase: Phase, ages: Bool, theme: TelegramPresentationTheme) -> Value {
        func foreground(_ tint: NSColor) -> Value {
            .string(tint.lightness > 0.8 ? "#000000" : "#ffffff")
        }

        return .record([
            "phase": .string(phase.rawValue),
            "ages": .bool(ages),
            "commonForeground": foreground(theme.colors.accent),
            "importantForeground": foreground(theme.colors.greenUI),
            "criticalForeground": foreground(theme.colors.redUI),
        ])
    }

    static func install(on libraries: LoomLibraries, context: Context?) {
        libraries.implementSource("authUpdate.status") { _, _, update in
            let phases: Signal<Phase, NoError> = context?.status ?? .single(.unavailable)
            let ages = context?.agesUpdate ?? true
            let status = combineLatest(phases, appearanceSignal) |> deliverOnMainQueue
            let disposable = status.start(next: { phase, appearance in
                update(Self.status(phase, ages: ages, theme: appearance.presentation))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("authUpdate.install") { _, _ in
            context?.install()
        }
    }
}

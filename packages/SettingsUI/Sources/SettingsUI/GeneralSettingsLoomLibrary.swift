import Cocoa
import AppAnalytics
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum GeneralSettingsLoomLibrary {
    static let spellingKeys = [
        "spellWhileTyping": "ContinuousSpellCheckingEnabled" + "TGGrowingTextView",
        "spellGrammar": "GrammarCheckingEnabled" + "TGGrowingTextView",
        "spellAuto": "AutomaticSpellingCorrectionEnabled" + "TGGrowingTextView",
    ]

    static func forceTouchId(_ action: ForceTouchAction) -> String {
        switch action {
        case .reply: return "reply"
        case .edit: return "edit"
        case .forward: return "forward"
        case .react: return "react"
        case .previewMedia: return "previewMedia"
        }
    }

    static func record(base: BaseApplicationSettings, additional: AdditionalSettings, showAssistant: Bool) -> Value {
        var fields: [String: Value] = [
            "ready": .bool(true),
            "liteMode": .bool(base.liteMode.enabled),
            "emojiReplacements": .bool(FastSettings.isPossibleReplaceEmojies),
            "predictEmoji": .bool(base.predictEmoji),
            "bigEmoji": .bool(base.bigEmoji),
            "showAssistant": .bool(showAssistant),
            "contactsTab": .bool(base.showContactsTab),
            "callsTab": .bool(base.showCallsTab),
            "statusBar": .bool(base.statusBar),
            "previewChats": .bool(additional.previewChats),
            "rtf": .bool(FastSettings.enableRTF),
            "largePhotos": .bool(FastSettings.sendLargePhotos),
            "forceTouch": .string(forceTouchId(FastSettings.forceTouchAction)),
            "sending": .string(FastSettings.sendingType == .cmdEnter ? "cmdEnter" : "enter"),
            "profileId": .bool(FastSettings.canViewPeerId),
            "plugins": .bool(SettingsPluginHooks.showsInSettings),
            "loomDeveloper": .bool(DeveloperLoomTools.showsInGeneralSettings),
        ]
        for (field, key) in spellingKeys {
            fields[field] = .bool(UserDefaults.standard.bool(forKey: key))
        }
        return .record(fields)
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.generalSettings])
        let accountManager = context.sharedContext.accountManager
        let revision = ValuePromise<Int>(0, ignoreRepeated: true)
        var revisionValue = 0
        let refresh = {
            revisionValue += 1
            revision.set(revisionValue)
        }
        let updateBase: (@escaping (BaseApplicationSettings) -> BaseApplicationSettings) -> Void = { f in
            _ = updateBaseAppSettingsInteractively(accountManager: accountManager, f).start()
        }

        libraries.implementSource("generalSettings.state") { _, _, update in
            let base: Signal<BaseApplicationSettings, NoError> = .single(context.sharedContext.baseSettings) |> then(baseAppSettings(accountManager: accountManager))
            let signal = combineLatest(base, additionalSettings(accountManager: accountManager), SettingsHooks.shared.assistantTabVisibility(), revision.get())
            let disposable = (signal |> deliverOnMainQueue).start(next: { base, additional, showAssistant, _ in
                update(record(base: base, additional: additional, showAssistant: showAssistant))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("generalSettings.toggle") { args, _ in
            let field = args.first?.text ?? ""
            if let key = spellingKeys[field] {
                UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
                refresh()
                return
            }
            switch field {
            case "emojiReplacements":
                FastSettings.toggleAutomaticReplaceEmojies(!FastSettings.isPossibleReplaceEmojies)
            case "predictEmoji":
                updateBase { $0.withUpdatedPredictEmoji(!$0.predictEmoji) }
            case "bigEmoji":
                updateBase { $0.withUpdatedBigEmoji(!$0.bigEmoji) }
            case "contactsTab":
                updateBase { $0.withUpdatedShowContactsTab(!$0.showContactsTab) }
            case "callsTab":
                updateBase { $0.withUpdatedShowCallsTab(!$0.showCallsTab) }
            case "statusBar":
                updateBase { $0.withUpdatedStatusBar(!$0.statusBar) }
            case "previewChats":
                _ = updateAdditionalSettingsInteractively(accountManager: accountManager, { $0.withUpdatedPreviewChats(!$0.previewChats) }).startStandalone()
            case "rtf":
                FastSettings.enableRTF = !FastSettings.enableRTF
            case "largePhotos":
                FastSettings.sendLargePhotos(!FastSettings.sendLargePhotos)
            case "profileId":
                FastSettings.canViewPeerId = !FastSettings.canViewPeerId
            default:
                return
            }
            refresh()
        }
        libraries.implementAction("generalSettings.setForceTouch") { args, _ in
            let action: ForceTouchAction
            switch args.first?.text {
            case "reply": action = .reply
            case "edit": action = .edit
            case "forward": action = .forward
            case "react": action = .react
            case "previewMedia": action = .previewMedia
            default: return
            }
            FastSettings.toggleForceTouchAction(action)
            refresh()
        }
        libraries.implementAction("generalSettings.setSending") { args, _ in
            let input: SendingType = args.first?.text == "cmdEnter" ? .cmdEnter : .enter
            if FastSettings.sendingType != input {
                Analytics.shared.send(AnalyticsEvents.settingsChange(.chatSendWith(input == .cmdEnter ? .cmdEnter : .enter)))
            }
            FastSettings.changeSendingType(input)
            refresh()
        }
        libraries.implementAction("generalSettings.open") { args, _ in
            let controller: ViewController?
            switch args.first?.text {
            case "liteMode": controller = LoomScreens.controller("settings.litemode", context: context)
            case "shortcuts": controller = ShortcutListController(context: context)
            case "calls": controller = LoomScreens.controller("calls.settings", context: context)
            case "plugins":
                SettingsPluginHooks.open?(context)
                return
            case "loomDeveloper":
                LoomDeveloperWindow.open(context: context)
                return
            default: controller = nil
            }
            if let controller {
                context.bindings.rootNavigation().push(controller)
            }
        }
        return libraries
    }
}

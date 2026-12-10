import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import Localization
import TelegramContext
import FeatureNavigation
import InputDataUI
import AppAnalytics
import LoomCore
import LoomUI
import LoomTelegram

enum AIStyleLoomLibrary {
    struct Editing {
        let id: Int64
        let accessHash: Int64
    }

    final class Session {
        let context: any AccountContextProtocol
        let editing: Editing?
        let titleMax: Int32
        let promptMax: Int32
        let savedLimit: Int32
        let savedLimitPremium: Int32
        let onCompleted: ((Int64?) -> Void)?
        var origin: AnalyticsContext
        private let disposable = MetaDisposable()

        init(context: any AccountContextProtocol, editing: Editing?, origin: AnalyticsContext, onCompleted: ((Int64?) -> Void)?) {
            self.context = context
            self.editing = editing
            self.origin = origin
            self.onCompleted = onCompleted
            self.titleMax = context.appConfiguration.getGeneralValue("aicompose_tone_title_length_max", orElse: 12)
            self.promptMax = context.appConfiguration.getGeneralValue("aicompose_tone_prompt_length_max", orElse: 1024)
            self.savedLimitPremium = context.appConfiguration.getGeneralValue("aicompose_tone_saved_limit_premium", orElse: 20)
            let savedLimitDefault = context.appConfiguration.getGeneralValue("aicompose_tone_saved_limit_default", orElse: 5)
            self.savedLimit = context.isPremium ? savedLimitPremium : savedLimitDefault
        }

        func capture() -> AnalyticsContext {
            Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
        }

        func complete(_ id: Int64?) {
            let presentation = capture().beginPresentation()
            defer { presentation.end() }
            onCompleted?(id)
        }

        func track(_ disposable: Disposable) {
            self.disposable.set(disposable)
        }

        deinit {
            disposable.dispose()
        }
    }

    static func state(_ session: Session, editing: TelegramComposeAIMessageMode.CloudStyle?) -> [String: Value] {
        var state: [String: Value] = [
            "titleMax": .int(Int(session.titleMax)),
            "promptMax": .int(Int(session.promptMax)),
            "canDelete": .bool(session.editing != nil),
            "button": .record(["title": .string(editing != nil ? "AIStyleModal.Save" : "AIStyleModal.Create")]),
        ]
        if let editing, case let .custom(custom) = editing.content {
            state["name"] = .string(custom.title)
            state["instructions"] = .string(custom.prompt ?? "")
            state["displayAuthor"] = .bool(custom.authorId != nil)
            state["fileId"] = .string(custom.emojiFileId.map { String($0) } ?? "")
        }
        return state
    }

    static func editing(_ style: TelegramComposeAIMessageMode.CloudStyle?) -> Editing? {
        guard let style, case let .custom(custom) = style.content else { return nil }
        return Editing(id: custom.id, accessHash: custom.accessHash)
    }

    static func makeModal(_ screen: LoomScreenController, interactions: ModalInteractions?, size: NSSize, session: Session) -> LoomModalController {
        let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
        screen.analyticsContext = session.origin
        modal.analyticsContext = session.origin
        return modal
    }

    static func make(_ session: Session) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let context = session.context
        libraries.implementAction("aiStyle.pickEmoji") { args, call in
            guard args.count == 2, let view = call.origin as? LoomView, let anchor = view.popoverAnchor(id: args[1].text) else { return }
            let event = args[0].text
            let analyticsContext = session.capture()
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            TranslateAppActions.showStyleEmojiPicker(context, anchor, analyticsContext: analyticsContext, selected: { file in
                call.send(event, [.string(String(file.fileId.id))])
            })
        }
        libraries.implementAction("aiStyle.save") { args, call in
            guard args.count == 5, let fileId = Int64(args[4].text) else { return }
            let event = args[0].text
            let name = args[1].text
            let prompt = args[2].text
            let displayAuthor = args[3].isTruthy
            let analyticsContext = session.capture()
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            let signal = save(session, name: name, prompt: prompt, displayAuthor: displayAuthor, fileId: fileId)
            session.track(analyticsContext.preservingPresentation(showModalProgress(signal: analyticsContext.preservingPresentation(signal), for: context.window)).start(next: { newStyleId in
                session.complete(newStyleId)
                call.send(event, [.bool(true)])
            }, error: { error in
                call.send(event, [.bool(false)])
                showError(error, session: session)
            }))
        }
        libraries.implementAction("aiStyle.delete") { args, _ in
            guard let editing = session.editing else { return }
            let analyticsContext = session.capture()
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            if args.first?.isTruthy == true {
                _ = analyticsContext.preservingPresentation(context.engine.messages.deleteAITextStyle(id: editing.id, accessHash: editing.accessHash)).startStandalone()
            } else {
                _ = analyticsContext.preservingPresentation(context.engine.messages.unsaveAITextStyle(id: editing.id, accessHash: editing.accessHash)).startStandalone()
            }
            session.complete(nil)
        }
        return libraries
    }

    enum SaveError {
        case generic
        case savedLimit
    }

    private static func save(_ session: Session, name: String, prompt: String, displayAuthor: Bool, fileId: Int64) -> Signal<Int64?, SaveError> {
        let context = session.context
        if let editing = session.editing {
            return context.engine.messages.editAITextStyle(id: editing.id, accessHash: editing.accessHash, displayAuthor: displayAuthor, emojiFileId: fileId, title: name, prompt: prompt)
            |> map { _ -> Int64? in nil }
            |> mapError { _ in SaveError.generic }
        }
        let savedLimit = session.savedLimit
        return context.engine.messages.composeAIMessageStyles()
        |> take(1)
        |> castError(SaveError.self)
        |> mapToSignal { cloudStyles -> Signal<Int64?, SaveError> in
            let customCount = cloudStyles.reduce(Int32(0)) { acc, style -> Int32 in
                if case .custom = style.content { return acc + 1 }
                return acc
            }
            if customCount >= savedLimit {
                return .fail(.savedLimit)
            }
            return context.engine.messages.createAITextStyle(displayAuthor: displayAuthor, emojiFileId: fileId, title: name, prompt: prompt)
            |> map { cloudStyle -> Int64? in
                if case let .custom(custom) = cloudStyle.content {
                    return custom.id
                }
                return nil
            }
            |> mapError { error -> SaveError in
                switch error {
                case .premiumRequired:
                    return .savedLimit
                case .generic:
                    return .generic
                }
            }
        }
    }

    private static func showError(_ error: SaveError, session: Session) {
        let context = session.context
        switch error {
        case .savedLimit:
            if context.isPremium {
                showModalText(for: context.window, text: L.aiStyleModal.savedLimitReached(Int(session.savedLimit)))
            } else {
                let limitText = L.aiStyleModal.savedLimitPremium(Int(session.savedLimit), Int(session.savedLimitPremium))
                showModalText(for: context.window, text: limitText, button: L.premium.limitIncrease, callback: { [weak session] _ in
                    guard let session else { return }
                    let analyticsContext = session.capture()
                    let presentation = analyticsContext.beginPresentation()
                    defer { presentation.end() }
                    FeatureNavigationAppActions.showPremiumBoardingObserved(context, context.window, nil, false, nil, analyticsContext: analyticsContext)
                })
            }
        case .generic:
            showModalText(for: context.window, text: L.unscoped.unknownError)
        }
    }
}

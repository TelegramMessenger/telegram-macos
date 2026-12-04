import Cocoa
import InlineStickerLayer
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import InlineStickers
import TelegramCore
import TelegramTheme

extension EngineAgentEffort {
    var agentTitle: String {
        switch self {
        case .fast: return L.agent.pickerControllerFast
        case .medium: return L.agent.pickerControllerMedium
        case .expert: return L.agent.pickerControllerExpert
        case .ultra: return L.agent.pickerControllerUltra
        }
    }
}

extension AgentServiceError {
    var agentMessageKey: String? {
        switch self {
        case .missingKey, .invalidKey: return "Agent.PickerController.ReconnectProvider"
        case .invalidProvider: return "Agent.PickerController.ProviderUnavailable"
        case .invalidModel: return "Agent.PickerController.ModelUnavailable"
        case .invalidEffort: return "Agent.PickerController.ReasoningUnavailable"
        case .unavailable: return "Agent.PickerController.ProviderNoResponse"
        case .generic: return nil
        }
    }

    func agentMessage(fallback: String) -> String {
        agentMessageKey.map { translate(key: $0, []) } ?? fallback
    }
}

extension AgentPickerSession.Mode {
    var title: String {
        switch self {
        case .model: return L.agent.pickerControllerChooseModel
        case .effort: return L.agent.pickerControllerReasoningEffort
        }
    }

    var loomMeta: [String: Value] {
        switch self {
        case .model: return ["fixedHeight": .int(376), "contentFlowsBehind": .bool(true)]
        case .effort: return ["contentFlowsBehind": .bool(false)]
        }
    }
}

public enum AgentPickerLoomLibrary {
    static func make(service: any AgentService, mode: AgentPickerSession.Mode, configuration: AgentConfiguration) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.agentPicker])
        let picker = AgentPickerSession(service: service, mode: mode, configuration: configuration)
        libraries.implementSource("agentPicker.state") { _, call, update in
            guard let origin = call.origin as? NSView, let screen = LoomScreenController.owner(of: origin) else { return {} }
            if let context = screen.account as? any AccountContextProtocol, !(screen.images is AgentPickerImages) {
                screen.images = AgentPickerImages(context: context, fallback: screen.images)
            }
            let disposable = picker.updates.start(next: { state in update(value(state)) })
            return { disposable.dispose() }
        }
        libraries.implement("agentPicker.singleLine") { args in
            .string((args.first?.asString ?? "").components(separatedBy: .newlines).joined(separator: " "))
        }
        libraries.implementAction("agentPicker.search") { args, _ in
            guard let text = args.first?.asString else { return }
            picker.search(text)
        }
        libraries.implementAction("agentPicker.pick") { args, _ in
            guard let id = args.first?.asString else { return }
            switch picker.mode {
            case .model:
                picker.chooseModel(id)
            case .effort:
                if let effort = EngineAgentEffort(rawValue: id) {
                    picker.chooseEffort(effort)
                }
            }
        }
        libraries.implementAction("agentPicker.page") { args, _ in
            if args.first?.isTruthy == true {
                picker.retry()
            } else {
                picker.loadMore()
            }
        }
        libraries.implementAction("agentPicker.save") { _, _ in
            picker.save()
        }
        return libraries
    }

    private static func value(_ state: AgentPickerSession.State) -> Value {
        .record([
            "active": .bool(state.active),
            "ready": .bool(state.ready),
            "query": .string(state.query),
            "models": .list(state.models.map { model in
                .record([
                    "id": .string(model.id),
                    "name": .string(model.name),
                    "description": .string(model.description ?? ""),
                    "reasoning": .bool(model.effortSupported),
                    "icon": .string(AgentPickerImages.name(model)),
                ])
            }),
            "hasMore": .bool(state.nextOffset != nil),
            "loading": .bool(state.loading),
            "catalogError": errorValue(state.catalogError),
            "selectedModel": state.selectedModelId.map(Value.string) ?? .null,
            "selectedEffort": state.selectedEffort.map { .string($0.rawValue) } ?? .null,
            "saving": .bool(state.saving),
            "canSave": .bool(state.canSave),
            "saveError": errorValue(state.saveError),
        ])
    }

    private static func errorValue(_ error: AgentServiceError?) -> Value {
        guard let error else { return .null }
        return .string(error.agentMessageKey ?? "")
    }
}

private final class AgentPickerImages: LoomImageSource {
    private static let prefix = "agentPickerIcon:"
    private weak var context: (any AccountContextProtocol)?
    private let fallback: LoomImageSource?

    init(context: any AccountContextProtocol, fallback: LoomImageSource?) {
        self.context = context
        self.fallback = fallback
    }

    static func name(_ model: EngineAgentModel) -> String {
        let name = model.name.isEmpty ? model.id : model.name
        let initial = name.first.map { String($0).uppercased() } ?? ""
        return prefix + (model.iconEmojiId.map(String.init) ?? "") + ":" + initial
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix(Self.prefix) && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        loadImage(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else {
            guard let fallback else { return nil }
            if fallback.appliesTransforms(name) {
                return fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
            }
            return fallback.loadImage(name, size: size, scale: scale, update: update)
        }
        let parts = name.dropFirst(Self.prefix.count)
        guard let separator = parts.firstIndex(of: ":") else { return nil }
        update(agentFallbackIcon(name: String(parts[parts.index(after: separator)...]), dimensions: AgentIconSize.model.dimensions), false)
        guard let context, let id = Int64(parts[..<separator]) else { return nil }
        let emoji = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: id, file: nil, emoji: ""), size: size, playPolicy: .framesCount(1), textColor: theme.colors.accent, contentDidUpdate: { image in update(image, false) })
        emoji.isPlayable = true
        return LoomImageRequest {
            emoji.contentDidUpdate = nil
            emoji.isPlayable = false
        }
    }
}

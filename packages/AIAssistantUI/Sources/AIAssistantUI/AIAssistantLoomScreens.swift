import Cocoa
import InputDataUI
import LocalAgent
import LoomCore
import TelegramTheme
import TGUIKit

public struct AIAssistantWidgetHooks {
    public var renderHTMLWidgetSnapshot: (String, String?, Int32, Int32, TelegramPresentationTheme, String, @escaping (CGImage?, CGSize) -> Void) -> Void = { _, _, _, _, _, _, completion in
        DispatchQueue.main.async { completion(nil, .zero) }
    }

    public init() {}

    private static var _shared: AIAssistantWidgetHooks?

    public static var shared: AIAssistantWidgetHooks {
        _shared ?? AIAssistantWidgetHooks()
    }

    public static func install(_ hooks: AIAssistantWidgetHooks) {
        assert(Thread.isMainThread, "AIAssistantWidgetHooks.install must be called on the main thread")
        _shared = hooks
    }
}

public enum AIAssistantLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("ai.connect", bundle: .module) { _, _ in
            AIAssistantConnectLoomLibrary.make()
        }
        LoomScreenRegistry.register("ai.shortcut.library", bundle: .module) { context, arguments in
            guard let shortcuts = arguments.native("shortcuts", as: AIAssistantShortcuts.self) else {
                return nil
            }
            let contents = arguments.native("contents", as: AIAssistantChatContents.self)
            return AIShortcutLibraryLoomLibrary.make(context: context, shortcuts: shortcuts, contents: contents)
        }
        LoomScreenRegistry.register("ai.floating.bubble", bundle: .module)
        LoomScreenRegistry.register(AIAssistantDesignCard.screenId, bundle: .module)
        LoomScreenRegistry.register(AIAssistantDesignCard.historyScreenId, bundle: .module)
        LoomScreenRegistry.register("ai.floating.panel", bundle: .module)
        LoomScreenRegistry.register("ai.agent.basic", bundle: .module) { _, arguments in
            let save = arguments.native("save", as: AIAssistantAgentSave.self) ?? { _, _, _, completion in completion(nil) }
            return AIAssistantAgentEditorLoomLibrary.make(save: save)
        }
        LoomScreenRegistry.register("ai.agent.new", bundle: .module) { _, arguments in
            let save = arguments.native("save", as: AIAssistantAgentSave.self) ?? { _, _, _, completion in completion(nil) }
            return AIAssistantAgentEditorLoomLibrary.make(save: save)
        }
        LoomScreenRegistry.register("ai.group.create", bundle: .module)
        LoomScreenRegistry.register("ai.task", bundle: .module) { _, arguments in
            guard let task = arguments.native("task", as: LocalAgentTask.self) else {
                return nil
            }
            return AIAssistantTaskLoomLibrary.make(task: task)
        }
        LoomScreenRegistry.register("ai.agent.instructions", bundle: .module)
        LoomScreenRegistry.register("ai.access", bundle: .module)
        LoomScreenRegistry.register("ai.name", bundle: .module)
        LoomScreenRegistry.register("ai.automation", bundle: .module) { _, _ in
            AIAssistantAutomationLoomLibrary.make()
        }
        LoomScreenRegistry.register("ai.access.agent", bundle: .module)
        LoomScreenRegistry.register("ai.shortcut.edit", bundle: .module) { context, arguments in
            guard let shortcuts = arguments.native("shortcuts", as: AIAssistantShortcuts.self) else {
                return nil
            }
            return AIShortcutLoomLibrary.make(context: context, shortcuts: shortcuts)
        }
        LoomScreenRegistry.register("ai.shortcut.input", bundle: .module)
        LoomScreenRegistry.registerScreen("ai.agent.edit", bundle: .module, requiresAccount: true) { _, arguments in
            guard let agent = arguments.native("agent", as: LocalAgentCustomAgent.self) else {
                return nil
            }
            var choices = LocalAgentAvatar.animals
            if !choices.contains(agent.avatar.emoji) {
                choices.insert(agent.avatar.emoji, at: 0)
            }
            let state: [String: Value] = [
                "agentId": .int(agent.id),
                "name": .string(agent.name),
                "instructions": .string(agent.instructions),
                "emoji": .string(agent.avatar.emoji),
                "palette": .int(agent.avatar.palette),
                "shape": .int(agent.avatar.shape),
                "initial": agent.avatar.loomValue,
                "choices": .list(choices.map { .string($0) }),
                "palettes": .int(LocalAgentAvatar.palettes),
                "shapes": .int(LocalAgentAvatar.shapes),
            ]
            let saved = arguments.native("saved", as: ((LocalAgentCustomAgent) -> Void).self)
            return LoomScreenConfiguration(
                state: state,
                images: AIAgentAvatarLoomImages(),
                onResult: saved.map { saved in
                    { value in
                        if let agent = LocalAgentCustomAgent(loom: value) {
                            saved(agent)
                        }
                    }
                },
                configure: { controller in
                    AIAssistantProtectedScreens.protect(controller)
                }
            )
        }
        LoomScreenRegistry.registerScreen("ai.chat.profile", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context,
                  let conversation = arguments.native("conversation", as: AIAssistantConversation.self),
                  let navigation = arguments.native("navigation", as: AIProfileNavigation.self) else {
                return nil
            }
            let chats = arguments.native("chats", as: AIAssistantChats.self) ?? AIAssistantChats.shared(context: context)
            let (libraries, disposable) = aiChatProfileLibrary(context: context, chats: chats, navigation: navigation)
            return LoomScreenConfiguration(
                state: ["id": .int(Int(conversation.id))],
                libraries: libraries,
                images: AIAgentAvatarLoomImages(),
                configure: { controller in
                    let previous = controller.onDeinit
                    controller.onDeinit = {
                        previous?()
                        disposable.dispose()
                    }
                }
            )
        }
        LoomScreenRegistry.registerScreen("ai.group.profile", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context,
                  let group = arguments.native("group", as: LocalAgentGroup.self) else {
                return nil
            }
            let chats = arguments.native("chats", as: AIAssistantChats.self) ?? AIAssistantChats.shared(context: context)
            let navigation = arguments.native("navigation", as: AIProfileNavigation.self)
            let (libraries, disposable) = aiGroupProfileLibrary(context: context, chats: chats, group: group, navigation: navigation)
            return LoomScreenConfiguration(
                state: ["id": .int(group.id)],
                libraries: libraries,
                images: AIAgentAvatarLoomImages(),
                configure: { controller in
                    let previous = controller.onDeinit
                    controller.onDeinit = {
                        previous?()
                        disposable.dispose()
                    }
                }
            )
        }
        LoomScreenRegistry.registerScreen("ai.settings", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else {
                return nil
            }
            var state: [String: Value] = [:]
            if let initialProvider = arguments.native("initialProvider", as: String.self) {
                state["provider"] = .string(initialProvider)
                state["providerEdited"] = .bool(true)
            } else if arguments.state["provider"] != nil, arguments.state["providerEdited"] == nil {
                state["providerEdited"] = .bool(true)
            }
            return LoomScreenConfiguration(
                state: state,
                libraries: AIAssistantSettingsLoomLibrary.make(context: context),
                images: AIAssistantLoomImages(),
                configure: { controller in
                    AIAssistantProtectedScreens.protect(controller)
                }
            )
        }
    }
}

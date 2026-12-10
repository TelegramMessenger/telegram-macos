import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TGUIKit

public enum AgentProviderLoomLibrary {
    static func make(service: any AgentService, start: @escaping () -> Void = {}) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        var providers: [AgentProvider] = []
        libraries.implementSource("agentProvider.providers") { args, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                installImages(on: screen)
            }
            update(catalog(status: "loading", providers: []))
            if (args.first?.asInt ?? 0) > 0 {
                service.reload()
            }
            let disposable = (service.providers()
            |> timeout(15, queue: .mainQueue(), alternate: .fail(.unavailable))
            |> deliverOnMainQueue).start(next: { list in
                providers = list
                update(catalog(status: "ready", providers: list))
            }, error: { _ in
                providers = []
                update(catalog(status: "failed", providers: []))
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("agentProvider.connect") { args, _, update in
            guard args.count == 3, let key = args[1].asString, !key.isEmpty, let attempt = args[2].asInt else { return {} }
            func reply(_ status: String, name: String = "") {
                DispatchQueue.main.async {
                    update(.record(["attempt": .int(attempt), "status": .string(status), "name": .string(name)]))
                }
            }
            guard let provider = providers.first(where: { $0.id == args[0].text }) else {
                reply("failed")
                return {}
            }
            let disposable = (service.connect(provider: provider, apiKey: key) |> take(1) |> deliverOnMainQueue).start(next: { connection in
                reply("connected", name: connection.provider.name)
            }, error: { error in
                switch error {
                case .invalidKey: reply("invalidKey")
                case .unavailable: reply("unavailable")
                case .missingKey, .invalidProvider, .invalidModel, .invalidEffort, .generic: reply("failed")
                }
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("agentProvider.connected") { args, call in
            guard args.count == 3, let window = (call.origin as? NSView)?.window as? Window else { return }
            DispatchQueue.main.async {
                showModalText(for: window, text: args[1].text, title: args[0].text, button: args[2].text, callback: { _ in start() })
            }
        }
        return libraries
    }

    public static func catalog(status: String, providers: [AgentProvider]) -> Value {
        .record(["status": .string(status), "items": .list(providers.map { provider in
            let emoji = provider.iconEmojiId.map(String.init) ?? ""
            return .record([
                "id": .string(provider.id),
                "name": .string(provider.name),
                "vendor": .string(provider.vendor),
                "keyUrl": provider.keyUrl.map(Value.string) ?? .null,
                "icon": .string("agentProvider:\(emoji):\(provider.name)"),
            ])
        })])
    }

    public static func installImages(on screen: LoomScreenController) {
        guard !(screen.images is AgentProviderImages) else { return }
        screen.images = AgentProviderImages(emoji: screen.images ?? (screen.account as? LoomUIContextProviding)?.loomImages)
    }
}

private final class AgentProviderImages: LoomImageSource {
    private let emoji: LoomImageSource?
    private let prefix = "agentProvider:"

    init(emoji: LoomImageSource?) {
        self.emoji = emoji
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(prefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let fields = name.dropFirst(prefix.count).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard fields.count == 2 else { return nil }
        let fallback = agentFallbackIcon(name: String(fields[1]), dimensions: AgentIconSize.provider.dimensions)
        update(fallback, false)
        guard let fileId = Int64(fields[0]) else { return nil }
        return emoji?.loadImage("emoji:\(fileId)", size: size, scale: scale) { image, _ in
            update(image ?? fallback, false)
        }
    }
}

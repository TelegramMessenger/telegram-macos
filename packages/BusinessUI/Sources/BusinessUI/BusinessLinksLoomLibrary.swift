import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import Localization
import InputDataUI
import ChatModeTypes
import MessageTextUtils
import InputView
import LoomCore
import LoomTelegram

public enum BusinessLinksLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = BusinessLinksStore(context)
        libraries.implementSource("businessLinks.list") { _, _, update in
            store.subscribe(update)
        }
        libraries.implementSource("businessLinks.me") { _, _, update in
            let disposable = (context.account.postbox.peerView(id: context.peerId) |> deliverOnMainQueue).start(next: { view in
                let user = view.peers[context.peerId] as? TelegramUser
                update(.record([
                    "ready": .bool(user != nil),
                    "prefix": .string(context.meUrlPrefix),
                    "displayPrefix": .string(context.meUrlDisplayPrefix),
                    "phone": .string(user?.phone ?? ""),
                    "username": .string(user?.addressName ?? ""),
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("businessLinks.create") { args, call in
            guard args.count == 1 else { return }
            let event = args[0].text
            store.create { url, status in call.send(event, [.string(url), .string(status)]) }
        }
        libraries.implementAction("businessLinks.open") { args, _ in
            guard args.count == 1 else { return }
            store.open(args[0].text)
        }
        libraries.implementAction("businessLinks.rename") { args, _ in
            guard args.count == 1 else { return }
            store.rename(args[0].text, contents: nil)
        }
        libraries.implementAction("businessLinks.remove") { args, _ in
            guard args.count == 1 else { return }
            store.remove(args[0].text)
        }
        libraries.implementAction("businessLinks.share") { args, _ in
            guard args.count == 1 else { return }
            AppActions.perform(.businessShareLink, context, args[0].text)
        }
        libraries.implementAction("businessLinks.copy") { args, _ in
            guard args.count == 1 else { return }
            copyToClipboard(args[0].text)
        }
        return libraries
    }

    public static func spans(_ text: String, _ entities: [MessageTextEntity]) -> Value {
        let string = text as NSString
        var cuts: Set<Int> = [0, string.length]
        var marks: [(range: Range<Int>, key: String, value: Value)] = []
        for entity in entities {
            let start = max(0, entity.range.lowerBound)
            let end = min(string.length, entity.range.upperBound)
            guard start < end else { continue }
            let range = start ..< end
            switch entity.type {
            case .Spoiler:
                marks.append((range, "spoiler", .bool(true)))
            case let .CustomEmoji(_, fileId):
                marks.append((range, "emoji", .string("\(fileId)")))
            case .Underline:
                marks.append((range, "underline", .bool(true)))
            default:
                continue
            }
            cuts.insert(range.lowerBound)
            cuts.insert(range.upperBound)
        }
        let points = cuts.sorted()
        var out: [Value] = []
        for (from, to) in zip(points, points.dropFirst()) where to > from {
            var span: [String: Value] = ["text": .string(string.substring(with: NSRange(location: from, length: to - from)))]
            for mark in marks where mark.range.lowerBound <= from && to <= mark.range.upperBound {
                span[mark.key] = mark.value
            }
            out.append(.record(span))
        }
        return .list(Array(out.prefix(LoomSpans.maxSpans)))
    }
}

private final class BusinessLinksStore {
    struct Link {
        var url: String
        var text: ChatTextInputState
        var name: String?
        var clicks: Int32?
    }

    private let context: any AccountContextProtocol
    private let disposable = DisposableSet()
    private let createRequest = MetaDisposable()
    private var links: [Link] = []
    private var ready = false
    private var subscribers: [Int: (Value) -> Void] = [:]
    private var nextId = 0

    init(_ context: any AccountContextProtocol) {
        self.context = context
        disposable.add(context.engine.accountData.refreshBusinessChatLinks().startStrict())
        disposable.add((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.BusinessChatLinks(id: context.peerId)) |> deliverOnMainQueue).startStrict(next: { [weak self] result in
            self?.links = result?.links.map(BusinessLinksStore.link) ?? []
            self?.ready = true
            self?.publish()
        }))
    }

    deinit {
        createRequest.dispose()
        disposable.dispose()
    }

    private static func link(_ link: TelegramBusinessChatLinks.Link) -> Link {
        let attributes = chatTextAttributes(from: TextEntitiesMessageAttribute(entities: link.entities), associatedMedia: [:])
        return Link(url: link.url, text: .init(inputText: link.message, selectionRange: link.message.length ..< link.message.length, attributes: attributes), name: link.title, clicks: link.viewCount)
    }

    private var limit: Int {
        return Int(context.appConfiguration.getGeneralValue("business_chat_links_limit", orElse: 5))
    }

    private func value() -> Value {
        .record([
            "ready": .bool(ready),
            "limit": .int(limit),
            "items": .list(links.map { link in
                .record([
                    "link": .string(link.url),
                    "name": .string(link.name ?? ""),
                    "text": .string(link.text.inputText),
                    "spans": BusinessLinksLoomLibrary.spans(link.text.inputText, link.text.messageTextEntities()),
                    "clicks": .int(Int(link.clicks ?? 0)),
                ])
            }),
        ])
    }

    private func publish() {
        let v = value()
        subscribers.values.forEach { $0(v) }
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextId
        nextId += 1
        subscribers[id] = update
        if ready { update(value()) }
        return { [weak self] in self?.subscribers[id] = nil }
    }

    private func update(_ url: String, _ f: (inout Link) -> Void) -> Link? {
        guard let index = links.firstIndex(where: { $0.url == url }) else { return nil }
        f(&links[index])
        publish()
        return links[index]
    }

    private func save(_ link: Link) {
        _ = context.engine.accountData.editBusinessChatLink(url: link.url, message: link.text.inputText, entities: link.text.messageTextEntities(), title: link.name).startStandalone()
    }

    func create(_ done: @escaping (String, String) -> Void) {
        var settled = false
        func reply(_ url: String, _ status: String) {
            guard !settled else { return }
            settled = true
            done(url, status)
        }
        let signal = context.engine.accountData.createBusinessChatLink(message: "", entities: [], title: nil)
        |> afterDisposed {
            DispatchQueue.main.async { reply("", "cancelled") }
        }
        createRequest.set(showModalProgress(signal: signal, for: context.window).start(next: { [weak self] result in
            guard let self = self else { return }
            let link = BusinessLinksStore.link(result)
            if !self.links.contains(where: { $0.url == link.url }) {
                self.links.append(link)
                self.publish()
            }
            reply(link.url, "created")
        }, error: { error in
            if case .tooManyLinks = error {
                reply("", "limit")
            } else {
                reply("", "failed")
            }
        }, completed: {
            reply("", "failed")
        }))
    }

    func open(_ url: String) {
        guard let link = links.first(where: { $0.url == url }) else { return }
        let contents = ChatCustomLinkContent(link: link.url, name: link.name ?? "", text: link.text)
        contents.editName = { [weak contents] in
            self.rename(url, contents: contents)
        }
        contents.saveText = { input in
            guard let current = self.links.first(where: { $0.url == url }), current.text != input else { return }
            let updated = self.update(url) { link in
                link.text = .init(inputText: input.inputText, selectionRange: input.inputText.length ..< input.inputText.length, attributes: input.attributes)
            }
            if let updated = updated {
                self.save(updated)
                showModalText(for: self.context.window, text: L.business.linksTooltipSaved)
            }
        }
        AppActions.perform(.businessOpenCustomChat, context, (.customLink(contents: contents), .inputText(text: contents.text, behavior: .automatic)))
    }

    func rename(_ url: String, contents: ChatCustomLinkContent?) {
        guard let link = links.first(where: { $0.url == url }) else { return }
        LoomScreens.open("business.linkname", context: context, state: ["name": .string(link.name ?? "")], presentation: .modal, onResult: { [weak contents] value in
            let name = value.text.isEmpty ? nil : value.text
            guard let updated = self.update(url, { $0.name = name }) else { return }
            contents?.name = name ?? ""
            self.save(updated)
        })
    }

    func remove(_ url: String) {
        guard links.contains(where: { $0.url == url }) else { return }
        links.removeAll(where: { $0.url == url })
        publish()
        _ = context.engine.accountData.deleteBusinessChatLink(url: url).startStandalone()
    }
}

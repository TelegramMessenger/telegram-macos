import Cocoa
import CoreText
import TGUIKit
import SwiftSignalKit
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI
import TelegramCore
import ShortPeerRow
import Postbox

final class PeerInfoLoomPillView: View {
    static let source = LoomScreenSource.bundled(id: "peer.info.pill", bundle: .module)
    static let outset: CGFloat = 12

    private var screen: LoomScreenController?
    private let state = ValuePromise<Value>(.null, ignoreRepeated: true)
    private let images = PeerInfoLoomActionImages()
    private let text = PeerInfoPillTextRegistration(registry: LoomHostText(limit: 2, keepsTextForRegistration: true), prefix: "pill/")
    private var avatars: LoomPeerAvatars?
    var onTap: (() -> Void)?
    private var scrollTarget: (() -> NSView?)?

    var rendered: Bool {
        guard let screen else { return false }
        return screen.loomView?.hasPendingUpdate != true
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAvatars(of peers: [Peer], account: Account) {
        let avatars = self.avatars ?? LoomPeerAvatars(account: account, fallback: images, placeholderFont: { _ in .avatar(12) })
        self.avatars = avatars
        avatars.update(peers)
    }

    @discardableResult
    func update(_ record: PeerInfoLoomPillRecord, host: PeerInfoLoomPillHost) -> Bool {
        scrollTarget = host.scrollTarget
        images.set(record.images)
        state.set(text.value(record))
        if screen == nil, let screen = makeScreen(host: host) {
            self.screen = screen
            screen.view.frame = bounds
            screen.view.autoresizingMask = [.width, .height]
            addSubview(screen.view)
        }
        if let view = screen?.loomView, view.window != nil, view.hasPendingUpdate {
            view.updateNow()
        }
        return screen != nil
    }

    private func makeScreen(host: PeerInfoLoomPillHost) -> LoomScreenController? {
        let libraries = PeerInfoPillLoomLibrary.make(state: state.get(), tap: { [weak self] in self?.onTap?() })
        guard let screen = LoomScreens.make(Self.source, environment: host.environment, account: host.context, libraries: libraries, images: avatars ?? images, hostTextRegistry: text.registry) as? LoomScreenController else { return nil }
        screen.isEmbeddedPage = true
        screen.scrollElasticity = .none
        screen.pageExternalScroll = { [weak self] event in
            self?.scrollTarget?()?.scrollWheel(with: event)
            return true
        }
        return screen
    }
}

final class PeerInfoPillTextRegistration {
    let registry: LoomHostText
    private let prefix: String
    private var registrations: [String: (line: CTLine, generation: UInt64)] = [:]

    init(registry: LoomHostText, prefix: String) {
        self.registry = registry
        self.prefix = prefix
    }

    func value(_ record: PeerInfoLoomPillRecord) -> Value {
        var data = record.data
        data["texts"] = .list(textRecords(record.texts))
        return .record(data)
    }

    func clear() {
        registrations.keys.forEach(registry.unregister)
        registrations.removeAll()
    }

    private func textRecords(_ texts: [PeerInfoLoomPillText]) -> [Value] {
        var next: [String: (line: CTLine, generation: UInt64)] = [:]
        let result: [Value] = texts.enumerated().compactMap { id, text -> Value? in
            guard let layout = text.layout, let line = layout.lines.first else { return nil }
            let key = prefix + "\(id)"
            let generation: UInt64
            if let cached = registrations[key], cached.line === line {
                generation = cached.generation
            } else {
                generation = registry.register(key, layout.withFixedColors())
            }
            next[key] = (line, generation)
            return .record([
                "id": .int(id), "hosted": .bool(true), "spans": LoomHostText.spans(id: key, generation: generation, text: layout.string as String),
                "x": .double(Double(text.frame.minX)), "y": .double(Double(text.frame.minY)),
                "w": .double(Double(text.frame.width)), "h": .double(Double(text.frame.height)),
            ])
        }
        registrations.keys.filter { next[$0] == nil }.forEach(registry.unregister)
        registrations = next
        return result
    }
}

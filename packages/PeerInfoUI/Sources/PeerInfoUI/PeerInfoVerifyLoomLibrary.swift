import AppKit
import AvatarUI
import InlineStickerLayer
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import InlineStickers
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

struct PeerInfoVerifyLoomChip {
    let nameSize: NSSize
    let nameGeneration: UInt64?
    let title: String

    static func make(title: String, width: CGFloat, registry: LoomHostText, paletteIdentity: Int) -> PeerInfoVerifyLoomChip {
        let title = NSAttributedString.initialize(string: title, color: theme.colors.text, font: .normal(.title))
        let width = max(width - 40, CGFloat.leastNonzeroMagnitude)
        let layout = TextSystem.shapeAttributedText(title, maxWidth: width, alignment: .natural, lineLimit: 1)
        let nameGeneration: UInt64?
        if let layout {
            nameGeneration = registry.register("name", layout.withPaletteIdentity(paletteIdentity))
        } else {
            registry.unregister("name")
            nameGeneration = nil
        }
        return PeerInfoVerifyLoomChip(nameSize: layout?.size ?? .zero, nameGeneration: nameGeneration, title: title.string)
    }
}

private final class PeerInfoVerifyLoomMedia: LoomNativeControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class PeerInfoVerifyLoomSession {
    private struct Request {
        let context: any AccountContextProtocol
        let peer: EnginePeer
        let fileId: Int64
    }

    let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
    var didPublish: (() -> Void)?
    private let paletteIdentity: Int
    let avatar = AvatarControl(font: .avatar(10))
    private let emojiContainer = View()
    private var emoji: InlineStickerView?
    private var request: Request?
    private var chip: PeerInfoVerifyLoomChip?
    private var size: NSSize = .zero
    private var push: ((Value) -> Void)?
    private var pushed: Value?
    private let disposable = MetaDisposable()
    private var attachment = 0
    private var requestGeneration = 0
    private lazy var emojiMedia = PeerInfoVerifyLoomMedia(emojiContainer)
    private(set) var chipFill: NSColor?

    init(paletteIdentity: Int) {
        self.paletteIdentity = paletteIdentity
        avatar.setFrameSize(NSMakeSize(26, 26))
        emojiContainer.layer?.masksToBounds = false
    }

    deinit {
        disposable.dispose()
    }

    var record: Value {
        .record([
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "chip": chip.map { chip in
                .record([
                    "title": .string(chip.title),
                    "nameGeneration": chip.nameGeneration.map { .int(Int($0)) } ?? .null,
                    "nameW": .double(Double(chip.nameSize.width)),
                    "nameH": .double(Double(chip.nameSize.height)),
                ])
            } ?? .null,
        ])
    }

    func bind(context: any AccountContextProtocol, peer: EnginePeer, fileId: Int64) {
        request = Request(context: context, peer: peer, fileId: fileId)
        loadFile()
    }

    func setSize(_ size: NSSize) {
        guard self.size != size else { return }
        self.size = size
        publish()
    }

    fileprivate func attach(_ push: @escaping (Value) -> Void) -> () -> Void {
        attachment += 1
        let attached = attachment
        self.push = push
        pushed = nil
        publish()
        loadFile()
        return { [weak self] in
            guard let self, self.attachment == attached else { return }
            self.requestGeneration += 1
            self.push = nil
            self.disposable.set(nil)
        }
    }

    private func loadFile() {
        requestGeneration += 1
        let generation = requestGeneration
        guard let request, push != nil else {
            disposable.set(nil)
            return
        }
        let load = MetaDisposable()
        disposable.set(load)
        load.set((request.context.inlinePacksContext.load(fileId: request.fileId) |> deliverOnMainQueue).start(next: { [weak self] file in
            guard let self, self.requestGeneration == generation, let file else { return }
            self.show(request, file: file)
        }))
    }

    private func show(_ request: Request, file: TelegramMediaFile) {
        let chip = PeerInfoVerifyLoomChip.make(title: request.peer._asPeer().displayTitle, width: size.width, registry: registry, paletteIdentity: paletteIdentity)
        avatar.setPeer(account: request.context.account, peer: request.peer._asPeer())
        if let emoji {
            performSubviewRemoval(emoji, animated: true)
        }
        let sticker = InlineStickerView(account: request.context.account, inlinePacksContext: request.context.inlinePacksContext,
                                        emoji: .init(fileId: file.fileId.id, file: file, emoji: ""), size: NSMakeSize(20, 20))
        emojiContainer.addSubview(sticker)
        emoji = sticker
        present(chip)
    }

    func present(_ chip: PeerInfoVerifyLoomChip) {
        self.chip = chip
        chipFill = theme.colors.grayForeground
        publish()
    }

    private func publish() {
        guard let push, size.width > 0 else { return }
        let value = record
        guard pushed != value else { return }
        pushed = value
        push(value)
        didPublish?()
    }

    func media(_ name: String) -> LoomNativeControl? {
        name == "peerVerify:emoji" ? emojiMedia : nil
    }
}

enum PeerInfoVerifyLoomLibrary {
    static func make(session: PeerInfoVerifyLoomSession) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.peerActions])
        libraries.implementSource("peerActions.state") { [weak session] _, _, push in
            session?.attach(push) ?? {}
        }
        libraries.implementAction("peerActions.tap") { _, _ in }
        return libraries
    }

    static func supports(_ document: Document) -> Bool {
        document.meta["verifyChip"]?.isTruthy == true
    }
}

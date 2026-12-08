import Cocoa
import TGUIKit
import TelegramCore
import Localization
import TelegramContext
import TelegramTheme
import LoomUI
import InputDataUI
import LoomCore
import LoomTelegram

public final class SuspiciousAuthRowItem: ChatListRow {
    fileprivate let context: any AccountContextProtocol
    fileprivate let session: NewSessionReview
    fileprivate let accept:(NewSessionReview)->Void
    fileprivate let revoke:(NewSessionReview)->Void
    
    public struct Caption {
        public let text: String
        public let layout: LoomHostTextLayout?

        public var size: CGSize { layout?.size ?? .zero }

        fileprivate init(_ text: String, font: NSFont, color: NSColor, width: CGFloat, lineLimit: Int? = nil) {
            self.text = text
            let attributed = NSAttributedString.initialize(string: text, color: color, font: font)
            layout = TextSystem.shapeAttributedText(attributed, maxWidth: width, alignment: .center, lineLimit: lineLimit)
        }
    }

    public struct Captions {
        public let title: Caption
        public let info: Caption
        public let accept: Caption
        public let revoke: Caption

        public var height: CGFloat { title.size.height + info.size.height + 64 }
    }

    public private(set) var captions: Captions?

    public init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, session: NewSessionReview, accept:@escaping(NewSessionReview)->Void, revoke:@escaping(NewSessionReview)->Void) {
        self.context = context
        self.session = session
        self.revoke = revoke
        self.accept = accept
        
        super.init(initialSize, stableId: stableId)
        
        _ = self.makeSize(initialSize.width)
    }
    
    public override var height: CGFloat { captions?.height ?? 64 }

    public func measureCaptions(width: CGFloat) -> Captions {
        let colors = theme.colors
        let width = max(1, width - 40)
        return Captions(
            title: Caption(L.newSessionReview.itemTitle, font: .medium(.title), color: colors.text, width: width),
            info: Caption(L.newSessionReview.itemText(session.device, session.location), font: .normal(.text), color: colors.grayText, width: width),
            accept: Caption(L.newSession.itsMe, font: .medium(.text), color: colors.accent, width: .greatestFiniteMagnitude, lineLimit: 1),
            revoke: Caption(L.newSession.isntMe, font: .medium(.text), color: colors.redUI, width: .greatestFiniteMagnitude, lineLimit: 1)
        )
    }

    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        captions = measureCaptions(width: width)
        return true
    }

    var sessionId: Int64 { session.id }

    func review(isCurrent: @escaping () -> Bool) -> LoomModalController? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let libraries = LoomLibraries([LoomTelegramLibraries.chatListChrome])
        libraries.implementAction("chatListChrome.sessionAccept") { _, _ in
            guard isCurrent() else { return }
            self.accept(self.session)
        }
        libraries.implementAction("chatListChrome.sessionRevoke") { _, _ in
            guard isCurrent() else { return }
            self.revoke(self.session)
        }
        return LoomScreens.make(.bundled(id: "auth.session-review", bundle: .module), environment: environment, account: context,
                                state: ["device": .string(session.device), "location": .string(session.location)], libraries: libraries) as? LoomModalController
    }

    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(NSAttributedString(string: captions?.title.text ?? L.newSessionReview.itemTitle))
    }

    public override var accessibilityValue: String? {
        return TGUIKitAccessibility.spokenText(NSAttributedString(string: captions?.info.text ?? L.newSessionReview.itemText(session.device, session.location)))
    }
}


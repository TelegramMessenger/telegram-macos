import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import RichTextEditorCore
import TelegramContext
import TelegramTheme
import InstantPageRendering
import LoomCore
import LoomUI

@available(macOS 12, *)
final class ButtonEditorSession {
    weak var context: (any AccountContextProtocol)?
    let initialButton: ButtonRef
    let pickerDisposable = MetaDisposable()
    let peerDisposable = MetaDisposable()
    var isOpen = true
    private var cached: (spec: RichTextEditorLoomLibrary.ButtonPreviewSpec, width: CGFloat, theme: ObjectIdentifier, layout: InstantPageV2Layout, pageTheme: InstantPageTheme)?

    init(context: any AccountContextProtocol, button: ButtonRef) {
        self.context = context
        self.initialButton = button
    }

    deinit {
        close()
    }

    func close() {
        isOpen = false
        pickerDisposable.dispose()
        peerDisposable.dispose()
    }

    func layout(spec: RichTextEditorLoomLibrary.ButtonPreviewSpec, width: CGFloat) -> (layout: InstantPageV2Layout, theme: InstantPageTheme, height: CGFloat)? {
        let width = max(40, width)
        let key = ObjectIdentifier(theme)
        let current: (layout: InstantPageV2Layout, theme: InstantPageTheme)
        if let cached, cached.spec == spec, cached.width == width, cached.theme == key {
            current = (cached.layout, cached.pageTheme)
        } else {
            let label = spec.label.isEmpty ? L.richTextEditor.buttonLabelPlaceholder : spec.label
            let action: ButtonAction
            switch spec.actionKind {
            case "url": action = .url("")
            case "copyText": action = .copyText("")
            case "userProfile": action = .userProfile(peerId: 0)
            case "disabled": action = .disabled
            default: action = initialButton.action
            }
            let color: ButtonColor?
            let isLink: Bool
            switch spec.style {
            case "primary": color = .primary; isLink = false
            case "danger": color = .danger; isLink = false
            case "success": color = .success; isLink = false
            case "link": color = initialButton.color; isLink = true
            default: color = nil; isLink = false
            }
            let page = InstantPage(
                blocks: [.buttonRow(alignment: .center, buttons: [InstantPageButton(
                    text: .plain(label),
                    action: replyMarkupButtonAction(from: action),
                    color: replyMarkupColor(from: color),
                    isLink: isLink
                )])],
                media: [:], isComplete: true, rtl: false, url: "", views: nil
            )
            let pageTheme = ChatInstantPageTheme.buildInstantPageTheme(for: theme, isIncoming: true, isBubbled: false)
            let layout = layoutInstantPageV2(webpage: RichTextEditorLoomLibrary.webpage(page), instantPage: page, boundingWidth: width, horizontalInset: 0, theme: pageTheme)
            cached = (spec, width, key, layout, pageTheme)
            current = (layout, pageTheme)
        }
        let height = current.layout.items.map { $0.frame.maxY }.max() ?? current.layout.contentSize.height
        return (current.layout, current.theme, height)
    }
}

@available(macOS 12, *)
final class RichTextButtonPreviewControl: LoomNativeControl {
    private let container: RichTextButtonPreviewView

    var view: NSView { container }

    init(session: ButtonEditorSession) {
        container = RichTextButtonPreviewView(session: session)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if let spec = RichTextEditorLoomLibrary.parseButtonPreviewSpec(element.style.image) {
            container.spec = spec
        }
    }
}

@available(macOS 12, *)
private final class RichTextButtonPreviewView: View {
    private let session: ButtonEditorSession
    private let rich = InstantPageV2View(frame: .zero)
    private var applied: (spec: RichTextEditorLoomLibrary.ButtonPreviewSpec, width: CGFloat, theme: ObjectIdentifier)?

    var spec: RichTextEditorLoomLibrary.ButtonPreviewSpec? {
        didSet {
            guard spec != oldValue else { return }
            needsLayout = true
        }
    }

    init(session: ButtonEditorSession) {
        self.session = session
        super.init(frame: .zero)
        rich.context = session.context
        addSubview(rich)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        guard frame.width > 0, let spec, let current = session.layout(spec: spec, width: frame.width) else { return }
        let key = (spec: spec, width: frame.width, theme: ObjectIdentifier(theme))
        if applied?.spec != key.spec || applied?.width != key.width || applied?.theme != key.theme {
            applied = key
            rich.update(layout: current.layout, theme: current.theme)
        }
        rich.frame = NSMakeRect(0, 0, max(40, frame.width), current.height)
    }
}

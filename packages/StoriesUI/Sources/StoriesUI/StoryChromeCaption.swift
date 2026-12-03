import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import ColorPalette
import ChatHistoryModel
import InlineStickers
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import Localization

struct StoryChromeRepostContent: Equatable {
    let name: NSAttributedString
    let storyId: StoryId?
    let hasSecondary: Bool
    let hasTertiary: Bool

    init(forwardInfo: EngineStoryItem.ForwardInfo, context: any AccountContextProtocol) {
        let colors: PeerNameColor?
        let nameText: String
        let forwardPeer: Peer?
        let storyId: StoryId?
        switch forwardInfo {
        case let .known(peer, id, _):
            colors = peer._asPeer().namePeerColor
            forwardPeer = peer._asPeer()
            nameText = peer._asPeer().compactDisplayTitle
            storyId = StoryId(peerId: peer.id, id: id)
        case let .unknown(name, _):
            colors = nil
            forwardPeer = nil
            nameText = name
            storyId = nil
        }

        let nameAttr = NSMutableAttributedString()
        if let forwardPeer = forwardPeer {
            if forwardPeer.isChannel {
                nameAttr.insert(.embedded(name: "Icon_Reply_Channel", color: NSColor(rgb: 0xffffff), resize: false), at: 0)
            } else if forwardPeer.isUser {
                nameAttr.insert(.embedded(name: "Icon_Reply_User", color: NSColor(rgb: 0xffffff), resize: false), at: 0)
            } else {
                nameAttr.append(.embedded(name: "Icon_Reply_Group", color: NSColor(rgb: 0xffffff), resize: false))
            }
        } else {
            nameAttr.insert(.embedded(name: "Icon_Reply_User", color: NSColor(rgb: 0xffffff), resize: false), at: 0)
        }
        nameAttr.append(string: nameText, color: NSColor.white, font: .normal(.text))

        self.name = nameAttr
        self.storyId = storyId
        if let colors = colors {
            let value = context.peerNameColors.get(colors)
            self.hasSecondary = value.secondary != nil
            self.hasTertiary = value.tertiary != nil
        } else {
            self.hasSecondary = false
            self.hasTertiary = false
        }
    }
}

struct StoryChromeRepostLayout: Equatable {
    static let labelInset: CGFloat = 15
    static let tallHeight: CGFloat = 36
    static let shortHeight: CGFloat = 20

    var width: CGFloat = 0
    var height: CGFloat = 0
    var y: CGFloat = 0
    var name: CGPoint = .zero
    var text: CGPoint = .zero
    var radius: CGFloat = 0

    static func labelWidth(storyWidth: CGFloat) -> CGFloat {
        max(1, storyWidth - 20 - labelInset)
    }

    static func make(nameSize: CGSize, textSize: CGSize, tall: Bool, containerTop: CGFloat, revealed: Bool) -> StoryChromeRepostLayout {
        var layout = StoryChromeRepostLayout()
        layout.height = tall ? tallHeight : shortHeight
        layout.width = max(6 + nameSize.width, 8 + textSize.width) + 5
        layout.y = containerTop - layout.height - (revealed ? 10 : 0)
        layout.name = CGPoint(x: 6, y: 2)
        layout.text = CGPoint(x: 8, y: layout.height - textSize.height - 3)
        layout.radius = tall ? CGFloat.cornerRadius : layout.height / 2
        return layout
    }
}

final class StoryChromeCaptionState {
    var metrics: StoryCaptionHostView.Metrics?
    var revealed = false
    var animated = false
    var hidden = false
    var width: CGFloat = -1
    var repost: StoryChromeRepostContent?
    var repostText = ""
    var repostTall = false
    var repostTextVisible = false
    let repostDisposable = MetaDisposable()

    deinit {
        repostDisposable.dispose()
    }
}

final class StoryCaptionControl: LoomNativeControl {
    private let host: StoryCaptionHostView

    init(host: StoryCaptionHostView) {
        self.host = host
    }

    var view: NSView {
        host
    }

    var followsAncestorOpacity: Bool {
        true
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}

extension StoryChromeView {
    var captionWidth: CGFloat {
        get { captionState.width }
        set { captionState.width = newValue }
    }

    func setCaption(_ metrics: StoryCaptionHostView.Metrics?, revealed: Bool, animated: Bool) {
        let state = captionState
        guard metrics != state.metrics || revealed != state.revealed else { return }
        state.metrics = metrics
        state.revealed = revealed
        state.animated = animated
        layoutCaption()
    }

    func setCaptionHidden(_ value: Bool, animated: Bool) {
        let state = captionState
        guard value != state.hidden else { return }
        state.hidden = value
        put("capui", .record(["hidden": .bool(value), "animated": .bool(animated)]))
        commit()
    }

    func setRepost(_ content: StoryChromeRepostContent?, arguments: StoryArguments?, animated: Bool) {
        let state = captionState
        guard content != state.repost else { return }
        state.repost = content
        state.repostDisposable.set(nil)
        guard let content else {
            layoutCaption()
            return
        }
        state.repostText = L.voiceOver.commonStory
        if let storyId = content.storyId, let arguments {
            state.repostTall = true
            state.repostTextVisible = true
            state.repostDisposable.set((arguments.loadForward(storyId).get() |> deliverOnMainQueue).start(next: { [weak self] item in
                guard let self else { return }
                let state = self.captionState
                if let item {
                    state.repostText = item.text
                }
                state.repostTextVisible = !(item?.text.isEmpty == true || item == nil)
                state.repostTall = state.repostTextVisible
                self.layoutCaption()
            }))
        } else {
            state.repostTall = false
            state.repostTextVisible = false
        }
        layoutCaption()
    }

    func layoutCaption() {
        let state = captionState
        guard let metrics = state.metrics else {
            put("cap", .record(["on": .bool(false)]))
            commit()
            return
        }
        let height = bounds.height
        let width = bounds.width
        var fields: [String: Value] = [:]
        fields["on"] = .bool(true)
        fields["revealed"] = .bool(state.revealed)
        fields["animated"] = .bool(state.animated)
        fields["h"] = .double(Double(metrics.height))
        fields["y"] = .double(Double(height - metrics.height))
        fields["shade"] = .string(state.revealed ? "#000000E6" : "#00000000")
        fields["media"] = .string(StoryChromeImages.captionMedia)
        fields["repost"] = repostRecord(containerTop: height - metrics.height, storyWidth: width)
        put("cap", .record(fields))
        commit()
    }

    private func accessibilityName(_ name: NSAttributedString, attachments: [NSRange]) -> String {
        let value = NSMutableString(string: name.string)
        for range in attachments.sorted(by: { $0.location > $1.location }) {
            value.deleteCharacters(in: range)
        }
        return (value as String).trimmingCharacters(in: .whitespaces)
    }

    private func repostRecord(containerTop: CGFloat, storyWidth: CGFloat) -> Value {
        let state = captionState
        guard let content = state.repost else {
            hub.layerMakers[StoryChromeImages.repostIconLayer] = nil
            hub.layerMakers[StoryChromeImages.repostDashLayer] = nil
            registry.unregister("repost.name")
            registry.unregister("repost.text")
            return .record(["on": .bool(false)])
        }
        let labelWidth = StoryChromeRepostLayout.labelWidth(storyWidth: storyWidth)
        var attachments: [(range: NSRange, value: Any)] = []
        let prepared = NSMutableAttributedString(attributedString: content.name)
        let full = NSRange(location: 0, length: content.name.length)
        content.name.enumerateAttribute(TextInputAttributes.embedded, in: full) { value, range, _ in
            guard let value else { return }
            attachments.append((range, value))
            prepared.removeAttribute(TextInputAttributes.embedded, range: range)
            prepared.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
        }
        let nameLayout = TextSystem.shapeAttributedText(prepared, maxWidth: labelWidth, alignment: .natural, lineLimit: 1)
        let textString = NSAttributedString.initialize(string: state.repostText, color: NSColor.white.withAlphaComponent(0.8), font: .normal(.text))
        let textLayout = TextSystem.shapeAttributedText(textString, maxWidth: labelWidth, alignment: .natural, lineLimit: 1)
        let layout = StoryChromeRepostLayout.make(nameSize: nameLayout?.size ?? .zero, textSize: textLayout?.size ?? .zero, tall: state.repostTall, containerTop: containerTop, revealed: state.revealed)

        var icon = ""
        var iconRect = CGRect.zero
        if let nameLayout, let attachment = attachments.first, let rect = nameLayout.embeddedRect(for: attachment.range), let item = attachment.value as? InlineStickerItem, case let .attribute(emoji) = item.source {
            icon = StoryChromeImages.repostIconLayer
            iconRect = rect.offsetBy(dx: layout.name.x, dy: layout.name.y)
            let context = self.context
            hub.layerMakers[icon] = { size, view in
                let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: size, textColor: NSColor(rgb: 0xffffff))
                layer.superview = view
                layer.isPlayable = true
                return layer
            }
        } else {
            hub.layerMakers[StoryChromeImages.repostIconLayer] = nil
        }

        let border = state.repostTextVisible
        let hasSecondary = content.hasSecondary
        let hasTertiary = content.hasTertiary
        hub.layerMakers[StoryChromeImages.repostDashLayer] = { size, _ in
            let layer = DashLayer()
            layer.colors = PeerNameColors.Colors(main: NSColor(0xffffff), secondary: hasSecondary ? NSColor(0xffffff, 0) : nil, tertiary: hasTertiary ? NSColor(0xffffff, 0) : nil)
            layer.frame = CGRect(origin: .zero, size: size)
            return layer
        }

        let nameSpans = spans(nameLayout, text: prepared.string, key: "repost.name")
        let textSpans = spans(state.repostTextVisible ? textLayout : nil, text: state.repostText, key: "repost.text")

        var fields: [String: Value] = [:]
        fields["on"] = .bool(true)
        fields["y"] = .double(Double(layout.y))
        fields["w"] = .double(Double(layout.width))
        fields["h"] = .double(Double(layout.height))
        fields["radius"] = .double(Double(layout.radius))
        fields["border"] = .bool(border)
        fields["dash"] = .string(StoryChromeImages.repostDashLayer)
        fields["icon"] = .string(icon)
        fields["ix"] = .double(Double(iconRect.minX))
        fields["iy"] = .double(Double(iconRect.minY))
        fields["iw"] = .double(Double(iconRect.width))
        fields["ih"] = .double(Double(iconRect.height))
        fields["nameSpans"] = nameSpans
        fields["textOn"] = .bool(state.repostTextVisible)
        fields["textSpans"] = textSpans
        fields["textX"] = .double(Double(layout.text.x))
        fields["textY"] = .double(Double(layout.text.y))
        fields["label"] = .string(accessibilityName(content.name, attachments: attachments.map(\.range)))
        return .record(fields)
    }
}

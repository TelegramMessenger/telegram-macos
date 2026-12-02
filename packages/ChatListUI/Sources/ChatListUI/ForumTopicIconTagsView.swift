import ChatUI
import Cocoa
import InlineStickerLayer
import Postbox
import SwiftSignalKit
import TelegramContext
import InlineStickers
import TelegramTheme
import TelegramUtils
import TGUIKit

final class ForumTopicIconTagsView: View {
    static let height: CGFloat = 40
    private let scrollView = HorizontalScrollView(frame: .zero)
    private let documentView = View(frame: .zero)
    private var buttons: [(fileId: Int64, button: Control, badge: SearchEmojiTagBadge)] = []
    private var selectedFileId: Int64?
    private let selectionChanged: (Int64?) -> Void

    static func loadIcons(context: any AccountContextProtocol, peerId: PeerId) -> Signal<[Int64], NoError> {
        return context.engine.messages.requestForumTopics(peerId: peerId, limit: 20)
        |> map { Array(($0.topIconEmojiIds ?? []).uniqueElements.prefix(5)) }
        |> `catch` { _ -> Signal<[Int64], NoError> in .single([]) }
        |> deliverOnMainQueue
    }

    init(context: any AccountContextProtocol, fileIds: [Int64], selectionChanged: @escaping (Int64?) -> Void) {
        self.selectionChanged = selectionChanged
        super.init(frame: .zero)

        scrollView.drawsBackground = false
        scrollView.background = .clear
        scrollView.hasHorizontalScroller = false
        scrollView.documentView = documentView
        addSubview(scrollView)

        let width = SearchEmojiTagBadge.width(count: nil)
        let badgeHeight = SearchEmojiTagBadge.height
        for fileId in fileIds {
            let button = Control(frame: NSMakeRect(0, 0, width, Self.height))
            let badge = SearchEmojiTagBadge(frame: NSMakeRect(0, (Self.height - badgeHeight) / 2, width, badgeHeight))
            button.addSubview(badge)

            let emoji = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: SearchEmojiTagBadge.emojiSize, playPolicy: .framesCount(1))
            badge.updateEmoji(emoji, isLite: TelegramUtilsHooks.shared.isLite(.emoji), animated: false)

            button.scaleOnClick = true
            button.set(cursor: .pointingHand, for: .Hover)
            button.set(handler: { [weak self] _ in
                guard let self else {
                    return
                }
                self.selectedFileId = self.selectedFileId == fileId ? nil : fileId
                self.updateColors(theme)
                self.selectionChanged(self.selectedFileId)
            }, for: .Click)
            documentView.addSubview(button)
            buttons.append((fileId, button, badge))
        }
        updateColors(theme)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateColors(_ theme: TelegramPresentationTheme) {
        let unselectedFill = theme.colors.isDark ? NSColor(white: 1.0, alpha: 0.1) : theme.colors.grayBackground
        for (fileId, button, badge) in buttons {
            let selected = selectedFileId == fileId
            button.isSelected = selected
            badge.update(count: nil, fillColor: selected ? theme.colors.accent : unselectedFill)
        }
    }

    override func layout() {
        super.layout()
        scrollView.frame = bounds
        var x: CGFloat = 10
        for (_, button, _) in buttons {
            button.setFrameOrigin(NSMakePoint(x, 0))
            x += button.frame.width + 9
        }
        documentView.frame = NSMakeRect(0, 0, max(bounds.width, x + 1), bounds.height)
    }
}

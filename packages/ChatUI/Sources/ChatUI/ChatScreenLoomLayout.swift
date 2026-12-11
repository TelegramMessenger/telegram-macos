import Cocoa
import InputDataUI
import LoomCore

final class ChatScreenLoomLayout {
    struct Nav: Equatable {
        var on: Bool
        var badge: Bool
    }

    struct Input: Equatable {
        private static let shape = LoomShape.of(sorted: [
            "barHeight", "h", "headerHeight", "inputHeight", "inset", "mentions", "mentionsBadge",
            "navInputHeight", "overflow", "pollVotes", "pollVotesBadge", "progress", "progressDx",
            "reactions", "reactionsBadge", "scrollerBadge", "scrollerHidden", "selection",
            "shadowWidth", "shadowX", "themeSelector", "tolerance", "w", "windowHeight",
        ])

        var width: CGFloat
        var height: CGFloat
        var tolerance: CGFloat
        var inputHeight: CGFloat
        var themeSelector: Bool
        var overflow: CGFloat
        var barHeight: CGFloat
        var headerHeight: CGFloat
        var inset: CGFloat
        var windowHeight: CGFloat
        var shadowX: CGFloat
        var shadowWidth: CGFloat
        var selection: CGFloat
        var navInputHeight: CGFloat
        var scrollerHidden: Bool
        var scrollerBadge: Bool
        var mentions: Nav
        var reactions: Nav
        var pollVotes: Nav
        var progress: Bool
        var progressDx: CGFloat

        var value: Value {
            .record(LoomRecord(shape: Self.shape, values: [
                .double(Double(barHeight)),
                .double(Double(height)),
                .double(Double(headerHeight)),
                .double(Double(inputHeight)),
                .double(Double(inset)),
                .bool(mentions.on),
                .bool(mentions.badge),
                .double(Double(navInputHeight)),
                .double(Double(overflow)),
                .bool(pollVotes.on),
                .bool(pollVotes.badge),
                .bool(progress),
                .double(Double(progressDx)),
                .bool(reactions.on),
                .bool(reactions.badge),
                .bool(scrollerBadge),
                .bool(scrollerHidden),
                .double(Double(selection)),
                .double(Double(shadowWidth)),
                .double(Double(shadowX)),
                .bool(themeSelector),
                .double(Double(tolerance)),
                .double(Double(width)),
                .double(Double(windowHeight)),
            ]))
        }
    }

    struct Frames: Equatable {
        let history: NSRect
        let input: NSRect
        let wallpaper: NSRect
        let edgeTop: NSRect
        let edgeTopBlur: NSRect
        let edgeBottom: NSRect
        let edgeBottomBlur: NSRect
        let scroller: NSRect
        let mentions: NSRect?
        let reactions: NSRect?
        let pollVotes: NSRect?
        let progress: NSRect?
    }

    private let slotLayout: ChatLoomSlotLayout
    private var last: (input: Input, frames: Frames)?

    var onChange: (() -> Void)?

    init?(environment: LoomUIEnvironment? = nil) {
        guard let slotLayout = ChatLoomSlotLayout(screenID: "chat.screen.layout", environment: environment) else { return nil }
        self.slotLayout = slotLayout
        slotLayout.onChange = { [weak self] in
            self?.last = nil
            self?.onChange?()
        }
    }

    func frames(_ input: Input) -> Frames? {
        if let last, last.input == input {
            return last.frames
        }
        guard let frames: Frames = slotLayout.resolve(input: input.value, size: CGSize(width: max(0, input.width), height: 16384), extract: { slots in
            guard let history = slots["history"],
                  let inputFrame = slots["input"],
                  let wallpaper = slots["wallpaper"],
                  let edgeTop = slots["edge.top"],
                  let edgeTopBlur = slots["edge.top.blur"],
                  let edgeBottom = slots["edge.bottom"],
                  let edgeBottomBlur = slots["edge.bottom.blur"],
                  let scroller = slots["nav.scroller"] else { return nil }
            return Frames(
                history: history,
                input: inputFrame,
                wallpaper: wallpaper,
                edgeTop: edgeTop,
                edgeTopBlur: edgeTopBlur,
                edgeBottom: edgeBottom,
                edgeBottomBlur: edgeBottomBlur,
                scroller: scroller,
                mentions: slots["nav.mentions"],
                reactions: slots["nav.reactions"],
                pollVotes: slots["nav.pollVotes"],
                progress: slots["progress"]
            )
        }) else { return nil }
        last = (input, frames)
        return frames
    }
}

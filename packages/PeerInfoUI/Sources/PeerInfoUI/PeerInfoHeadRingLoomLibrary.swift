import Cocoa
import TGUIKit
import SwiftSignalKit
import AvatarUI
import TelegramTheme
import LoomCore
import LoomUI

struct PeerInfoHeadRingColors: Equatable {
    var basic: [NSColor]
    var close: [NSColor]
    var stream: [NSColor]

    static let `default` = PeerInfoHeadRingColors(basic: [NSColor(rgb: 0x34C76F), NSColor(rgb: 0x3DA1FD)], close: [NSColor(rgb: 0x7CD636), NSColor(rgb: 0x26B470)], stream: [NSColor(rgb: 0xFF3777), NSColor(rgb: 0xFF2D55)])
}

struct PeerInfoHeadRingStory: Equatable {
    var count: Int
    var unseen: Int
    var active: Bool
    var close: Bool
    var live: Bool
    var rounded: Bool
    var colors: PeerInfoHeadRingColors
    var seen: [NSColor]
    var lineWidth: CGFloat
    var seenWidth: CGFloat
}

struct PeerInfoHeadRingInput: Equatable {
    var ring: CGFloat
    var story: PeerInfoHeadRingStory?
    var ringVisible: Bool
    var loading: Bool
    var animated: Bool
}

final class PeerInfoHeadRingLoading {
    private let statuses = Bag<Disposable>()
    var changed: (() -> Void)?
    var scheduleDelayed: (@escaping () -> Void) -> Void = { block in
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: block)
    }

    var isLoading: Bool {
        !statuses.isEmpty
    }

    func push(_ signal: Signal<Never, NoError>) -> Disposable {
        let disposable = MetaDisposable()
        let statuses = self.statuses
        for d in statuses.copyItems() {
            d.dispose()
        }
        statuses.removeAll()
        let index = statuses.add(disposable)
        scheduleDelayed { [weak self] in
            self?.changed?()
        }
        disposable.set(signal.start(completed: { [weak self] in
            Queue.mainQueue().async {
                statuses.remove(index)
                if statuses.isEmpty {
                    self?.changed?()
                }
            }
        }))
        return ActionDisposable { [weak self] in
            statuses.get(index)?.dispose()
            statuses.remove(index)
            if statuses.isEmpty {
                self?.changed?()
            }
        }
    }

    func cancel() {
        for d in statuses.copyItems() {
            d.dispose()
        }
        statuses.removeAll()
    }

    deinit {
        cancel()
    }
}

enum PeerInfoHeadRingLoomLibrary {
    static func colors(profile: (main: NSColor, secondary: NSColor?)?, monochrome: Bool, accent: NSColor, muted: NSColor) -> PeerInfoHeadRingColors {
        if monochrome {
            return PeerInfoHeadRingColors(basic: [accent, muted], close: [muted, accent], stream: [accent, accent])
        }
        if let profile {
            let values: [NSColor] = [profile.main.lighter(), profile.secondary ?? profile.main.lighter().withAlphaComponent(0.8)]
            return PeerInfoHeadRingColors(basic: values, close: values, stream: PeerInfoHeadRingColors.default.stream)
        }
        return .default
    }

    static func story(_ component: AvatarStoryIndicatorComponent, colors: PeerInfoHeadRingColors) -> PeerInfoHeadRingStory {
        let palette = component.theme.colors
        let seen: [NSColor] = palette.isDark ? [palette.grayText.withAlphaComponent(0.5), palette.grayText.withAlphaComponent(0.5)] : [NSColor(rgb: 0xD8D8E1), NSColor(rgb: 0xD8D8E1)]
        return PeerInfoHeadRingStory(
            count: component.counters?.totalCount ?? 0,
            unseen: component.counters?.unseenCount ?? 0,
            active: component.hasUnseen,
            close: component.hasUnseenCloseFriendsItems,
            live: component.hasLiveItems,
            rounded: component.isRoundedRect,
            colors: colors,
            seen: seen,
            lineWidth: component.activeLineWidth,
            seenWidth: component.inactiveLineWidth
        )
    }

    static func hex(_ color: NSColor) -> String {
        color.loomSRGBHex(uppercase: false, fallback: "#00000000")
    }

    private static func list(_ colors: [NSColor]) -> Value {
        .list(colors.map { .string(hex($0)) })
    }

    private static let shape = LoomShapeBuilder(["active", "animated", "close", "closeColors", "colors", "count", "lineWidth", "live", "liveColors", "loading", "ring", "ringVisible", "rounded", "seen", "seenWidth", "story", "unseen"])

    static func record(_ input: PeerInfoHeadRingInput) -> Value {
        let story = input.story
        return shape.make([
            .bool(story?.active ?? false),
            .bool(input.animated),
            .bool(story?.close ?? false),
            list(story?.colors.close ?? []),
            list(story?.colors.basic ?? []),
            .double(Double(story?.count ?? 0)),
            .double(Double(story?.lineWidth ?? 2)),
            .bool(story?.live ?? false),
            list(story?.colors.stream ?? []),
            .bool(input.loading),
            .double(Double(input.ring)),
            .bool(input.ringVisible),
            .bool(story?.rounded ?? false),
            list(story?.seen ?? []),
            .double(Double(story?.seenWidth ?? 1)),
            .bool(story != nil),
            .double(Double(story?.unseen ?? 0)),
        ])
    }

    static func photoFrame(legacy: NSRect, inset: CGFloat?) -> NSRect {
        guard let inset else { return legacy }
        return legacy.insetBy(dx: inset, dy: inset)
    }
}

import Cocoa
import TGUIKit
import SwiftSignalKit
import AvatarUI
import TelegramTheme
import LoomCore
import LoomUI

struct PeerInfoHeadRingStory: Equatable {
    var count: Int?
    var unseen: Int?
    var active: Bool
    var close: Bool
    var live: Bool
    var rounded: Bool
    var monochrome: Bool
    var accent: NSColor
    var muted: NSColor
    var profileMain: NSColor?
    var profileSecondary: NSColor?
    var profileFallback: NSColor?
    var dark: Bool
    var dimmedGray: NSColor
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
    static func story(_ component: AvatarStoryIndicatorComponent, profile: (main: NSColor, secondary: NSColor?)?,
                      monochrome: Bool, accent: NSColor, muted: NSColor) -> PeerInfoHeadRingStory {
        let palette = component.theme.colors
        let profileMain = profile?.main.lighter()
        return PeerInfoHeadRingStory(
            count: component.counters?.totalCount,
            unseen: component.counters?.unseenCount,
            active: component.hasUnseen,
            close: component.hasUnseenCloseFriendsItems,
            live: component.hasLiveItems,
            rounded: component.isRoundedRect,
            monochrome: monochrome,
            accent: accent,
            muted: muted,
            profileMain: profileMain,
            profileSecondary: profile?.secondary,
            profileFallback: profileMain?.withAlphaComponent(0.8),
            dark: palette.isDark,
            dimmedGray: palette.grayText.withAlphaComponent(0.5),
            lineWidth: component.activeLineWidth,
            seenWidth: component.inactiveLineWidth
        )
    }

    static func hex(_ color: NSColor) -> String {
        color.loomSRGBHex(uppercase: false, fallback: "#00000000")
    }

    private static let ringShape = LoomShapeBuilder(["animated", "loading", "ring", "ringVisible", "story"])
    private static let storyShape = LoomShapeBuilder([
        "accent", "active", "close", "count", "dark", "dimmedGray", "lineWidth", "live", "monochrome", "muted",
        "profileFallback", "profileMain", "profileSecondary", "rounded", "seenWidth", "unseen",
    ])

    static func record(_ input: PeerInfoHeadRingInput) -> Value {
        ringShape.make([
            .bool(input.animated),
            .bool(input.loading),
            .double(Double(input.ring)),
            .bool(input.ringVisible),
            input.story.map(storyRecord) ?? .null,
        ])
    }

    private static func storyRecord(_ story: PeerInfoHeadRingStory) -> Value {
        storyShape.make([
            .string(hex(story.accent)),
            .bool(story.active),
            .bool(story.close),
            story.count.map { .double(Double($0)) } ?? .null,
            .bool(story.dark),
            .string(hex(story.dimmedGray)),
            .double(Double(story.lineWidth)),
            .bool(story.live),
            .bool(story.monochrome),
            .string(hex(story.muted)),
            story.profileFallback.map { .string(hex($0)) } ?? .null,
            story.profileMain.map { .string(hex($0)) } ?? .null,
            story.profileSecondary.map { .string(hex($0)) } ?? .null,
            .bool(story.rounded),
            .double(Double(story.seenWidth)),
            story.unseen.map { .double(Double($0)) } ?? .null,
        ])
    }

    static func photoFrame(legacy: NSRect, inset: CGFloat?) -> NSRect {
        guard let inset else { return legacy }
        return legacy.insetBy(dx: inset, dy: inset)
    }
}

import Colors
import Foundation
import LoomCore
import LoomUI
import LottiePlayer
import PlatformServices

public final class MenuIconPlayer {
    private let sticker: LocalAnimatedSticker
    private let frames: MenuIconFrames
    private let playsOnHover: () -> Bool
    private let player = LottieLayerPlayer(frame: CGRect(origin: .zero, size: menuIconSize))
    private var color: PlatformColor?
    private var hot = false

    public var layer: SimpleLayer { player.layer }

    public init(_ sticker: LocalAnimatedSticker, frames: MenuIconFrames, playsOnHover: @escaping () -> Bool) {
        (self.sticker, self.frames, self.playsOnHover) = (sticker, frames, playsOnHover)
    }

    public func load(_ color: PlatformColor, scale: Int) {
        self.color = color
        player.set(nil)
        player.layer.contents = sticker.menuIcon(color, scale: scale)
        guard player.layer.contents == nil else { return }
        frames.load(sticker, color: color, scale: scale) { [weak self] image in
            guard let self, player.animation == nil, self.color == color else { return }
            player.layer.contents = image
        }
    }

    public func update(hot: Bool, color: PlatformColor, scale: Int) {
        defer { self.hot = hot }
        guard hot, !self.hot, playsOnHover(), sticker.skinMenuIcon == nil else { return }
        if player.animation != nil {
            if player.currentState != .playing { player.playAgain() }
        } else if let animation = frames.animation(sticker, color: color, scale: scale) {
            player.layer.contents = nil
            player.set(animation.withUpdatedPolicy(.once), saveContext: true)
        }
    }
}

final class LocalMenuIconLayer: LoomHostedArtwork, LoomHostedPlaybackLayer {
    private let icon: MenuIconPlayer
    private var shown: (color: PlatformColor, scale: CGFloat)?
    var onPlaybackEvent: ((Value) -> Void)?

    init(_ icon: MenuIconPlayer) {
        self.icon = icon
        let slot = SimpleLayer()
        slot.addSublayer(icon.layer)
        super.init(slot, playsMedia: false)
    }

    override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        let color = PlatformColor(theme.color(element.style.foreground, default: "text"))
        if shown?.color != color || shown?.scale != scale {
            shown = (color, scale)
            icon.load(color, scale: scale.animationScale)
        }
        icon.update(hot: element.style.image.hasSuffix(":hot"), color: color, scale: scale.animationScale)
    }
}

import Cocoa
import TGUIKit
import TelegramCore
import TelegramTheme
import TelegramContext
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit

public struct ProfileMusicTrack: Equatable {
    public let file: TelegramMediaFile
    public let playing: Bool

    public init(file: TelegramMediaFile, playing: Bool) {
        self.file = file
        self.playing = playing
    }
}

final class PeerInfoProfileMusic {
    static func height(colorful: Bool) -> CGFloat {
        return colorful ? 24 : 20
    }

    private var title: NSAttributedString?
    private var measuredWidth: CGFloat?
    private var textLayout: LoomHostTextLayout?
    private var compact = false
    private(set) var contentWidth: CGFloat = 0
    private var titleFont: NSFont = .semibold(.short)
    private var iconImage: CGImage?
    private var chevronImage: CGImage?
    private var loomGlass: PeerInfoLoomPillGlass?
    private var loomFill: NSColor = .clear
    private let playbackDisposable = MetaDisposable()
    private var playbackPeerId: PeerId?
    private weak var playbackContext: (any AccountContextProtocol)?
    private var playbackTrack: ProfileMusicTrack?
    private var renderTrack: (() -> Void)?
    private var barColor: String?
    var changed: (() -> Void)?

    deinit {
        playbackDisposable.dispose()
    }

    func update(file: TelegramMediaFile, primaryText: NSColor, secondaryText: NSColor, backgroundColor: NSColor, colorfull: Bool, compact: Bool, overPhoto: Bool) {
        loomGlass = compact ? PeerInfoLoomPillGlass(radius: 12, tint: overPhoto ? NSColor.black.withAlphaComponent(0.1) : (colorfull ? backgroundColor : nil), appearance: colorfull || overPhoto ? .forceDark : theme.appearance.glassAppearance) : nil
        loomFill = !compact && colorfull ? backgroundColor : .clear
        barColor = PeerInfoLoomRowsItem.hex(primaryText)
        renderTrack = { [weak self] in
            guard let self else { return }
            self.updateContent(file: self.playbackTrack?.file ?? file, primaryText: primaryText, secondaryText: secondaryText, colorfull: colorfull, compact: compact)
        }
        renderTrack?()
    }

    func bindPlayback(_ context: any AccountContextProtocol, peerId: PeerId) {
        guard playbackPeerId != peerId || playbackContext !== context else { return }
        playbackPeerId = peerId
        playbackContext = context
        playbackTrack = nil
        renderTrack?()
        playbackDisposable.set((PeerInfoUIHooks.shared.profileMusicTrack(context, peerId)
            |> deliverOnMainQueue
            |> distinctUntilChanged).start(next: { [weak self] track in
                guard let self else { return }
                self.playbackTrack = track
                self.renderTrack?()
                self.changed?()
            }))
    }

    private func updateContent(file: TelegramMediaFile, primaryText: NSColor, secondaryText: NSColor, colorfull: Bool, compact: Bool) {
        var t: String = "Unknown Track"
        var p: String = "Unknown Performer"

        self.compact = compact

        for attribute in file.attributes {
            if case let .Audio(_, _, title, performer, _) = attribute {
                if let title {
                    t = title
                }
                if let performer {
                    p = performer
                }
                break
            }
        }

        titleFont = colorfull ? .semibold(.short) : .semibold(.text)
        let attr = NSMutableAttributedString()
        attr.append(string: t, color: primaryText, font: titleFont)
        attr.append(string: " - ", color: secondaryText, font: colorfull ? .normal(.short) : .normal(.text))
        attr.append(string: p, color: secondaryText, font: colorfull ? .normal(.short) : .normal(.text))

        if title?.isEqual(to: attr) != true {
            title = attr
            measuredWidth = nil
        }
        contentWidth = (measureTitle(width: .greatestFiniteMagnitude)?.size.width ?? 0) + 44

        if compact {
            iconImage = generateImage(NSSize(width: 8, height: 12), contextGenerator: { size, context in
                context.clear(CGRect(origin: .zero, size: size))
                context.setFillColor(primaryText.cgColor)
                for (index, height) in [CGFloat(12), 8, 4].enumerated() {
                    let rect = CGRect(x: CGFloat(index) * 3, y: (12 - height) / 2, width: 2, height: height)
                    context.addPath(CGPath(roundedRect: rect, cornerWidth: 1, cornerHeight: 1, transform: nil))
                }
                context.fillPath()
            })
        } else {
            iconImage = TelegramThemeHooks.shared.image(.iconPeerMusicWaveform).precomposed(primaryText)
        }
        chevronImage = TelegramThemeHooks.shared.image(.iconPeerMusicChevron).precomposed(secondaryText)

    }

    private func measureTitle(width: CGFloat) -> LoomHostTextLayout? {
        if measuredWidth != width {
            measuredWidth = width
            textLayout = title.flatMap { PeerInfoLoomPillText.measure($0, width: width, alignment: .center) }
        }
        return textLayout
    }

    func record(size: CGSize, scale: CGFloat) -> PeerInfoLoomPillRecord {
        let outset: CGFloat = 0
        let iconSize = iconImage?.backingSize ?? .zero
        let iconFrame: NSRect
        var record: PeerInfoLoomPillRecord
        if compact {
            let textLayout = measureTitle(width: max(1, size.width - 44))
            let textSize = textLayout?.size ?? .zero
            iconFrame = NSRect(x: 14, y: ((size.height - iconSize.height) / 2).rounded(), width: iconSize.width, height: iconSize.height)
            let textFrame = NSRect(x: 30, y: ((size.height - textSize.height) / 2).rounded(), width: textSize.width, height: textSize.height)
            record = PeerInfoPillLoomLibrary.record(
                size: size,
                texts: [PeerInfoLoomPillText(layout: textLayout, frame: textFrame)],
                images: [PeerInfoLoomPillImage(name: "musicBars", image: iconImage, frame: iconFrame)],
                glass: loomGlass, fill: .clear, label: title?.string ?? "", outset: outset)
        } else {
            let textLayout = measureTitle(width: max(1, size.width - 60))
            let textSize = textLayout?.size ?? .zero
            let chevronSize = chevronImage?.backingSize ?? .zero
            let containerWidth = iconSize.width + textSize.width + chevronSize.width + 6
            let originX = ((size.width - containerWidth) / 2).rounded()
            iconFrame = NSRect(x: originX, y: ((size.height - iconSize.height) / 2).rounded(), width: iconSize.width, height: iconSize.height)
            let textY: CGFloat
            if let origin = textLayout?.origins.first {
                let glyphCenter = origin.y - (titleFont.ascender + titleFont.descender) / 2
                textY = floorToScreenPixels(scale, size.height / 2 - glyphCenter)
            } else {
                textY = ((size.height - textSize.height) / 2).rounded()
            }
            let textFrame = NSRect(x: iconFrame.maxX + 3, y: textY, width: textSize.width, height: textSize.height)
            let chevronFrame = NSRect(x: textFrame.maxX + 3, y: ((size.height - chevronSize.height) / 2).rounded(), width: chevronSize.width, height: chevronSize.height)
            record = PeerInfoPillLoomLibrary.record(
                size: size,
                texts: [PeerInfoLoomPillText(layout: textLayout, frame: textFrame)],
                images: [PeerInfoLoomPillImage(name: "musicWaveform", image: iconImage, frame: iconFrame),
                         PeerInfoLoomPillImage(name: "musicChevron", image: chevronImage, frame: chevronFrame)],
                glass: nil, fill: loomFill, label: title?.string ?? "", outset: outset, radius: 0)
        }
        if playbackTrack?.playing == true, let barColor {
            record.data["playingMusic"] = ["x": .double(iconFrame.midX.rounded() - 4), "y": .double(iconFrame.midY.rounded() - 4), "color": .string(barColor)]
        }
        return record
    }
}

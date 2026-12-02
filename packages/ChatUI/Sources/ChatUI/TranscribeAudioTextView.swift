import Foundation
import TGUIKit
import TelegramMedia
import Cocoa
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import TelegramMediaResources
import InAppSettings
import Localization
import ColorPalette
import MessageUtils
import FoundationUtils
import LocalAnimations
import InputTextView
import ChatHistoryModel

public final class TranscribeAudioTextView : View {
    private let textView = FoldingTextView(frame: .zero)
    private var lottiePlayer: LottiePlayerView?
    private var transcriptData: ChatMediaVoiceLayoutParameters.TranscribeData?
    private var highlightedRange: NSRange?
    private var highlights: [CALayer] = []
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(textView)
    }

    var textViews: [TextView] {
        return textView.textViews
    }

    public override func layout() {
        super.layout()
        self.updateLayout(size: frame.size, transition: .immediate)
    }


    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: textView, frame: textView.frame.size.bounds)
        updateDots(size: size, transition: transition)
    }

    private func updateDots(size: NSSize, transition: ContainedViewLayoutTransition) {
        if let last = textView.textLayouts.last?.lines.last {
            if let view = lottiePlayer {
                let x: CGFloat
                if last.frame.maxX + view.frame.width > size.width {
                    x = -3
                } else {
                    x = last.frame.maxX
                }
                transition.updateFrame(view: view, frame: CGRect(origin: CGPoint(x: x, y: size.height - view.frame.height + 1), size: view.frame.size))
            }
        }
    }

    func updatePlaybackHighlight(at time: TimeInterval?) {
        let range = time.flatMap { time in
            transcriptData?.timedWords.last(where: { $0.start <= time && time < $0.end })?.range
        }
        guard highlightedRange != range else { return }
        highlightedRange = range
        highlights.forEach { $0.removeFromSuperlayer() }
        highlights.removeAll()
        guard let range, let data = transcriptData, let layout = data.text,
              range.location >= 0, range.location <= layout.attributedString.length,
              range.length > 0, range.length <= layout.attributedString.length - range.location else { return }

        for (view, blockRange) in zip(textView.textViews, layout.blockRanges) {
            guard let overlap = range.intersection(blockRange), overlap.length > 0,
                  let textLayout = view.textLayout else { continue }
            let localRange = NSRange(location: overlap.location - blockRange.location, length: overlap.length)
            let (origin, image) = textLayout.generateBlock(for: localRange, backgroundColor: data.fontColor.withAlphaComponent(0.18))
            guard let image else { continue }
            let highlight = SimpleLayer(frame: CGRect(origin: origin, size: image.backingSize))
            highlight.contents = image
            view.layer?.insertSublayer(highlight, at: 0)
            highlights.append(highlight)
        }
    }

    public func update(data: ChatMediaVoiceLayoutParameters.TranscribeData, animated: Bool) {
        updatePlaybackHighlight(at: nil)
        transcriptData = data
        if let textLayout = data.text {
            textView.update(layout: textLayout, animated: animated, appendingAnimationView: data.isPending ? lottiePlayer : nil)
        }

        let size = data.dotsSize
        if data.isPending, let dataSize = data.size {
            let current: LottiePlayerView
            if let view = lottiePlayer ?? textView.appendingAnimationView {
                current = view
            } else {
                current = LottiePlayerView()
                current.setFrameSize(size)
                self.lottiePlayer = current
                addSubview(current)

                if animated {
                    current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
                let animation = LocalAnimatedSticker.voice_dots
                if let compressed = animation.data {
                    let colors: [LottieColor] = [LottieColor(keyPath: "", color: data.fontColor)]
                    current.set(LottieAnimation(compressed: compressed, key: .init(key: .bundle("dots_\(animation.rawValue)"), size: size, colors: colors), playPolicy: .loop, colors: colors))
                }
            }
            updateDots(size: dataSize, transition: .immediate)
        } else if let view = lottiePlayer {
            self.lottiePlayer = nil
            performSubviewRemoval(view, animated: animated)
        }


    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

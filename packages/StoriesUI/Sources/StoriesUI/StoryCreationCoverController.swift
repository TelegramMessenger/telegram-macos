import AppKit
import AVFoundation
import ColorPalette
import Localization
import SwiftSignalKit
import TelegramMediaUtils
import TelegramTheme
import TGUIKit

final class StoryCreationCoverController: NSObject {
    private let cover: StoryCreationSubmission.VideoCover
    private let asset: AVComposition
    private let composition: AVVideoComposition
    private let generator: AVAssetImageGenerator
    private let stage = StoryCreationCoverView(frame: .zero)
    private let onSelect: (Double, CGImage) -> Void
    private let thumbnails = MetaDisposable()
    private var requestedTime: CMTime
    private var renderedFrame: (time: CMTime, image: CGImage)?
    private var rendering = false
    private var saving = false
    private var closing = false
    private var onDismiss: (() -> Void)?

    var view: NSView { stage }

    init?(cover: StoryCreationSubmission.VideoCover, position: Double, poster: CGImage?, onSelect: @escaping (Double, CGImage) -> Void) {
        guard let (asset, composition) = cover.makePreview() else { return nil }
        let duration = asset.duration.seconds
        guard duration.isFinite, duration > 0 else { return nil }
        self.cover = cover
        self.asset = asset
        self.composition = composition
        self.onSelect = onSelect
        self.generator = AVAssetImageGenerator(asset: asset)
        generator.videoComposition = composition
        generator.maximumSize = CGSize(width: 450, height: 800)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = .zero
        requestedTime = Self.frameTime(position, duration: duration)
        super.init()
        stage.timeline.update(duration: duration, trimStart: 0, trimEnd: duration, position: requestedTime.seconds)
        stage.setFrameImage(poster)
        stage.timeline.onSeek = { [weak self] in self?.seek($0) }
        stage.done.target = self
        stage.done.action = #selector(save)
        stage.cancel.target = self
        stage.cancel.action = #selector(cancel)
    }

    deinit {
        thumbnails.dispose()
        generator.cancelAllCGImageGeneration()
    }

    func present(onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        stage.animateIn()
        renderRequestedFrame()
        let signal = generateVideoScrubberThumbs(for: asset, composition: composition, size: CGSize(width: 24, height: 40), count: 10, gradually: true, blur: true)
        thumbnails.set((signal |> deliverOnMainQueue).start(next: { [weak self] images, _ in
            self?.stage.timeline.setThumbnails(images)
        }))
    }

    private static func frameTime(_ position: Double, duration: Double) -> CMTime {
        return CMTime(seconds: max(0, min(position, duration - 0.01)), preferredTimescale: 600)
    }

    private func seek(_ position: Double) {
        guard !saving, !closing else { return }
        requestedTime = Self.frameTime(position, duration: stage.timeline.duration)
        stage.error.isHidden = true
        renderRequestedFrame()
    }

    private func renderRequestedFrame() {
        guard !closing, !rendering, renderedFrame?.time != requestedTime else { return }
        let time = requestedTime
        rendering = true
        generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { [weak self, cover] _, image, _, result, _ in
            DispatchQueue.main.async { [weak self, cover] in
                withExtendedLifetime(cover) {
                    self?.didRender(time: time, image: result == .succeeded ? image : nil)
                }
            }
        }
    }

    private func didRender(time: CMTime, image: CGImage?) {
        guard !closing else { return }
        rendering = false
        guard time == requestedTime else {
            renderRequestedFrame()
            return
        }
        guard let image else {
            stage.error.isHidden = false
            saving = false
            stage.done.isEnabled = true
            stage.timeline.isEnabled = true
            return
        }
        renderedFrame = (time, image)
        stage.setFrameImage(image)
        if saving {
            finish(time: time, image: image)
        }
    }

    @objc func save() {
        guard !closing, !saving else { return }
        if let renderedFrame, renderedFrame.time == requestedTime {
            finish(time: renderedFrame.time, image: renderedFrame.image)
        } else {
            saving = true
            stage.error.isHidden = true
            stage.done.isEnabled = false
            stage.timeline.isEnabled = false
            renderRequestedFrame()
        }
    }

    private func finish(time: CMTime, image: CGImage) {
        onSelect(time.seconds, image)
        dismiss()
    }

    @objc func cancel() {
        dismiss()
    }

    private func dismiss() {
        guard !closing else { return }
        closing = true
        thumbnails.set(nil)
        generator.cancelAllCGImageGeneration()
        stage.animateOut { [weak self] in
            let completion = self?.onDismiss
            self?.onDismiss = nil
            completion?()
        }
    }
}

private final class StoryCreationCoverView: View {
    let timeline = VideoScrubberView(frame: .zero)
    let done = NSButton(title: strings().storyCreationCoverControllerSaveCover, target: nil, action: nil)
    let cancel = NSButton(title: strings().alertCancel, target: nil, action: nil)
    let error = NSTextField(labelWithString: strings().unknownError)
    private let title = NSTextField(labelWithString: strings().storyCreationCoverControllerStoryCover)
    private let preview = ImageView()
    private let gradient = CAGradientLayer()

    required init(frame: CGRect) {
        super.init(frame: frame)
        appearance = darkPalette.appearance
        preview.contentGravity = .resizeAspectFill
        preview.layer?.cornerRadius = StoryCreationView.previewCornerRadius
        preview.layer?.masksToBounds = true
        preview.layer?.backgroundColor = NSColor.black.cgColor
        gradient.colors = [NSColor.black.withAlphaComponent(0.64).cgColor, NSColor.clear.cgColor, NSColor.clear.cgColor, NSColor.black.withAlphaComponent(0.72).cgColor]
        gradient.locations = [0, 0.24, 0.68, 1]
        preview.layer?.addSublayer(gradient)
        title.alignment = .center
        title.textColor = .white
        error.alignment = .center
        error.font = .normal(12)
        error.textColor = .white
        error.isHidden = true
        timeline.isTrimmingEnabled = false
        timeline.isCoverSelection = true
        timeline.setAccessibilityLabel(title.stringValue)
        cancel.isBordered = false
        cancel.font = .normal(14)
        if #available(macOS 10.14, *) {
            cancel.contentTintColor = .white
        } else {
            cancel.attributedTitle = NSAttributedString(string: cancel.title, attributes: [
                .font: NSFont.normal(14),
                .foregroundColor: NSColor.white
            ])
        }
        done.isBordered = false
        done.wantsLayer = true
        done.layer?.cornerRadius = 22
        done.layer?.backgroundColor = theme.colors.accent.cgColor
        done.attributedTitle = NSAttributedString(string: done.title, attributes: [
            .font: NSFont.semibold(16),
            .foregroundColor: theme.colors.underSelectedColor
        ])
        for view in [preview, title, cancel, timeline, error, done] as [NSView] {
            addSubview(view)
        }
    }

    required convenience init?(coder: NSCoder) { return nil }

    override var acceptsFirstResponder: Bool { true }

    func setFrameImage(_ image: CGImage?) {
        preview.image = image
        timeline.setCoverFrame(image)
    }

    func animateIn() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for (view, offset) in [(timeline as NSView, 30.0), (done as NSView, 20.0), (title as NSView, 0.0), (cancel as NSView, 0.0)] {
            guard let layer = view.layer else { continue }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = layer.opacity
            fade.duration = 0.2
            layer.add(fade, forKey: "coverFade")
            let slide = CABasicAnimation(keyPath: "transform.translation.y")
            slide.isAdditive = true
            slide.fromValue = offset
            slide.toValue = 0
            slide.duration = 0.25
            slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(slide, forKey: "coverSlide")
        }
    }

    func animateOut(completion: @escaping () -> Void) {
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            completion()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 0
        } completionHandler: {
            completion()
        }
    }

    override func layout() {
        super.layout()
        preview.frame = StoryCreationView.editorPreviewFrame(in: bounds.size)
        let width = preview.frame.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = preview.bounds
        CATransaction.commit()
        let titleInset: CGFloat = 60
        cancel.frame = CGRect(x: 8, y: preview.frame.minY + 9, width: titleInset - 8, height: 34)
        title.font = .semibold(bounds.width < 250 ? 14 : 16)
        title.frame = CGRect(x: titleInset, y: cancel.frame.midY - 10, width: max(0, bounds.width - titleInset * 2), height: 20)
        timeline.frame = CGRect(x: preview.frame.minX + 16, y: preview.frame.maxY - VideoScrubberView.height - 14, width: max(1, width - 32), height: VideoScrubberView.height)
        error.frame = CGRect(x: timeline.frame.minX, y: timeline.frame.minY - 22, width: timeline.frame.width, height: 18)
        done.frame = CGRect(x: 16, y: preview.frame.maxY + 8, width: max(1, bounds.width - 32), height: 44)
    }
}

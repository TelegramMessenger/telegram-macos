import Cocoa
import AppAnalytics
import TGUIKit
import SwiftSignalKit
import ObjcUtils
import ModalAlerts
import InputDataUI
import Localization
import LoomCore
import LoomUI
import TelegramTheme
import Strings


private enum StoryRecordingOverlayState {
    case voice
    case video
    case fixed
}

private final class StoryRecordingLoom {
    static let imagePrefix = "storyRecording:"
    let store = StoryInputImageStore()
    private let images = LoomImagePipeline()
    private(set) var screen: LoomEmbeddedScreen?

    init(frame: NSRect, media: @escaping (String) -> LoomNativeControl?) {
        let store = self.store
        images.register(StoryRecordingLoom.imagePrefix) { name, _, _, deliver in
            deliver(store.image(name), true)
            return nil
        }
        guard let environment = InputDataUIHooks.shared.loomEnvironment(darkAppearance) else {
            return
        }
        screen = LoomEmbeddedScreen(
            .bundled(id: "stories.viewer.recording", bundle: .module),
            environment: environment,
            account: nil,
            frame: frame,
            images: images,
            media: { element, _ in
                media(element.style.image)
            }
        )
        screen?.view.autoresizingMask = [.width, .height]
        screen?.view.layer?.masksToBounds = false
    }

    func image(_ image: CGImage, key: String) -> [String: Value] {
        let name = StoryRecordingLoom.imagePrefix + key
        store.set(image, name: name)
        let size = image.backingSize
        return ["name": .string(name), "w": .double(Double(size.width)), "h": .double(Double(size.height))]
    }

    func publish(_ value: [String: Value]) {
        _ = screen?.handle("update", [.record(value)])
    }
}

private final class LockControl : View {
    private let loom: StoryRecordingLoom
    private var height: CGFloat = 50
    private var percent: CGFloat = 1

    required init(frame frameRect: NSRect) {
        loom = StoryRecordingLoom(frame: frameRect.size.bounds, media: { _ in nil })
        super.init(frame: frameRect)
        if let view = loom.screen?.view {
            addSubview(view)
        }
        publish()
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    fileprivate func update(height: CGFloat, percent: CGFloat) {
        self.height = height
        self.percent = percent
        publish()
    }

    private func publish() {
        let colors = darkAppearance.colors
        let icons = darkAppearance.icons
        let head = icons.chatOverlayLockerHeadRecording
        let body = icons.chatOverlayLockerBodyRecording
        let arrow = icons.chatOverlayLockArrowRecording
        func placed(_ image: CGImage, key: String, y: CGFloat) -> Value {
            var fields = loom.image(image, key: key)
            fields["x"] = .double(Double(round((frame.width - image.backingSize.width) / 2)))
            fields["y"] = .double(Double(y))
            return .record(fields)
        }
        loom.publish([
            "part": .string("lock"),
            "w": .double(Double(frame.width)),
            "h": .double(Double(frame.height)),
            "lock": .record([
                "h": .double(Double(height)),
                "percent": .double(Double(percent)),
                "bg": .string(colors.background.storyInputHex),
                "border": .string(colors.accent.storyInputHex),
                "head": placed(head, key: "lock.head", y: 4),
                "body": placed(body, key: "lock.body", y: floorToScreenPixels(backingScaleFactor, (30 - body.backingSize.height) / 2) + 3),
                "arrow": placed(arrow, key: "lock.arrow", y: 0),
            ]),
        ])
    }

    fileprivate func updatePercent(_ percent: CGFloat) {
        update(height: height, percent: percent)
    }
}

private class StoryRecorderOverlayView : Control {
    private let loom: StoryRecordingLoom
    private let playbackAudioLevelView: VoiceBlobView
    private var overlayState: StoryRecordingOverlayState = .voice
    private var circleColor: NSColor = darkAppearance.colors.accent
    private var previousTime: Date = Date()

    required init(frame frameRect: NSRect) {
        let blob = VoiceBlobView(
            frame: NSMakeRect(0, 0, frameRect.width, frameRect.height),
            maxLevel: 0.3,
            smallBlobRange: (0, 0),
            mediumBlobRange: (0.7, 0.8),
            bigBlobRange: (0.8, 0.9)
        )
        playbackAudioLevelView = blob
        let holder = StoryInputNativeHolder(view: blob)
        loom = StoryRecordingLoom(frame: frameRect.size.bounds, media: { name in
            name == "storyRecording:blob" ? holder : nil
        })
        super.init(frame: frameRect)
        layer?.cornerRadius = frameRect.width / 2
        backgroundColor = .clear
        if let view = loom.screen?.view {
            addSubview(view)
        }
        publish()
        playbackAudioLevelView.startAnimating()
    }

    private func publish() {
        let icons = darkAppearance.icons
        let icon: CGImage
        let label: String
        switch overlayState {
        case .voice:
            icon = icons.chatOverlayVoiceRecording
            label = L.voiceOver.chatRecordModeVoiceMessage
        case .video:
            icon = icons.chatOverlayVideoRecording
            label = L.voiceOver.chatRecordModeVideoMessage
        case .fixed:
            icon = icons.chatOverlaySendRecording
            label = L.voiceOver.messageContextSend
        }
        loom.publish([
            "part": .string("overlay"),
            "w": .double(Double(frame.width)),
            "h": .double(Double(frame.height)),
            "overlay": .record([
                "circle": .string(circleColor.storyInputHex),
                "label": .string(label),
                "icon": .record(loom.image(icon, key: "state.\(overlayState)")),
            ]),
        ])
    }

    fileprivate func updateState(_ overlayState: StoryRecordingOverlayState) {
        self.overlayState = overlayState
        updateInside()
    }

    func updatePeakLevel(_ peakLevel: Float) {
        let power = mappingRange(Double(peakLevel), 0.3, 3, 0, 1);
        if (Date().timeIntervalSinceNow - previousTime.timeIntervalSinceNow) > 0.2  {
            playbackAudioLevelView.updateLevel(CGFloat(power))
            self.previousTime = Date()
        }
    }

    func updateInside() {
        let color = mouseInside() ? darkAppearance.colors.accent : darkAppearance.colors.redUI
        circleColor = color
        publish()
        playbackAudioLevelView.setColor(color, animated: true)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

class StoryRecorderOverlayWindowController : NSObject {
    let window: Window
    private let parent: Window
    private let disposable = MetaDisposable()
    private var state: StoryRecordingOverlayState
    private var startMouseLocation: NSPoint = .zero
    private let lockWindow: Window
    private let arguments: StoryArguments
    private let focusView: NSView
    init(parent: Window, focusView: NSView, state: any StoryRecordingSession, arguments: StoryArguments) {
        self.parent = parent
        self.state = state.isAudio ? .voice : .video
        self.arguments = arguments
        self.focusView = focusView
        let size = NSMakeSize(120, 120)
        
        window = Window(contentRect: NSMakeRect(0, 0, size.width, size.height), styleMask: [], backing: .buffered, defer: true)
        window.backgroundColor = .clear
        window.contentView = StoryRecorderOverlayView(frame: NSMakeRect(0, 0, size.width, size.height))
        
        lockWindow = Window(contentRect: NSMakeRect(0, 0, 26, 50), styleMask: [], backing: .buffered, defer: true)
        lockWindow.contentView?.addSubview(LockControl(frame: NSMakeRect(0, 0, 26, 50)))
        lockWindow.backgroundColor = .clear
        super.init()
        self.view.updateState(self.state)
    }
    
    private var view: StoryRecorderOverlayView {
        return window.contentView as! StoryRecorderOverlayView
    }
    
    func stopAndSend() {
        if let recorder = arguments.interaction.presentation.inputRecording?.session {
            let analyticsContext = recorder.analyticsContext ?? Analytics.shared.unresolvedContext()
            let request = recorder.analyticsRecordingJourney?.prepareSubmission(via: .release)
            recorder.stop()
            let data = request?.observingPreparation(recorder.contextBoundData) ?? recorder.contextBoundData
            _ = data.start(next: { [weak chatSession = arguments.chatSession] medias in
                guard let chatSession else {
                    request?.end()
                    return
                }
                chatSession.sendRecordingMediaObserved(medias, analyticsContext: analyticsContext, request: request)
            })
            StoriesHooks.shared.closeStoryVideoRecorder()
        }
        arguments.interaction.resetRecording()
    }

    func stopAndCancel() {
        let proccess = { [weak self] in
            guard let `self` = self else {return}
            if let recorder = self.arguments.interaction.presentation.inputRecording?.session {
                recorder.analyticsRecordingJourney?.cancel()
                recorder.stop()
                recorder.dispose()
                StoriesHooks.shared.closeStoryVideoRecorder()
            }
            self.arguments.interaction.resetRecording()
        }
        if state == .fixed {
            arguments.interaction.presentation.inputRecording?.session.analyticsRecordingJourney?.step(.openConfirmation)
            let presentation = (arguments.interaction.presentation.inputRecording?.session.analyticsContext ?? Analytics.shared.unresolvedContext()).beginPresentation()
            verifyAlert_button(for: parent, information: L.chat.recordingCancel, ok: L.alert.discard, cancel: L.alert.no, successHandler: { _ in
                proccess()
            }, cancelHandler: { [weak self] in
                self?.arguments.interaction.presentation.inputRecording?.session.analyticsRecordingJourney?.step(.cancelConfirmation)
            }, onDeinit: {
                presentation.end()
            })
        } else {
            proccess()
        }
    }
    
    var minX: CGFloat {
        let wrect = focusView.convert(self.focusView.bounds, to: nil)
        let rect = self.parent.convertToScreen(wrect)
        return rect.minX - window.frame.width / 2
    }
    
    var minY: CGFloat {
        let wrect = focusView.convert(self.focusView.bounds, to: nil)
        let rect = self.parent.convertToScreen(wrect)
        return rect.minY - window.frame.width / 2 + 1
    }
    
    private func moveWindow() -> Void {
        let location = window.mouseLocationOutsideOfEventStream
        let defaultY = self.minY
        window.setFrameOrigin(NSMakePoint(minX, max(window.frame.minY - (startMouseLocation.y - location.y), defaultY)))
        let dif = window.frame.minY - defaultY
        let maxDif: CGFloat = 100
        if dif > maxDif {
            hold(animated: false)
        } else {
            let view = self.lockControl
            let dh: CGFloat = 50
            let dm: CGFloat = 30
            let percent = 1.0 - dif / 100
            let h = max(dm, min(dh, dm + percent * dm))
            view.update(height: h, percent: percent)
        }
    }
    
    private func hold(animated: Bool) {
        
        arguments.interaction.presentation.inputRecording?.session.setHold(true)
        arguments.interaction.presentation.inputRecording?.session.analyticsRecordingJourney?.lock()
        
        view.updateInside()
        
        let defaultY = self.minY
        
        self.state = .fixed
        view.updateState(.fixed)
        window.animator().setFrame(window.frame.offsetBy(dx: 0, dy: -(window.frame.minY - defaultY)), display: true)
        
        parent.remove(object: self, for: .leftMouseDown)
        parent.remove(object: self, for: .leftMouseUp)
        window.remove(object: self, for: .leftMouseUp)
        
        let proccessMouseUp:(NSEvent)->KeyHandlerResult = { [weak self] _ in
            guard let `self` = self else {return .rejected}
            if findModal(LoomModalController.self) != nil {
                return .rejected
            }
            return self.proccessMouseUp()
        }
        parent.set(mouseHandler: proccessMouseUp, with: self, for: .leftMouseDown, priority: .modal)
        window.set(mouseHandler: proccessMouseUp, with: self, for: .leftMouseDown, priority: .modal)
        
        parent.removeChildWindow(lockWindow)
        
        lockControl.change(opacity: 0, animated: animated) { [weak self] _ in
            self?.lockWindow.orderOut(nil)
        }
    }
    
    private var lockControl: LockControl {
        return lockWindow.contentView!.subviews.first! as! LockControl
    }
    
    private func proccessMouseUp()-> KeyHandlerResult {
        if self.view.mouseInside() {
            self.stopAndSend()
        } else {
            self.stopAndCancel()
        }
        return .invoked
    }
    
    func show(animated: Bool) {
        
        
        window.setFrameOrigin(NSMakePoint(minX, minY))
        lockWindow.setFrameOrigin(NSMakePoint(window.frame.midX - 12.5, window.frame.minY + 160))

        guard let recorder = arguments.interaction.presentation.inputRecording?.session else { return }
        

        
        parent.addChildWindow(lockWindow, ordered: .above)
        parent.addChildWindow(window, ordered: .above)
        
        
       
        disposable.set((recorder.micLevel |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.view.updatePeakLevel(value)
        }))
       
        view.layer?.animateScaleSpring(from: 0.1, to: 1.0, duration: 0.4)
        view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
        
        parent.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            self?.view.updateInside()
            return .invoked
        }, with: self, for: .mouseMoved, priority: .modal)
        
        window.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            self?.view.updateInside()
            return .invoked
        }, with: self, for: .mouseMoved, priority: .modal)
        
        parent.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let `self` = self else {return .rejected}
            self.view.updateInside()
            if self.state != .fixed {
                self.moveWindow()
            }
            return .invoked
        }, with: self, for: .leftMouseDragged, priority: .modal)
        
        let proccessMouseUp:(NSEvent)->KeyHandlerResult = { [weak self] _ in
            guard let `self` = self else {return .rejected}
            return self.proccessMouseUp()
        }
        
        parent.set(mouseHandler: { _ in return .invoked}, with: self, for: .leftMouseDown, priority: .modal)

        parent.set(mouseHandler: proccessMouseUp, with: self, for: .leftMouseUp, priority: .modal)
        window.set(mouseHandler: proccessMouseUp, with: self, for: .leftMouseUp, priority: .modal)
        
        if recorder.autohold {
            hold(animated: false)
        }
        self.startMouseLocation = window.mouseLocationOutsideOfEventStream

        self.view.updateInside()

    }
    
    func hide(animated: Bool) {
        parent.removeChildWindow(window)
        parent.removeChildWindow(lockWindow)
        lockWindow.contentView?._change(opacity: 0, animated: true)
        var strongSelf:StoryRecorderOverlayWindowController? = self
        view.layer?.animateAlpha(from: 1.0, to: 0, duration: 0.2, removeOnCompletion: false, completion: { complete in
            strongSelf?.window.orderOut(nil)
            strongSelf?.lockWindow.orderOut(nil)
            strongSelf = nil
        })
        parent.removeAllHandlers(for: self)
    }
    
    deinit {
        var bp:Int = 0
        bp += 1
    }
}



class StoryRecordingView: View {

    private let loom: StoryRecordingLoom
    private var timerText: String = ""
    private var hintText: String = ""
    private let recorder: any StoryRecordingSession
    private var storyState: StoryInteraction.State?
    private let focusView = Control(frame: NSMakeRect(0, 0, 1, 1))
    private let disposable:MetaDisposable = MetaDisposable()
    private let overlay: StoryRecorderOverlayWindowController

    init(frame frameRect: NSRect, arguments: StoryArguments, state: StoryInteraction.State, recorder: any StoryRecordingSession) {
        self.recorder = recorder
        self.overlay = StoryRecorderOverlayWindowController(parent: arguments.context.window, focusView: focusView, state: recorder, arguments: arguments)
        self.loom = StoryRecordingLoom(frame: frameRect.size.bounds, media: { _ in nil })
        self.storyState = state
        super.init(frame: frameRect)
        if let view = loom.screen?.view {
            addSubview(view)
        }
        focusView.isAccessibilityDecorative = true
        addSubview(focusView)
        disposable.set(combineLatest(recorder.status |> deliverOnMainQueue, recorder.holdUpdates |> deliverOnMainQueue).start(next: { [weak self] state, hold in
            if case let .recording(duration) = state {
                if duration > 0, recorder.isAudio {
                    recorder.analyticsRecordingJourney?.started()
                    recorder.analyticsRecordingJourney?.resumed()
                }
                self?.update(duration, true, hold)
            }
        }))
        updateLayout(size: frameRect.size, transition: .immediate)
    }

    func updateState(_ state: StoryInteraction.State) {
        self.storyState = state
        publish()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let _ = newWindow as? Window {
            overlay.show(animated: true)
        } else {
            (window as? Window)?.removeAllHandlers(for: self)
            overlay.hide(animated: true)
        }
    }

    override func viewDidMoveToWindow() {
        update(0, false, false)
    }

    func update(_ duration:TimeInterval, _ animated:Bool, _ hold: Bool) {
        let intDuration:Int = Int(duration)
        let ms = duration - TimeInterval(intDuration);
        let transformed:String = String.durationTransformed(elapsed: intDuration)
        timerText = transformed + ",\(Int(ms * 100))"
        hintText = hold ? L.audioRecord.helpFixed : L.audioRecord.helpPlain
        publish()
    }

    private func publish() {
        let colors = darkAppearance.colors
        let statusIcons = darkAppearance.icons
        let status: CGImage = storyState?.recordType == .voice ? statusIcons.chatVoiceRecording : statusIcons.chatVideoRecording
        let box = frame.width - (status.backingSize.width + 20 + 50)
        let wrap = max(1, frame.width - 50 - 100 - 60)
        let instruction = NSAttributedString(string: hintText, attributes: [
            .foregroundColor: colors.text,
            .font: NSFont.normal(.text),
        ])
        let layout = TextSystem.shapeAttributedText(instruction, maxWidth: wrap, alignment: .center, lineLimit: 2, truncation: .middle)
        let hintWidth = layout?.size.width ?? 0
        loom.publish([
            "part": .string("hud"),
            "w": .double(Double(frame.width)),
            "h": .double(Double(frame.height)),
            "hud": .record([
                "accent": .string(colors.accent.storyInputHex),
                "text": .string(colors.text.storyInputHex),
                "timer": .string(timerText),
                "hint": .string(hintText),
                "hintX": .double(Double(60 + floorToScreenPixels(backingScaleFactor, (box - hintWidth) / 2))),
                "hintW": .double(Double(hintWidth)),
                "hintWrap": .double(Double(wrap)),
            ]),
        ])
    }

    deinit {
        disposable.dispose()
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: focusView, frame: focusView.centerFrameY(x: size.width - focusView.frame.width - 24))
        publish()
    }

    override func layout() {
        super.layout()
        self.updateLayout(size: self.frame.size, transition: .immediate)
    }
}

func updateStoryRecordingView(_ state: StoryInteraction.State, arguments: StoryArguments?, animated: Bool, in view: NSView, recordingView: inout StoryRecordingView?) {
    guard let arguments = arguments else {
        return
    }
    if let recording = state.inputRecording?.session {
        let current: StoryRecordingView
        if let value = recordingView {
            current = value
        } else {
            current = StoryRecordingView(frame: NSMakeRect(0, 0, view.frame.width, view.frame.height), arguments: arguments, state: state, recorder: recording)
            recordingView = current
            view.addSubview(current)
            
            if animated {
                current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
        }
        current.updateState(state)
    } else if let value = recordingView {
        performSubviewRemoval(value, animated: animated)
        recordingView = nil
    }
}

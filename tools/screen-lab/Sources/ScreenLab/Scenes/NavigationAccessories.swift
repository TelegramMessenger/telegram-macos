import AppKit
import AudioPlayerCore
@_spi(ScreenLab) import AudioPlayerUI
import CallsUI
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramCallsCore
import TelegramCore
import TelegramMedia
import TelegramTheme

private final class HeaderLabPage: ViewController {
    let didMount: (NSView) -> Void

    init(didMount: @escaping (NSView) -> Void = { _ in }) {
        self.didMount = didMount
        super.init()
        bar = .init(height: 0)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.wantsLayer = true
        view.layer?.backgroundColor = theme.colors.background.cgColor
        didMount(view)
        readyOnce()
    }
}

enum NavigationAccessoriesScene {
    static let size = NSSize(width: 640, height: 180)

    private static func preparePlayer() {
        LabAccount.open()
        if !AudioPlayerUIHooks.isInstalled { AudioPlayerUIHooks.install(.placeholder) }
    }

    private static func audio(_ variant: String) -> APController {
        let context = LabAccount.context!
        let peerID = context.peerId
        let location = ChatLocationInput.peer(peerId: peerID, threadId: nil)
        let voice = variant == "voice"
        let video = variant == "video"
        let messages = (1...2).map { index in
            let attributes: [TelegramMediaFileAttribute] = video
                ? [.Video(duration: 186, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]
                : [.FileName(fileName: "Track.ogg"), .Audio(isVoice: voice, duration: 186, title: "Night Train", performer: "The North Line", waveform: nil)]
            let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: Int64(index)), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_871_000 + Int64(index)), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: video ? "video/mp4" : "audio/ogg", size: 2_000_000, attributes: attributes, alternativeRepresentations: [])
            return Message(file, stableId: UInt32(index), messageId: MessageId(peerId: peerID, namespace: 0, id: Int32(index)), timestamp: Int32(index))
        }
        let index = MessageIndex(messages[0])
        if voice || video {
            return APChatController(context: context, chatLocationInput: location, mode: .history, index: index, streamable: false, volume: 0, messages: messages)
        }
        return APChatMusicController(context: context, chatLocationInput: location, mode: .history, index: index, volume: 0, messages: messages)
    }

    private static func callState(_ variant: String, tick: Int = 0) -> CallNavigationLoomView.State {
        let group = ["group", "speaking", "scheduled"].contains(variant)
        let status: CallControllerStatusValue
        switch variant {
        case "connecting", "reconnecting": status = .text("Connecting…", nil)
        case "ringing": status = .text("Ringing…", nil)
        case "ended": status = .text("Call Ended", nil)
        case "group": status = .text("24 members", nil)
        case "speaking": status = .text(tick % 2 == 0 ? "Taylor" : "Jordan", nil)
        case "scheduled": status = .text("Starts in 06:20", nil)
        case "timed": status = .timer(CFAbsoluteTimeGetCurrent() - 83, nil)
        default: status = .text(String(format: "01:%02d", 23 + tick % 30), nil)
        }
        let connected = ["active", "muted", "group", "speaking", "scheduled", "timed"].contains(variant)
        let muted = ["muted", "group", "ended"].contains(variant)
        return CallNavigationLoomView.State(title: group ? "Design Review" : "Alex Rivera", status: status,
                                            isMuted: muted, isSpeaking: connected && !muted, isConnected: connected,
                                            canUnmute: variant != "scheduled", enabled: variant != "ended")
    }

    private static func callBinding(_ state: Signal<CallNavigationLoomView.State, NoError>,
                                    canBeRemoved: Signal<Bool, NoError> = .single(false)) -> CallNavigationLoomView.Binding {
        CallNavigationLoomView.Binding(state: state, audioLevel: .single(0), canBeRemoved: canBeRemoved, isFlat: true,
                                       endLabel: { "End Call" }, open: {}, mute: {}, leave: {})
    }

    static func checkLifecycle() -> Bool {
        Bootstrap.install()
        preparePlayer()
        let window = PerfSide.window(size, index: 0)
        defer { window.close() }
        let root = HeaderLabPage()
        let navigation = MajorNavigationController(HeaderLabPage.self, root, window)
        navigation.alwaysAnimate = true
        navigation.loadViewIfNeeded(window.contentView!.bounds)
        window.contentView!.addSubview(navigation.view)
        let audio = audio("music")
        audio.start()
        defer { audio.stop() }
        let playerContext = InlineAudioPlayerView.ContextObject(controller: audio, context: LabAccount.context!)
        let player = NavigationHeader(52) { header, context, previous in
            let view = previous ?? InlineAudioPlayerView(header, environment: LabLoom.environment)
            view.update(with: context)
            return (view, 52)
        }
        let model = callState("timed")
        let removal = ValuePromise(false, ignoreRepeated: true)
        let call = CallNavigationHeader(47) { header, value, previous in
            let view = (previous as? CallNavigationLoomView) ?? CallNavigationLoomView(header, environment: LabLoom.environment)!
            view.update(with: value, binding: callBinding(.single(model), canBeRemoved: removal.get()))
            return (view, 47)
        }
        let pinned = AdditionalNavigationHeader(32) { header, _, _ in
            let view = NavigationHeaderView(header)
            view.ready.set(.single(true))
            return (view, 32)
        }
        navigation.set(header: player)
        navigation.set(callHeader: call)
        navigation.set(additionalHeader: pinned)
        func stacked() -> Bool {
            call.view.frame.minY == 0 && player.view.frame.minY == 47 && pinned.view.frame.minY == 99
                && navigation.barInset == 131 && call.view.superview === player.view.superview
                && player.view.superview === pinned.view.superview
        }
        for cycle in 0..<50 {
            weak var oldPlayer: NavigationHeaderView?
            weak var oldCall: NavigationHeaderView?
            weak var oldPinned: NavigationHeaderView?
            let shown = autoreleasepool {
                call.show(false, contextObject: model)
                player.show(false, contextObject: playerContext)
                pinned.show(false, contextObject: true)
                guard Measure.spin(until: { player.needShown && call.needShown && pinned.needShown }) else { return false }
                oldPlayer = player.view
                oldCall = call.view
                oldPinned = pinned.view
                guard stacked(), player.view.subviews.contains(where: { $0 is LoomView }),
                      call.view.subviews.contains(where: { $0 is LoomView }) else { return false }
                if cycle == 0 {
                    let page = HeaderLabPage()
                    navigation.push(page, true, style: .push)
                    guard Measure.spin(until: { navigation.controller === page }) else { return false }
                    Measure.pump(0.08)
                    guard stacked(), oldPlayer === player.view, oldCall === call.view, oldPinned === pinned.view else { return false }
                    Measure.pump(0.25)
                    guard stacked() else { return false }
                    navigation.back(animated: true, forceAnimated: true)
                    guard Measure.spin(until: { navigation.controller === root }) else { return false }
                    Measure.pump(0.08)
                    guard stacked(), oldPlayer === player.view, oldCall === call.view, oldPinned === pinned.view else { return false }
                    Measure.pump(0.25)
                    guard stacked() else { return false }
                }
                pinned.hide(false)
                player.hide(false)
                if cycle == 0 {
                    removal.set(true)
                    guard Measure.spin(until: { !call.needShown }) else { return false }
                    removal.set(false)
                } else {
                    call.hide(false)
                }
                return true
            }
            guard shown, Measure.spin(until: { oldPlayer == nil && oldCall == nil && oldPinned == nil }) else {
                print("navigation accessories failed in show/hide cycle \(cycle + 1)")
                return false
            }
        }
        print("Player, call and pinned headers stayed stacked through push/pop and deallocated in 50 show/hide cycles.")
        return true
    }
}

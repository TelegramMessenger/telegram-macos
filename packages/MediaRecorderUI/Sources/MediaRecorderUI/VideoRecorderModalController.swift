import Cocoa
import AppAnalytics
import TGUIKit
import TelegramContext
import MediaSenderTypes
import InputDataUI
import LoomCore
import MediaRecorder

public class VideoRecorderModalController: ModalViewController, VideoRecorderPreviewProviding {
    private var loomContent: LoomScreenController?
    private weak var loomPreview: NSView?

    private init(analyticsContext: AnalyticsContext?) {
        super.init(frame: NSMakeRect(0, 0, 300, 300))
        self.analyticsContext = analyticsContext ?? Analytics.shared.unresolvedContext()
        bar = .init(height: 0)
    }

    convenience init(content: LoomScreenController, preview: NSView, analyticsContext: AnalyticsContext?) {
        self.init(analyticsContext: analyticsContext)
        self.loomContent = content
        self.loomPreview = preview
    }

    public convenience init?(
        context: any AccountContextProtocol,
        state: ChatRecordingVideoState,
        sendMedia: @escaping ([MediaSenderContainer]) -> Void,
        sendRecordedMedia: (([MediaSenderContainer], AnalyticsRecordingRequest?) -> Void)?,
        resetState: @escaping () -> Void
    ) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let recorder = VideoRecorderLoomLibrary.make(context: .init(state: state, sendMedia: sendMedia, sendRecordedMedia: sendRecordedMedia))
        guard let content = videoRecorderLoomScreen(context: context, environment: environment, recorder: recorder, onResult: { result in
            if result.asString != "stopped" {
                resetState()
            }
        }) else { return nil }
        self.init(content: content, preview: recorder.preview, analyticsContext: state.analyticsContext)
    }

    public var previewView: NSView? {
        return loomContent != nil ? loomPreview : nil
    }

    public override func initializer() -> NSView {
        //TODOLOOM(E-183)
        if let loomContent {
            loomContent.hostModal = self
            loomContent._window = _window
            loomContent._frameRect = _frameRect
            return loomContent.view
        }
        return super.initializer()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        readyOnce()
    }

    public override var canBecomeResponder: Bool {
        return false
    }

    public override func becomeFirstResponder() -> Bool? {
        return nil
    }

    public override func firstResponder() -> NSResponder? {
        return loomContent == nil ? super.firstResponder() : nil
    }

    public override var handleAllEvents: Bool {
        return false
    }

    public override var handleEvents: Bool {
        return true
    }

    public override var closable: Bool {
        return false
    }

    public override func escapeKeyAction() -> KeyHandlerResult {
        loomContent?.handle("escape")
        return .invoked
    }

    public override var containerBackground: NSColor {
        return .clear
    }

    public override var background: NSColor {
        return .clear
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        loomContent?.updateLocalizationAndTheme(theme: theme)
    }

    public override var isFullScreen: Bool {
        return false
    }
}

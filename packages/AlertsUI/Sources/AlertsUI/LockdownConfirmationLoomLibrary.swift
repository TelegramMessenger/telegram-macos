import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TGUIKit

final class LockdownConfirmationSliderView: NSView {
    let slider: ConfirmationSlider

    init(action: String, useLoomCaption: Bool) {
        slider = ConfirmationSlider(frame: NSRect(x: 0, y: 0, width: 330, height: 46), action: action, useLoomCaption: useLoomCaption)
        super.init(frame: slider.frame)
        addSubview(slider)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        slider.frame = bounds
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        let canvas = slider.ashCanvas
        guard let superview else {
            canvas.removeFromSuperview()
            return
        }
        canvas.frame = superview.bounds
        canvas.autoresizingMask = [.width, .height]
        superview.addSubview(canvas, positioned: .below, relativeTo: self)
    }
}

private final class LockdownConfirmationSliderControl: LoomNativeControl {
    let host: LockdownConfirmationSliderView

    var view: NSView { host }

    init(action: String, useLoomCaption: Bool, changed: @escaping (Value) -> Void) {
        host = LockdownConfirmationSliderView(action: action, useLoomCaption: useLoomCaption)
        host.slider.confirm = {
            changed(.bool(true))
        }
    }

    deinit {
        host.slider.confirm = nil
        host.slider.ashCanvas.removeFromSuperview()
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}

private final class LockdownConfirmationWarningControl: LoomNativeControl {
    let view: NSView

    init(view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}

final class LockdownConfirmationSession {
    let action: String
    weak var modal: LoomModalController?
    private weak var sliderView: LockdownConfirmationSliderView?
    private var cancelDestruction: (() -> Void)?
    private let useLoomCaption: Bool
    private var completion: ((Bool) -> Void)?

    init(action: String, useLoomCaption: Bool, completion: @escaping (Bool) -> Void) {
        self.action = action
        self.useLoomCaption = useLoomCaption
        self.completion = completion
    }

    deinit {
        cancelDestruction?()
        completion?(false)
    }

    func makeSlider(changed: @escaping (Value) -> Void) -> LoomNativeControl {
        let control = LockdownConfirmationSliderControl(action: action, useLoomCaption: useLoomCaption, changed: changed)
        sliderView = control.host
        return control
    }

    func focus() {
        guard let slider = sliderView?.slider, let window = slider.window, window.firstResponder !== slider else { return }
        window.makeFirstResponder(slider)
    }

    func press() {
        _ = sliderView?.slider.accessibilityPerformPress()
    }

    func dissolve(_ done: @escaping () -> Void) {
        guard cancelDestruction == nil else { return }
        guard let slider = sliderView?.slider, let panel = modal?.modal?.containerView, let backdrop = panel.superview, let host = panel.window?.contentView else {
            done()
            return
        }
        cancelDestruction = AlertsUIHooks.shared.startRadialDust(panel, host, slider, slider.releaseCenter(in: slider), backdrop, { [weak slider] in
            slider?.prepareDestructionSnapshot()
        }, { [weak self] in
            self?.cancelDestruction = nil
            done()
        })
    }

    func deliver(_ result: Value) {
        let confirmed = result == .bool(true)
        if !confirmed {
            sliderView?.slider.stopParticles()
        }
        guard let callback = completion else { return }
        completion = nil
        modal?.closeDirectly(animationType: confirmed ? .noneDelayed(duration: 0) : .common)
        callback(confirmed)
    }

    func closed() {
        sliderView?.slider.stopParticles()
        cancelDestruction?()
        cancelDestruction = nil
        let callback = completion
        completion = nil
        callback?(false)
    }
}

enum LockdownConfirmationLoomLibrary {
    struct Screen {
        let state: [String: Value]
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
        let onResult: (Value) -> Void
        let onClose: () -> Void
    }

    static let warningData = Bundle.module.url(forResource: "LockdownWarning", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }

    static func make(title: String, information: String, action: String, useLoomCaption: Bool = false, completion: @escaping (Bool) -> Void) -> Screen {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let informationText = NSAttributedString(string: information, attributes: [.font: NSFont.normal(13), .paragraphStyle: paragraph])
        let informationBounds = informationText.boundingRect(
            with: NSSize(width: 330, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let informationHeight = min(max(ceil(informationBounds.height), 24), 150)
        let session = LockdownConfirmationSession(action: action, useLoomCaption: useLoomCaption, completion: completion)
        let libraries = LoomLibraries([LoomTelegramLibraries.lockdownConfirm])
        libraries.implementAction("lockdownConfirm.dissolve") { args, call in
            let event = args.first?.text ?? ""
            session.dissolve {
                call.send(event, [])
            }
        }
        libraries.implementAction("lockdownConfirm.press") { _, _ in
            session.press()
        }

        let warning = warningData
        let media: LoomNativeControlFactory = { element, changed in
            switch element.style.image {
            case "lockdownConfirm:slider":
                return session.makeSlider(changed: changed)
            case "lockdownConfirm:warning":
                let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                return warning.flatMap { AlertsUIHooks.shared.makeLottieWarningView($0, NSSize(width: 104, height: 104), reducedMotion) }.map { LockdownConfirmationWarningControl(view: $0) }
            default:
                return nil
            }
        }

        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { screen, interactions, size in
            let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
            modal.onAppear = { [weak session] _ in
                session?.focus()
            }
            session.modal = modal
            return modal
        }

        return Screen(
            state: [
                "title": .string(title),
                "information": .string(information),
                "informationHeight": .double(Double(informationHeight)),
                "hasWarning": .bool(warning != nil),
            ],
            libraries: libraries,
            media: media,
            modal: modal,
            onResult: { session.deliver($0) },
            onClose: { session.closed() }
        )
    }
}

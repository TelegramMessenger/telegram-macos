import AppKit
import AVFoundation
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import SystemPermissions
import TelegramCallsCore
import TgVoipWebrtc
import TGUIKit

enum DesktopCapturerLoomLibrary {
    static func environment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        base.derived {
            var context = base.refresh()
            let appearance = ScreenCaptureUIHooks.shared
            context.theme.isDark = true
            context.theme.colors["background"] = appearance.groupCallWindowBackground().withAlphaComponent(1).cgColor
            context.theme.colors["secondary"] = appearance.groupCallSecondary().cgColor
            context.theme.colors["accent"] = appearance.groupCallAccent().cgColor
            return context
        }
    }

    static func canPresent(_ mode: VideoSourceMacMode) -> Bool {
        mode != .video || AVCaptureDevice.devices(for: .video).contains { $0.isConnected && !$0.isSuspended }
    }

    static func permissionText(_ text: String) -> Value {
        let markdown = LoomMarkdown.parse(text)
        let bold = NSAttributedString.Key("weight")
        let link = NSAttributedString.Key("link")
        let attributed = NSMutableAttributedString(string: markdown.string)
        for range in markdown.bold {
            attributed.addAttribute(bold, value: "bold", range: range)
        }
        for item in markdown.links {
            attributed.addAttribute(link, value: item.target, range: item.range)
        }
        var spans: [Value] = []
        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, range, _ in
            var span: [String: Value] = ["text": .string((markdown.string as NSString).substring(with: range))]
            if let weight = attributes[bold] as? String { span["weight"] = .string(weight) }
            if let target = attributes[link] as? String {
                span["link"] = .string(target)
                span["color"] = .string("accent")
            }
            spans.append(.record(span))
        }
        return .list(spans)
    }

    static func make(context: DesktopCapturerSession) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.desktopCapturer])
        libraries.implementSource("desktopCapturer.selection") { _, _, update in
            let disposable = context.selection.get().start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementSource("desktopCapturer.defaultMuted") { _, _, update in
            let disposable = context.defaultMuted.get().start(next: { update(.bool($0)) })
            return { disposable.dispose() }
        }
        libraries.implement("desktopCapturer.permissionText") { args in
            permissionText(args.first?.text ?? "")
        }
        libraries.implementAction("desktopCapturer.preview") { args, _ in
            context.updatePreview(id: args.first?.asString)
        }
        libraries.implementAction("desktopCapturer.saveMicrophone") { args, _ in
            if let on = args.first {
                FastSettings.updateVCShareMicro(on.isTruthy)
            }
        }
        libraries.implementAction("desktopCapturer.openPermissionSettings") { args, _ in
            switch args.first?.asString {
            case "screen":
                openSystemSettings(.sharing)
            case "camera":
                openSystemSettings(.camera)
            default:
                break
            }
        }
        return libraries
    }
}

struct DesktopCapturePreviewSelection {
    enum Source {
        case desktop(DesktopCaptureSourceMac, DesktopCaptureSourceManagerMac)
        case camera(CameraCaptureDevice)
    }

    let id: String
    let source: Source
    let available: Bool

    var record: Value {
        let kind: String
        switch source {
        case .desktop: kind = "screen"
        case .camera: kind = "camera"
        }
        return .record(["id": .string(id), "kind": .string(kind), "available": .bool(available)])
    }

    var videoSource: VideoSourceMac {
        switch source {
        case let .desktop(source, _): return source
        case let .camera(source): return source
        }
    }
}

final class DesktopCapturerSession {
    let defaultMuted: ValuePromise<Bool>
    let selection = ValuePromise<Value>(.null, ignoreRepeated: true)
    private let preview = DesktopCapturerNativePreview()
    private let list: DesktopCaptureListSession
    private let strip: ViewController
    private let visibility = MetaDisposable()
    private var selected: DesktopCapturePreviewSelection?

    init(list: DesktopCaptureListSession, strip: ViewController, microIsOff: Bool) {
        self.list = list
        self.strip = strip
        defaultMuted = ValuePromise(microIsOff, ignoreRepeated: true)
        list.updatePreviewSelection = { [weak self] selection in
            self?.selected = selection
            self?.selection.set(selection?.record ?? .null)
        }
    }

    deinit {
        visibility.dispose()
    }

    var media: LoomNativeControlFactory {
        { [weak self] element, _ in
            guard let self else { return nil }
            switch element.style.image {
            case "desktopCapturer:preview":
                return preview
            case "desktopCapturer:strip":
                return DesktopCapturerStripControl(strip.view)
            case let name where name.hasPrefix("desktopCapturer:microphone:"):
                return DesktopCapturerMicrophoneControl()
            default:
                return nil
            }
        }
    }

    func bindVisibility(to window: Window) {
        visibility.set(combineLatest(window.visibility, window.takeOcclusionState).start(next: { [weak self, weak window] _, _ in
            guard let window else { return }
            self?.updateVisibility(of: window)
        }))
    }

    func updateVisibility(of window: Window) {
        let canCapture = window.isVisible && window.occlusionState.contains(.visible)
        preview.setVisible(canCapture)
        list.setVisible(canCapture)
    }

    func updatePreview(id: String?) {
        preview.setSelection(selected.flatMap { $0.id == id ? $0 : nil })
    }

    func complete(_ value: Value, select: (VideoSourceMac, Bool) -> Void) {
        guard case let .record(result) = value,
              let selected, selected.available,
              result["id"]?.asString == selected.id,
              let microphone = result["microphone"] else { return }
        select(selected.videoSource, microphone.isTruthy)
    }
}

final class DesktopCapturerStripControl: LoomNativeControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

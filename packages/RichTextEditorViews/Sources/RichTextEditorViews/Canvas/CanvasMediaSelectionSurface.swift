import Colors; import Foundation; import LoomCore; import LoomTelegram; import LoomUI; import PlatformServices

@available(macOS 12, *)
struct DocumentMediaSelection: LoomEncodableRecord, Equatable {
    struct Region: Encodable, Equatable {
        let key: String
        let block: String
        var tile: Int?
        let ink: DocumentFrame
    }

    var regions: [Region] = []
    var positions: [String: Int] = [:]
    var from = 0
    var to = 0
    var focused = false
    var group: String?
    var tile: Int?
}

@available(macOS 12, *)
final class CanvasMediaSelectionSurface {
    private static let document = RichEditorLoom.requiredDocument("rich.editor.media-selection")

    private let page: LoomApplicationPage
    #if os(macOS) && !LOOM_PORTABLE
    var view: any LoomPageView { page.platformView }
    #else
    var view: LoomView { page.view }
    #endif
    private var frames: [(key: String, frame: CGRect)] = []
    private var regions: [DocumentMediaSelection.Region] = []
    private var published = DocumentMediaSelection()

    init(select: @escaping (String, Int?) -> Void) {
        page = LoomApplicationPage(id: "rich.editor.media-selection", document: Self.document, context: .init(theme: .light, localize: { $0 }),
                                   initialState: [:], frame: .zero, trust: .app)
        view.usesAppKitAccessibility = true
        view.hostHitTest = { [weak self] point, _ in
            guard let self else { return nil }
            let point = self.view.convert(point, from: self.view.superview)
            if self.region(at: point) != nil { return self.view }
            return self.view.subviews.reversed().lazy.compactMap { $0.hitTest(point) }.first
        }
        view.onHostPrimaryPointer = { [weak self] event, point in
            guard let self else { return false }
            switch event.eventKind {
            case .primaryDown:
                guard let key = self.region(at: point) else { return false }
                return self.view.dispatch("pointerDown", [.string(key)], directInput: true)
            case .primaryDragged:
                self.view.nextResponder?.mouseDragged(with: event)
                return true
            case .primaryUp:
                self.view.nextResponder?.mouseUp(with: event)
                return true
            default:
                return false
            }
        }
        page.onEvent = { name, facts in
            guard name == "select", facts.count == 2, let block = facts[0].asString else { return }
            select(block, facts[1].asInt)
        }
    }

    private func region(at point: CGPoint) -> String? { frames.last { $0.frame.contains(point) }?.key }

    func addNative(_ child: LoomHost) {
        if let child = child.appKitView { view.addSubview(child, positioned: .below, relativeTo: nil) }
    }

    func setRegions(_ regions: [(key: String, block: String, tile: Int?, frame: CGRect)]) {
        frames = regions.map { ($0.key, $0.frame) }
        self.regions = regions.map {
            .init(key: $0.key, block: $0.block, tile: $0.tile, ink: DocumentFrame(view.backingAlignedRect($0.frame, options: .alignAllEdgesOutward)))
        }
    }

    func update(focusedColor: PlatformColor, unfocusedColor: PlatformColor, _ change: (inout DocumentMediaSelection) -> Void) {
        var next = DocumentMediaSelection(regions: regions)
        change(&next)
        let colors = ["clear": PlatformColor.clear.cgColor, "mediaSelectionFocused": focusedColor.cgColor, "mediaSelectionUnfocused": unfocusedColor.cgColor]
        guard next != published || colors != view.theme.colors else { return }
        published = next
        view.performPresentationUpdate {
            if colors != view.theme.colors { view.replaceTheme(LoomTheme(colors: colors, isDark: false)) }
            view.set("facts", next.loomValue)
            view.updateNow()
        }
    }

    func selectionFrame(_ key: String) -> CGRect? { frames.first { $0.key == key }?.frame }
}

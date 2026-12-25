import Foundation
import FoundationUtils
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import TelegramMediaImages
import XCTest
@testable import ChatInputPanel

extension ChatInputDocumentHost {
    static func inScene(_ environment: LoomUIEnvironment, size: NSSize, frame: NSRect, textView: InputEditingSession = InputEditingSession(size: .zero)) throws -> ChatInputDocumentHost {
        let sources = ChatComposerSceneSources(scene: LoomMediaImages())
        let view = LoomView(document: try XCTUnwrap(ChatInputDocumentKinds.document("chat.screen")), context: environment.context,
                            initialState: ["s": ["w": loomD(size.width), "h": loomD(size.height)]], frame: size.bounds,
                            images: sources, media: { element, _ in sources.media(element) }, layers: sources.layer, trust: .app)
        view.autoresizingMask = [.width, .height]
        view.hostedLayerFilter = ChatComposerSceneSources.claims
        view.nativesFollowPaintOrder = true
        let scene = ChatComposerScene(view: view, sources: sources, viewport: { [weak view] in view?.bounds ?? .zero })
        let host = try XCTUnwrap(ChatInputDocumentHost(scene: scene, frame: frame, textView: textView))
        view.claimsHitBeforeSubviews = { [weak host] in host?.claims($0) == true && host?.fieldContains($0) == false }
        return host
    }
}

extension Value {
    static func slot(_ frame: NSRect, _ style: LoomRecord = [:]) -> Value { .record(style.merging(["frame": ChatInputRootPlanner.rectValue(frame)])) }
}

extension ChatInputDocumentHost {
    func place(_ next: [String: Value], motion: Value? = nil) {
        planningRuntime.set("placements", .record(LoomRecord(next)))
        planningRuntime.set("entrance", true)
        place(motion: motion)
    }
}

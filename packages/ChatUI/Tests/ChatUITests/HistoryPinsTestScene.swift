import FoundationUtils
import InputDataUI
import LoomCore
import LoomUI
import XCTest
@testable import ChatInputPanel
@testable import ChatUI

extension ChatLoomHistoryListHost {
    func pinsInScene(line: CGFloat = 0, rise: CGFloat = 0) throws -> LoomView {
        let sources = ChatHistoryPinSources(fallback: nil), size = list.view.frame.size
        let state: [String: Value] = ["s": ["w": loomD(size.width), "h": loomD(size.height)], "headerLine": loomD(line), "photoRise": loomD(rise)]
        let scene = LoomView(document: try XCTUnwrap(ChatInputDocumentKinds.document("chat.screen")), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: state,
                             frame: list.view.frame, images: sources, media: { element, _ in sources.pins?.photos.control(element) }, layers: { sources.pins?.headers.layer($0) }, trust: .app)
        scene.passesThroughNonInteractive = true
        scene.onEmit = { name, arguments in _ = sources.pins?.perform(name, arguments) }
        list.view.superview?.addSubview(scene)
        pins.attach(to: scene, sources: sources)
        return scene
    }
}

import XCTest
import Foundation
import SwiftSignalKit

private struct Image {}
private struct Context { let window = 0 }
private struct State { var picture: String? = "/previous" }
private enum Dimensions { case square }
private enum Settings { case disableSizes(dimensions: Dimensions, circle: Bool) }
private enum Animation { case scaleCenter }
private final class Flow {
    enum Step { case changePhoto }
    func step(_ value: Step) {}
}
private let photoExts = ["jpg"]
private var panels: [([String]?) -> Void] = []
private var decodes: [(Image?) -> Void] = []
private var temporary: [Subscriber<String, NoError>] = []
private var loads: [(URL, (EditImageModalController?) -> Void)] = []
private var shown: [EditImageModalController] = []
private var removed: [String] = []

private func filePanel(with: [String], allowMultiple: Bool, canChooseDirectories: Bool, for: Int, completion: @escaping ([String]?) -> Void) {
    panels.append(completion)
}
private func isolatedImage(contentsOf: URL, completion: @escaping (Image?) -> Void) { decodes.append(completion) }
private func putToTemp(image: Image, compress: Bool) -> Signal<String, NoError> {
    XCTAssertTrue(compress)
    return Signal { subscriber in
        temporary.append(subscriber)
        return EmptyDisposable
    }
}
private func removeFile(at path: String) { removed.append(path) }
private func showModal(with controller: EditImageModalController, for: Int, animationType: Animation) { shown.append(controller) }
private final class EditImageModalController {
    let pipe = ValuePipe<(URL, Int?)>()
    var result: Signal<(URL, Int?), NoError> { pipe.signal() }
    var onClose: (() -> Void)?
    static func load(_ url: URL, context: Context, settings: Settings, completion: @escaping (EditImageModalController?) -> Void) {
        loads.append((url, completion))
    }
}
private final class Owner {
    let actionsDisposable = DisposableSet()
    var state = State()
    deinit { actionsDisposable.dispose() }
    func choose(group: Bool) -> (Bool) -> Void {
        return group ? groupChoice() : channelChoice()
    }
    func channelChoice() -> (Bool) -> Void {
        let actionsDisposable = self.actionsDisposable
        let context = Context()
        let updateState: ((State) -> State) -> Void = { [weak self] update in
            guard let self else { return }
            self.state = update(self.state)
        }
__CHANNEL__
    }
    func groupChoice() -> (Bool) -> Void {
        let actionsDisposable = self.actionsDisposable
        let context = Context()
        let flow = Flow()
        let updateState: ((State) -> State) -> Void = { [weak self] update in
            guard let self else { return }
            self.state = update(self.state)
        }
__GROUP__
    }
}

final class ComposeImportTests: XCTestCase {
    private func reset() {
        panels = []; decodes = []; temporary = []; loads = []; shown = []; removed = []
    }
    private func selected(_ choose: (Bool) -> Void) {
        choose(true)
        panels.removeFirst()(["/picked.jpg"])
    }
    private func prepared(_ choose: (Bool) -> Void) {
        selected(choose)
        decodes.removeFirst()(Image())
        let subscriber = temporary.removeFirst()
        subscriber.putNext("/compressed.jpg")
        subscriber.putCompletion()
    }

    func testRemovalBeforeDecodeRejectsLatePixels() {
        for group in [false, true] {
            reset()
            let owner = Owner()
            let choose = owner.choose(group: group)
            selected(choose)
            choose(false)
            decodes.removeFirst()(Image())
            XCTAssertTrue(temporary.isEmpty)
            XCTAssertNil(owner.state.picture)
        }
    }

    func testNewSelectionSupersedesEarlierDecode() {
        for group in [false, true] {
            reset()
            let owner = Owner()
            let choose = owner.choose(group: group)
            selected(choose)
            selected(choose)
            decodes.removeFirst()(Image())
            XCTAssertTrue(temporary.isEmpty)
            decodes.removeFirst()(Image())
            XCTAssertEqual(temporary.count, 1)
        }
    }

    func testRemovalDuringCompressionCleansLateTemporaryFile() {
        for group in [false, true] {
            reset()
            let owner = Owner()
            let choose = owner.choose(group: group)
            selected(choose)
            decodes.removeFirst()(Image())
            choose(false)
            temporary.removeFirst().putNext("/compressed.jpg")
            XCTAssertTrue(loads.isEmpty)
            XCTAssertEqual(removed, ["/compressed.jpg"])
        }
    }

    func testTeardownBeforeFactoryReplyRejectsPresentationAndCleansFile() {
        for group in [false, true] {
            reset()
            let owner = Owner()
            let choose = owner.choose(group: group)
            prepared(choose)
            owner.actionsDisposable.dispose()
            loads.removeFirst().1(EditImageModalController())
            XCTAssertTrue(shown.isEmpty)
            XCTAssertEqual(removed, ["/compressed.jpg"])
        }
    }

    func testCancelledNewPickerInvalidatesEarlierFactoryReply() {
        for group in [false, true] {
            reset()
            let owner = Owner()
            let choose = owner.choose(group: group)
            prepared(choose)
            choose(true)
            panels.removeFirst()(nil)
            loads.removeFirst().1(EditImageModalController())
            XCTAssertTrue(shown.isEmpty)
            XCTAssertEqual(removed, ["/compressed.jpg"])
        }
    }

    func testSuccessfulCompressedEditorAppliesOnlyWhileSelectionIsCurrent() {
        for group in [false, true] {
            reset()
            let owner = Owner()
            let choose = owner.choose(group: group)
            prepared(choose)
            XCTAssertEqual(loads.first?.0.path, "/compressed.jpg")
            let editor = EditImageModalController()
            loads.removeFirst().1(editor)
            XCTAssertEqual(shown.count, 1)
            editor.pipe.putNext((URL(fileURLWithPath: "/edited.jpg"), nil))
            XCTAssertEqual(owner.state.picture, "/edited.jpg")
            choose(false)
            editor.pipe.putNext((URL(fileURLWithPath: "/late.jpg"), nil))
            XCTAssertNil(owner.state.picture)
            editor.onClose?()
            XCTAssertEqual(removed, ["/compressed.jpg"])
        }
    }
}

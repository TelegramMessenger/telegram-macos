import Cocoa
import QuartzCore
import XCTest

private struct LoomRecord {
    let fields: [String: Value]
    init(_ fields: [String: Value]) { self.fields = fields }
    subscript(_ key: String) -> Value? { fields[key] }
}

private enum Value {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case list([Value])
    case record(LoomRecord)

    var asDouble: Double? {
        if case let .double(value) = self { return value }
        return nil
    }

    var asBool: Bool? {
        if case let .bool(value) = self { return value }
        return nil
    }

    var asList: [Value]? {
        if case let .list(values) = self { return values }
        return nil
    }

    var asRecord: LoomRecord? {
        if case let .record(record) = self { return record }
        return nil
    }
}

private enum ChatInputSendLoomImages {
    static func name(_ prefix: String, _ image: CGImage) -> String {
        "\(prefix)-\(image.width)x\(image.height)"
    }
}

private final class FlightClusterImages {
    var dictation: CGImage?
}

private final class ChatInputSendClusterLoomHost {
    enum Part { case voice, send }
    static let restingExtras: [String: Value] = [
        "di": .record(LoomRecord(["on": .bool(false)]))
    ]
    let images = FlightClusterImages()
    var extras: [String: Value] = [:]
    var flushCount = 0
    func extra(_ fields: [String: Value]) {
        for (key, value) in fields {
            extras[key] = value
        }
    }
    func flush() { flushCount += 1 }
}

private enum FlightSendModel {
    static let fieldSpringStiffness: CGFloat = 555.027
    static let fieldSpringDamping: CGFloat = 47.118
    static let planeFlightOffset = NSMakePoint(-22, 18)
    static let dictationRevealDelay: Double = 0.06
    static let dictationRevealDuration: Double = 0.2
    static let dictationFinishRevealDelay: Double = 0.04
    __MODEL_FLIGHT__
}

private final class FlightInteraction {
    var context = GlowContext(animationsDisabled: false, blurDisabled: false)
}

private final class FlightSendPart {
    struct Flight {
        let from: NSPoint
        let stiffness: CGFloat
        let damping: CGFloat
        let revealDelay: Double
    }
    var flights: [Flight] = []
    func fly(from offset: NSPoint, stiffness: CGFloat, damping: CGFloat, revealDelay: Double) {
        flights.append(Flight(from: offset, stiffness: stiffness, damping: damping, revealDelay: revealDelay))
    }
}

private final class FlightProviderHarness {
    struct State {
        enum Kind { case send }
        var kind: Kind = .send
        var isEditing = false
        var isSendEnabled = true
        var isInlineLoading = false
    }
    typealias Part = ChatInputSendClusterLoomHost.Part
    let chatInteraction = FlightInteraction()
    let cluster = ChatInputSendClusterLoomHost()
    let view: View
    let sendAnchor = View(frame: CGRect(x: 0, y: 4, width: 40, height: 32))
    let sendPart: FlightSendPart? = FlightSendPart()
    var state = State()
    var active: Part = .send
    var isDictating = true
    var waveform = ChatDictationWaveform()
    var waveReveal: (since: Value, o: Value, t: Value, d: Value)?
    var finishesDictation = false
    var dictationIconWork: DispatchWorkItem?
    var outgoingWaves: [Bool] = []

    init(frame: CGRect) {
        view = View(frame: frame)
        view.addSubview(sendAnchor)
    }

    func actionAnchor(for part: Part) -> NSView? {
        sendAnchor.window == nil ? nil : sendAnchor
    }

    @discardableResult
    func update(state: State, animated: Bool) -> Bool {
        self.state = state
        return false
    }
    func syncBubble() {}
    func syncSend(morph: Bool) {}
    func syncWave(outgoing: Bool) { outgoingWaves.append(outgoing) }
    func syncLabels() {}
    func waveRecord(on: Bool, animated: Bool) -> Value {
        let reveal = waveReveal ?? (since: .double(0), o: .list([.double(1), .double(1)]), t: .list([.double(0), .double(1)]), d: .double(0.01))
        return .record(LoomRecord(["on": .bool(on), "since": reveal.since, "o": reveal.o, "t": reveal.t, "d": reveal.d]))
    }
    func stop() { setDictating(false, animated: false) }
    func finish() { finishDictationTransition() }
    __SET_DICTATING__
    __FINISH_DICTATION__
    __BUTTON_FLIGHT__
    __CANCEL_FLIGHT__
}

private final class OriginOverlay: View {
    struct Blob { let centreDiameter: CGFloat = 60 }
    let blobView = Blob()
    var dictationTransitionIcon: CGImage?
}

private final class OriginHarness {
    let overlayView = OriginOverlay(frame: CGRect(x: 80, y: 20, width: 100, height: 100))
    __CAPTURE_ORIGIN__
}

final class DictationButtonFlightTests: XCTestCase {
    private func makeWindow() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 600, height: 300), styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    func testWavesFadeAndPlaneFliesInWhenDictationFinishes() throws {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { throw XCTSkip("Reduced motion is enabled") }
        let window = makeWindow()
        defer { window.close() }
        let provider = FlightProviderHarness(frame: CGRect(x: 450, y: 20, width: 40, height: 40))
        window.contentView!.addSubview(provider.view)
        provider.setDictating(false, animated: true)
        XCTAssertEqual(provider.outgoingWaves, [true])
        XCTAssertTrue(provider.finishesDictation)
        XCTAssertTrue(provider.sendPart!.flights.isEmpty)
        provider.finish()
        XCTAssertFalse(provider.finishesDictation)
        let flight = try XCTUnwrap(provider.sendPart!.flights.first)
        XCTAssertEqual(flight.from, FlightSendModel.planeFlightOffset)
        XCTAssertEqual(flight.stiffness, FlightSendModel.fieldSpringStiffness)
        XCTAssertEqual(flight.damping, FlightSendModel.fieldSpringDamping)
        XCTAssertEqual(flight.revealDelay, FlightSendModel.dictationFinishRevealDelay)
        provider.finish()
        XCTAssertEqual(provider.sendPart!.flights.count, 1)
        provider.setDictating(true, animated: false)
        XCTAssertTrue(provider.isDictating)
        XCTAssertFalse(provider.finishesDictation)
    }

    func testEndingWithoutASendTargetDoesNotFlyAnAirplane() throws {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { throw XCTSkip("Reduced motion is enabled") }
        let window = makeWindow()
        defer { window.close() }
        let provider = FlightProviderHarness(frame: CGRect(x: 450, y: 20, width: 40, height: 40))
        window.contentView!.addSubview(provider.view)
        provider.active = .voice
        provider.setDictating(false, animated: true)
        provider.finish()
        XCTAssertTrue(provider.sendPart!.flights.isEmpty)
    }

    func testNavigationAndLiteModeSkipTheWaveToPlaneAnimation() {
        let window = makeWindow()
        defer { window.close() }
        let provider = FlightProviderHarness(frame: CGRect(x: 450, y: 20, width: 40, height: 40))
        window.contentView!.addSubview(provider.view)
        provider.setDictating(false, animated: false)
        provider.finish()
        XCTAssertEqual(provider.outgoingWaves, [false])
        XCTAssertTrue(provider.sendPart!.flights.isEmpty)
        provider.setDictating(true, animated: false)
        provider.chatInteraction.context.animationsDisabled = true
        provider.setDictating(false, animated: true)
        provider.finish()
        XCTAssertEqual(provider.outgoingWaves.last, false)
        XCTAssertTrue(provider.sendPart!.flights.isEmpty)
    }

    func testRecorderOriginPreservesCoordinatesAcrossWindows() {
        let window = makeWindow()
        defer { window.close() }
        let host = View(frame: CGRect(x: 32, y: 45, width: 400, height: 200))
        window.contentView!.addSubview(host)
        let recorder = OriginHarness()
        host.addSubview(recorder.overlayView)
        let origin = recorder.dictationButtonOrigin()!
        let expected = window.convertToScreen(host.convert(CGRect(x: 100, y: 40, width: 60, height: 60), to: nil))
        XCTAssertEqual(origin.screenFrame, expected)
        let otherWindow = makeWindow()
        defer { otherWindow.close() }
        otherWindow.setFrameOrigin(CGPoint(x: 250, y: 300))
        let received = otherWindow.convertFromScreen(origin.screenFrame)
        XCTAssertEqual(otherWindow.convertToScreen(received), expected)
    }

    func testLiveButtonFliesFromTheRecorderAndCancelsCleanlyOnStop() throws {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { throw XCTSkip("Reduced motion is enabled") }
        let window = makeWindow()
        defer { window.close() }
        let provider = FlightProviderHarness(frame: CGRect(x: 450, y: 20, width: 40, height: 40))
        window.contentView!.addSubview(provider.view)
        let source = CGRect(x: -70, y: 15, width: 60, height: 60)
        let screenFrame = window.convertToScreen(provider.sendAnchor.convert(source, to: nil))
        let bitmap = CGContext(data: nil, width: 30, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        provider.animateDictationTransition(from: ChatDictationButtonOrigin(screenFrame: screenFrame, icon: bitmap.makeImage()))
        let flight = try XCTUnwrap(provider.cluster.extras["df"]?.asRecord)
        let xs = try XCTUnwrap(flight["x"]?.asList?.compactMap(\.asDouble))
        let ys = try XCTUnwrap(flight["y"]?.asList?.compactMap(\.asDouble))
        let expectedOffset = CGPoint(x: source.midX - provider.sendAnchor.bounds.midX, y: source.midY - provider.sendAnchor.bounds.midY)
        XCTAssertEqual(try XCTUnwrap(xs.first), Double(expectedOffset.x), accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(ys.first), Double(expectedOffset.y), accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(xs.last), 0, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(ys.last), 0, accuracy: 0.1)
        let wave = try XCTUnwrap(provider.cluster.extras["wave"]?.asRecord)
        let waveOpacities = try XCTUnwrap(wave["o"]?.asList?.compactMap(\.asDouble))
        XCTAssertEqual(try XCTUnwrap(waveOpacities.first), 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(waveOpacities.last), 1, accuracy: 0.001)
        let icon = try XCTUnwrap(provider.cluster.extras["di"]?.asRecord)
        XCTAssertEqual(icon["on"]?.asBool, true)
        let iconOpacities = try XCTUnwrap(icon["o"]?.asList?.compactMap(\.asDouble))
        XCTAssertEqual(try XCTUnwrap(iconOpacities.first), 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(iconOpacities.last), 0, accuracy: 0.001)
        XCTAssertNotNil(provider.dictationIconWork)
        provider.stop()
        XCTAssertNil(provider.dictationIconWork)
        XCTAssertNil(provider.waveReveal)
        XCTAssertEqual(provider.cluster.extras["di"]?.asRecord?["on"]?.asBool, false)
        let restedX = try XCTUnwrap(provider.cluster.extras["df"]?.asRecord?["x"]?.asList?.compactMap(\.asDouble))
        XCTAssertEqual(restedX, [0, 0])
    }

    func testLiteModeInactiveAndDetachedViewsSkipTheFlight() {
        let window = makeWindow()
        defer { window.close() }
        let provider = FlightProviderHarness(frame: CGRect(x: 450, y: 20, width: 40, height: 40))
        window.contentView!.addSubview(provider.view)
        let origin = ChatDictationButtonOrigin(screenFrame: CGRect(x: 100, y: 200, width: 60, height: 60), icon: nil)
        provider.chatInteraction.context.animationsDisabled = true
        provider.animateDictationTransition(from: origin)
        XCTAssertEqual(provider.cluster.extras["df"]?.asRecord?["x"]?.asList?.compactMap(\.asDouble), [0, 0])
        provider.chatInteraction.context.animationsDisabled = false
        provider.isDictating = false
        provider.animateDictationTransition(from: origin)
        XCTAssertEqual(provider.cluster.extras["df"]?.asRecord?["x"]?.asList?.compactMap(\.asDouble), [0, 0])
        provider.isDictating = true
        provider.view.removeFromSuperview()
        provider.animateDictationTransition(from: origin)
        XCTAssertEqual(provider.cluster.extras["df"]?.asRecord?["x"]?.asList?.compactMap(\.asDouble), [0, 0])
    }
}

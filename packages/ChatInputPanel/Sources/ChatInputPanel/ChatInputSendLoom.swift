import QuartzCore
import LoomAppKit
import InputDataUI
import LoomCore
import LoomUI

final class ChatInputSendClusterLoomHost {
    enum Part: String { case voice, send, stop, cancel, slow, progress, paid }

    let screen: ChatInputPartScreen
    let images = ChatInputLoomImageMap(prefix: "chatCluster")
    let restingExtras: LoomRecord
    private var cluster: LoomRecord
    private var dirty = false
    private var lastVideo: Bool?

    init?(environment: LoomUIEnvironment, size: NSSize) {
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.sendcluster", bundle: ChatInputPanelBundle.bundle),
                                               environment: environment, frame: NSRect(origin: .zero, size: size), images: images),
              case let .record(defaults)? = screen.value(of: "c") else { return nil }
        self.screen = screen
        restingExtras = defaults
        cluster = defaults
        layout(size: size)
    }

    private func fields(_ part: Part) -> LoomRecord {
        guard case let .record(value)? = cluster[part.rawValue] else { return [:] }
        return value
    }

    func isBuilt(_ part: Part) -> Bool { fields(part)["built"]?.isTruthy == true }
    func isRevealed(_ part: Part) -> Bool { fields(part)["vis"]?.isTruthy == true }

    private func set(_ part: Part, _ changes: [String: Value]) {
        let previous = fields(part)
        guard changes.contains(where: { previous[$0.key] != $0.value }) else { return }
        cluster[part.rawValue] = .record(previous.merging(changes))
        dirty = true
    }

    func extra(_ fields: [String: Value]) {
        for (key, value) in fields where cluster[key] != value { cluster[key] = value; dirty = true }
    }

    func flush(animated: Bool = false, timing: ChatInputPartUpdateTiming = .layout) {
        guard dirty else { return }
        dirty = false
        inCATransaction(animated: animated) { _ = screen.handle("cluster", [.record(cluster)], timing: timing) }
    }

    func layout(size: NSSize) { extra(["w": loomD(size.width), "h": loomD(size.height)]) }

    func reveal(_ part: Part, _ vis: Bool) { set(part, ["vis": .bool(vis)]) }

    func mountSendForEntrance() {
        guard screen.isAttached, !isRevealed(.send) else { return }
        reveal(.send, true)
        flush(timing: .immediate)
    }

    func activate(_ next: Part, replacing previous: Part, plan: LoomRecord) {
        let motion = ChatInputRootPlanner.shared.resolve("sendActivation", [
            .record(plan), .bool(next != previous), .double(CACurrentMediaTime())
        ], document: screen.documentHost, cache: false)
        if case let .record(fields)? = motion["incoming"] { set(next, fields.dictionary) }
        if case let .record(fields)? = motion["outgoing"] { set(previous, fields.dictionary) }
        flush()
    }

    func pressContent(_ part: Part, transform: CATransform3D?, motion: LoomGlassPressMotion) {
        guard isBuilt(part), let presenter = screen.presenter else { return }
        presenter.view.pressGlass(id: presenter.prefix + part.rawValue + ".press", transform: transform, motion: motion)
    }

    func voice(video: Bool, animated: Bool) {
        let animate = animated && lastVideo != nil && lastVideo != video
        lastVideo = video
        flush()
        set(.voice, ["video": .bool(video)])
        flush(animated: animate)
    }

    func cancelIcon(_ image: CGImage?) {
        let icon = image?.backingSize ?? .zero
        set(.cancel, [
            "icon": images.replaceSlot("cancel", image),
            "iconW": loomD(icon.width), "iconH": loomD(icon.height),
        ])
    }

    func applyMetrics(_ layout: LoomRecord) {
        if case let .record(slow)? = layout["slow"] { set(.slow, slow.dictionary) }
        if case let .record(paid)? = layout["paid"] { set(.paid, paid.dictionary) }
    }

    func paidShown(_ shown: Bool) { set(.paid, ["shown": .bool(shown)]) }

    func showSend(_ shown: Bool, motion: String?) {
        inCATransaction(animated: motion == "fly" || motion == "animate") {
            if motion == "fly" {
                screen.handle("show", [.bool(shown), flight(editing: false, finishing: false)])
            } else {
                screen.handle("field", [.bool(shown)])
            }
        }
    }

    func flight(editing: Bool, finishing: Bool) -> Value {
        let offset = editing ? NSPoint.zero : ChatInputSendModel.planeFlightOffset
        return ChatInputRootPlanner.shared.resolve("sendFlight", [
            loomD(offset.x), loomD(offset.y), .double(CACurrentMediaTime()), .string(finishing ? "finish" : "send")
        ], document: screen.documentHost, cache: false)["send"] ?? .null
    }
}

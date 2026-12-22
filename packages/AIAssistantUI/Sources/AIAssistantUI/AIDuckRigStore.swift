import Foundation
import LoomCore

final class AIDuckRigStore {
    static let shared = AIDuckRigStore()
    static var log: ((String) -> Void)?
    static let rendererKey = "TGDuckRenderer"
    static let oldestRendererKey = "TGDuckRendererOldest"
    static let drawingChanged = Notification.Name("AIDuckRigStoreDrawingChanged")
    static let lostGrace: TimeInterval = 2
    static let rigPath = "Contents/Resources/Duck/duck.rig.xz"
    static let stillsChanged = Notification.Name("AIDuckRigStoreStillsChanged")
    static let stillSide = 256

    private var available = false
    private var settledStamp: String?
    private var loadingStamp: String?
    private var waiting: [() -> Void] = []
    private var stills: [String: LoomPixelImage] = [:]
    private var wantedStills: [(key: String, request: AIDuckFrameRequest)] = []
    private var stillInFlight: String?
    private var stillClient: AIDuckRemote?
    private var drawing = false
    private var lostWork: DispatchWorkItem?
    private var probing = false
    private(set) var generation = 0

    var isAvailable: Bool {
        return available
    }

    var isDrawing: Bool {
        return available && drawing
    }

    func note(_ event: AIDuckRemote.Event) {
        switch event {
        case .drawing:
            lostWork?.cancel()
            lostWork = nil
            probing = false
            setDrawing(true)
        case .unavailable:
            guard drawing, lostWork == nil else {
                return
            }
            let work = DispatchWorkItem { [weak self] in
                self?.lostWork = nil
                self?.setDrawing(false)
            }
            lostWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + AIDuckRigStore.lostGrace, execute: work)
        }
    }

    private func setDrawing(_ value: Bool) {
        guard value != drawing else {
            return
        }
        drawing = value
        AIDuckRigStore.log?(value ? "Dictator draws the duck" : "Dictator stopped drawing the duck; the assistant shows its plain bubble")
        NotificationCenter.default.post(name: AIDuckRigStore.drawingChanged, object: nil)
    }

    func probe(_ style: AIDuckStyle) {
        guard available, !drawing, !probing, let name = AIDuckRigStore.poseName(clip: AIDuckPose.rest.key(style)) else {
            return
        }
        probing = true
        let key = AIDuckPose.rest.key(style)
        wantedStills.removeAll { $0.key == key }
        if stillInFlight != key {
            wantedStills.insert((key, AIDuckFrameRequest(pose: name, style: style, sample: AIDuckRigStore.stillSample(.rest), tag: key)), at: 0)
        }
        pumpStills()
    }

    static func stamp(_ app: URL?) -> String {
        guard let app else {
            return "none"
        }
        let file = app.appendingPathComponent(rigPath)
        let plist = app.appendingPathComponent("Contents/Info.plist")
        let attributes = [file, plist].map { try? FileManager.default.attributesOfItem(atPath: $0.path) }
        return zip([file, plist], attributes).map { url, attributes in
            guard let attributes else {
                return "\(url.path)|missing"
            }
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(url.path)|\(size)|\(modified)"
        }.joined(separator: "#")
    }

    static func supportsRemote(_ app: URL) -> Bool {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: app.appendingPathComponent(rigPath).path))?[.size] as? NSNumber, size.intValue > 0 else {
            return false
        }
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")), let info = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any] else {
            return false
        }
        guard let newest = (info[rendererKey] as? NSNumber)?.intValue else {
            return false
        }
        let oldest = (info[oldestRendererKey] as? NSNumber)?.intValue ?? newest
        return (oldest ... max(oldest, newest)).contains(Int(DuckWire.version))
    }

    func isSettled(for app: URL?) -> Bool {
        return settledStamp != nil && settledStamp == AIDuckRigStore.stamp(app)
    }

    func prepare(app: URL?, completion: @escaping () -> Void) {
        let stamp = AIDuckRigStore.stamp(app)
        if settledStamp == stamp {
            completion()
            return
        }
        waiting.append(completion)
        if loadingStamp == stamp {
            return
        }
        loadingStamp = stamp
        guard let app else {
            finish(stamp, false)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let supported = AIDuckRigStore.supportsRemote(app)
            DispatchQueue.main.async {
                guard let self, self.loadingStamp == stamp else {
                    return
                }
                AIDuckRigStore.log?(supported ? "duck frames come from Dictator at \(app.path)" : "Dictator at \(app.path) can't draw the duck; the assistant shows its plain bubble")
                self.finish(stamp, supported)
            }
        }
    }

    private func finish(_ stamp: String, _ supported: Bool) {
        available = supported
        settledStamp = stamp
        loadingStamp = nil
        generation += 1
        stills = [:]
        wantedStills = []
        stillInFlight = nil
        probing = false
        stillClient?.close()
        stillClient = nil
        lostWork?.cancel()
        lostWork = nil
        setDrawing(false)
        let callbacks = waiting
        waiting = []
        callbacks.forEach { $0() }
    }

    static func poseName(clip: String) -> String? {
        guard let dash = clip.firstIndex(of: "-") else {
            return nil
        }
        let style = clip[..<dash]
        let pose = clip[clip.index(after: dash)...]
        return style == "yellow" ? "yellow-\(pose)" : String(pose)
    }

    static func stillSample(_ pose: AIDuckPose) -> Double {
        switch pose {
        case .rest, .chat:
            return 0
        case .laptop, .detective:
            return 120
        }
    }

    func still(_ style: AIDuckStyle, _ pose: AIDuckPose) -> LoomPixelImage? {
        let key = pose.key(style)
        if let image = stills[key] {
            return image
        }
        guard available, let name = AIDuckRigStore.poseName(clip: key) else {
            return nil
        }
        if stillInFlight != key, !wantedStills.contains(where: { $0.key == key }) {
            wantedStills.append((key, AIDuckFrameRequest(pose: name, style: style, sample: AIDuckRigStore.stillSample(pose), tag: key)))
        }
        pumpStills()
        return nil
    }

    private func pumpStills() {
        guard stillInFlight == nil, !wantedStills.isEmpty else {
            return
        }
        let next = wantedStills.removeFirst()
        stillInFlight = next.key
        let client: AIDuckRemote
        if let stillClient {
            client = stillClient
        } else {
            client = AIDuckRemote(slots: 1, maxInFlight: 1)
            client.onFrame = { [weak self] frame in
                self?.stillArrived(frame)
            }
            client.onEvent = { [weak self] event in
                self?.note(event)
            }
            stillClient = client
        }
        client.request(next.request, configuration: AIDuckRemote.Configuration(width: AIDuckRigStore.stillSide, height: AIDuckRigStore.stillSide, colorSpace: nil))
    }

    private func stillArrived(_ frame: AIDuckRemoteFrame) {
        guard frame.request.tag == stillInFlight else {
            return
        }
        stillInFlight = nil
        if frame.image == nil {
            probing = false
        }
        if let image = frame.image {
            stills[frame.request.tag] = image
            NotificationCenter.default.post(name: AIDuckRigStore.stillsChanged, object: nil)
        }
        pumpStills()
    }
}

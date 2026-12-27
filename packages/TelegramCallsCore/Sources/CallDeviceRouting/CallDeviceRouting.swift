public struct CaptureDeviceCandidate: Equatable {
    public let uniqueID: String
    public let isAvailable: Bool
    public init(uniqueID: String, isAvailable: Bool) {
        self.uniqueID = uniqueID
        self.isAvailable = isAvailable
    }
}

public typealias DevicesUpdate = (camera: String?, input: String?, output: String?, sampleUpdateIndex: Int?)

public struct DevicesChangeTracker {
    private var camera: String?
    private var input: String?
    private var output: String?
    private var sampleIndex: Int?

    public init() {}

    public mutating func update(camera: String?, input: String?, output: String?, sampleIndex: Int) -> DevicesUpdate {
        let sampleChanged = self.sampleIndex != sampleIndex
        let result: DevicesUpdate = (
            camera: self.camera != camera ? camera : nil,
            input: self.input != input || sampleChanged ? input : nil,
            output: self.output != output || sampleChanged ? output : nil,
            sampleUpdateIndex: sampleChanged ? sampleIndex : nil
        )
        self.camera = camera
        self.input = input
        self.output = output
        self.sampleIndex = sampleIndex
        return result
    }
}

public enum CallDeviceSelection {
    public static func defaultFirst<Device>(_ devices: [Device], defaultDevice: Device?, id: (Device) -> String) -> [Device] {
        guard !devices.isEmpty, let defaultDevice else { return devices }
        let defaultID = id(defaultDevice)
        var ordered = devices
        ordered.removeAll { id($0) == defaultID }
        ordered.insert(defaultDevice, at: 0)
        return ordered
    }

    public static func resolveCaptureDeviceId(selectedId: String?, candidates: [CaptureDeviceCandidate], defaultId: String?) -> String? {
        if let selectedId, let device = candidates.first(where: { $0.uniqueID == selectedId }), device.isAvailable {
            return device.uniqueID
        }
        return defaultId ?? (candidates.isEmpty ? nil : "")
    }

    public static func resolveOutputDeviceId(selectedId: String?, available: [String], defaultId: String?) -> String? {
        if let selectedId, available.contains(selectedId) {
            return selectedId
        }
        return defaultId
    }
}

import Dispatch
import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest

private final class FakeWindowsCaptureRegistry: WindowsCaptureRegistry {
    private let lock = NSLock()
    private var subkeys: [String: [String]] = [:]
    private var strings: [String: String] = [:]
    private var dwords: [String: UInt32] = [:]
    private var binaries: [String: Data] = [:]
    private var defaultOut: String?
    private var defaultIn: String?
    private var calls = [Bool: String]()
    private var snapshots = [String: [[String]]]()
    private var counts = [String: Int]()
    let readCallDefault = DispatchSemaphore(value: 0)

    func setCallDefault(_ id: String?, capture: Bool) {
        lock.withLock { calls[capture] = id }
    }

    func defaultCommunicationsID(capture: Bool) -> String? {
        defer { readCallDefault.signal() }
        return lock.withLock { calls[capture] }
    }

    func supply(_ lists: [[String]], at path: String) {
        lock.withLock { snapshots[normalized(path)] = lists }
    }

    func reads(at path: String) -> Int {
        lock.withLock { counts[normalized(path), default: 0] }
    }

    private func normalized(_ path: String) -> String { path.lowercased() }
    private func valueKey(_ path: String, _ name: String) -> String { normalized(path) + "\u{0}" + name.lowercased() }

    func addSubkey(_ child: String, under parent: String) {
        lock.withLock {
            let key = normalized(parent)
            var list = subkeys[key, default: []]
            if !list.contains(child) { list.append(child) }
            subkeys[key] = list
        }
    }

    func removeSubkey(_ child: String, under parent: String) {
        lock.withLock {
            let key = normalized(parent)
            subkeys[key]?.removeAll { $0 == child }
        }
    }

    func setString(_ value: String, for name: String, at path: String) {
        lock.withLock { strings[valueKey(path, name)] = value }
    }

    func setDWord(_ value: UInt32, for name: String, at path: String) {
        lock.withLock { dwords[valueKey(path, name)] = value }
    }

    func setBinary(_ value: Data, for name: String, at path: String) {
        lock.withLock { binaries[valueKey(path, name)] = value }
    }

    func setDefaultWaveName(_ name: String?, capture: Bool) {
        lock.withLock {
            if capture { defaultIn = name } else { defaultOut = name }
        }
    }

    func subkeyNames(at path: String) -> [String] {
        lock.withLock {
            let key = normalized(path)
            let index = counts[key, default: 0]
            counts[key] = index + 1
            if let lists = snapshots[key] {
                return lists.indices.contains(index) ? lists[index] : []
            }
            return subkeys[key] ?? []
        }
    }

    func stringValue(_ name: String, at path: String) -> String? {
        lock.withLock { strings[valueKey(path, name)] }
    }

    func dwordValue(_ name: String, at path: String) -> UInt32? {
        lock.withLock { dwords[valueKey(path, name)] }
    }

    func binaryValue(_ name: String, at path: String) -> Data? {
        lock.withLock { binaries[valueKey(path, name)] }
    }

    func defaultWaveName(capture: Bool) -> String? {
        lock.withLock { capture ? defaultIn : defaultOut }
    }
}

final class WindowsRegistryCaptureSourceTests: XCTestCase {
    private let renderRoot = #"SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render"#
    private let captureRoot = #"SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Capture"#
    private let videoCameraClass = #"SYSTEM\CurrentControlSet\Control\DeviceClasses\{e5323777-f976-4f5b-9b55-b94699c46e44}"#
    private let videoClass = #"SYSTEM\CurrentControlSet\Control\DeviceClasses\{6994ad05-93ef-11d0-a3cc-00a0c9223196}"#
    private let enumRoot = #"SYSTEM\CurrentControlSet\Enum"#
    private let directShowCameras = #"SOFTWARE\Classes\CLSID\{860BB310-5D01-11d0-BD3B-00A0C911CE86}\Instance"#

    private let friendlyProperty = "{a45c254e-df1c-4efd-8020-67d146a850e0},14"
    private let descProperty = "{a45c254e-df1c-4efd-8020-67d146a850e0},2"
    private let adapterProperty = "{b3f8fa53-0004-438e-9003-51a46e139bfc},6"
    private let formatProperty = "{f19f064d-082c-4e27-bc73-6882a1bb8e4c},0"

    private func addAudioEndpoint(
        to registry: FakeWindowsCaptureRegistry,
        capture: Bool,
        guid: String,
        state: UInt32 = 1,
        explicitName: String? = nil,
        description: String? = nil,
        adapter: String? = nil,
        level0: UInt32? = nil,
        role0: Data? = nil,
        sampleRate: UInt32? = nil
    ) {
        let root = capture ? captureRoot : renderRoot
        let path = root + #"\"# + guid
        let props = path + #"\Properties"#
        registry.addSubkey(guid, under: root)
        registry.setDWord(state, for: "DeviceState", at: path)
        if let explicitName { registry.setString(explicitName, for: friendlyProperty, at: props) }
        if let description { registry.setString(description, for: descProperty, at: props) }
        if let adapter { registry.setString(adapter, for: adapterProperty, at: props) }
        if let level0 { registry.setDWord(level0, for: "Level:0", at: path) }
        if let role0 { registry.setBinary(role0, for: "Role:0", at: path) }
        if let sampleRate { registry.setBinary(makeFormatBlob(sampleRate: sampleRate), for: formatProperty, at: props) }
    }

    private func makeFormatBlob(sampleRate: UInt32) -> Data {
        var bytes = [UInt8](repeating: 0, count: 24)
        bytes[0] = 0x41
        bytes[4] = 0x01
        bytes[8] = 0xfe
        bytes[9] = 0xff
        bytes[10] = 0x02
        bytes[12] = UInt8(truncatingIfNeeded: sampleRate)
        bytes[13] = UInt8(truncatingIfNeeded: sampleRate >> 8)
        bytes[14] = UInt8(truncatingIfNeeded: sampleRate >> 16)
        bytes[15] = UInt8(truncatingIfNeeded: sampleRate >> 24)
        return Data(bytes)
    }

    private func makeSystemTime(year: UInt16, month: UInt16, day: UInt16, hour: UInt16, minute: UInt16, second: UInt16, millisecond: UInt16 = 0) -> Data {
        let words: [UInt16] = [year, month, 0, day, hour, minute, second, millisecond]
        return Data(words.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] })
    }

    func testListsOnlyActiveAudioEndpointsAndBuildsFriendlyNames() {
        let registry = FakeWindowsCaptureRegistry()
        addAudioEndpoint(to: registry, capture: false, guid: "{4D35F08F-644E-416C-85A7-1CCD4BCDF657}", state: 1, description: "Main 1/2", adapter: "Minifuse 2", level0: 41)
        addAudioEndpoint(to: registry, capture: false, guid: "{68B4F71D-BD0A-443C-9650-A172C77E63FF}", state: 1, explicitName: "Studio Monitor (HDMI)", level0: 15)
        addAudioEndpoint(to: registry, capture: false, guid: "{021B7C81-FC28-4907-9B52-88D3A8334650}", state: 4, description: "Speakers", adapter: "Unplugged")
        addAudioEndpoint(to: registry, capture: false, guid: "{853C9862-0213-4B7B-92AA-9D5478D06DCD}", state: 8, description: "Speakers", adapter: "NotPresent")
        addAudioEndpoint(to: registry, capture: false, guid: "{0FFE1B43-8E29-494B-84F2-EE9D8E083DAB}", state: 0x1000_0001, description: "Headphones", adapter: "Disabled")
        addAudioEndpoint(to: registry, capture: false, guid: "not-a-guid", state: 1, description: "Bad", adapter: "Bad")

        addAudioEndpoint(to: registry, capture: true, guid: "{54F52A99-AB9E-4309-890C-F85D5CE86454}", state: 1, description: "Microphone", adapter: "HyperX SoloCast")
        addAudioEndpoint(to: registry, capture: true, guid: "{E50C12A0-7778-4403-A7E7-13687A1D2A29}", state: 1, description: "Input 1/2", adapter: "Minifuse 2")
        addAudioEndpoint(to: registry, capture: true, guid: "{4D51FFC7-2E77-4A47-9E30-2C8013E6B7EE}", state: 0x1000_0004, description: "Front In", adapter: "Realtek")

        let source = WindowsRegistryCaptureSource(registry: registry)
        let devices = WindowsCaptureDevices(source: source)
        XCTAssertEqual(devices.audioOutputs.map(\.uniqueID), [
            "{0.0.0.00000000}.{4d35f08f-644e-416c-85a7-1ccd4bcdf657}",
            "{0.0.0.00000000}.{68b4f71d-bd0a-443c-9650-a172c77e63ff}"
        ])
        XCTAssertEqual(devices.audioOutputs.map(\.localizedName), [
            "Main 1/2 (Minifuse 2)",
            "Studio Monitor (HDMI)"
        ])
        XCTAssertEqual(Set(devices.audioOutputs.map(\.id)).count, 2)

        XCTAssertEqual(devices.microphones.map(\.uniqueID), [
            "{0.0.1.00000000}.{e50c12a0-7778-4403-a7e7-13687a1d2a29}",
            "{0.0.1.00000000}.{54f52a99-ab9e-4309-890c-f85d5ce86454}"
        ])
        XCTAssertEqual(devices.microphones.map(\.localizedName), [
            "Input 1/2 (Minifuse 2)",
            "Microphone (HyperX SoloCast)"
        ])
        XCTAssertTrue(devices.microphones.allSatisfy { !$0.capturesVideo && !$0.capturesMuxedMedia && $0.isConnected && !$0.isSuspended })
    }

    func testDefaultAudioSelectionPrefersLiveWaveNameThenRoleThenLevel() {
        let registry = FakeWindowsCaptureRegistry()
        let first = "{11111111-1111-1111-1111-111111111111}"
        let second = "{22222222-2222-2222-2222-222222222222}"
        let third = "{33333333-3333-3333-3333-333333333333}"
        addAudioEndpoint(to: registry, capture: false, guid: first, description: "Alpha Output", adapter: "Card A", level0: 10, role0: makeSystemTime(year: 2025, month: 1, day: 1, hour: 10, minute: 0, second: 0))
        addAudioEndpoint(to: registry, capture: false, guid: second, description: "Long Named Speakers", adapter: "Ultra High Definition Audio Device", level0: 40, role0: makeSystemTime(year: 2026, month: 5, day: 12, hour: 12, minute: 30, second: 0))
        addAudioEndpoint(to: registry, capture: false, guid: third, description: "Zeta Output", adapter: "Card Z", level0: 50)

        let source = WindowsRegistryCaptureSource(registry: registry)
        let devices = WindowsCaptureDevices(source: source)
        XCTAssertEqual(devices.defaultAudioOutputID, "{0.0.0.00000000}.\(second)")

        registry.setDefaultWaveName("Zeta Output (Card Z)", capture: false)
        XCTAssertEqual(devices.defaultAudioOutputID, "{0.0.0.00000000}.\(third)")

        let truncated = "Long Named Speakers (Ultra High"
        registry.setDefaultWaveName(truncated, capture: false)
        XCTAssertEqual(devices.defaultAudioOutputID, "{0.0.0.00000000}.\(second)")

        addAudioEndpoint(to: registry, capture: true, guid: first, description: "Aux Mic", adapter: "Onboard", level0: 5)
        addAudioEndpoint(to: registry, capture: true, guid: second, description: "USB Mic", adapter: "Podcaster", level0: 20)
        XCTAssertEqual(devices.defaultMicrophone?.uniqueID, "{0.0.1.00000000}.\(second)")
        registry.setDefaultWaveName("Aux Mic (Onboard)", capture: true)
        XCTAssertEqual(devices.defaultMicrophone?.uniqueID, "{0.0.1.00000000}.\(first)")
    }

    func testCommunicationsDevicesWinOverIdenticalNamesAndRoles() {
        let registry = FakeWindowsCaptureRegistry()
        let a = "{aaaaaaaa-1111-1111-1111-111111111111}"
        let b = "{bbbbbbbb-2222-2222-2222-222222222222}"
        let devices = WindowsCaptureDevices(source: WindowsRegistryCaptureSource(registry: registry))
        for capture in [false, true] {
            addAudioEndpoint(to: registry, capture: capture, guid: a, explicitName: "USB headset", level0: capture ? 5 : 1)
            addAudioEndpoint(to: registry, capture: capture, guid: b, explicitName: "USB headset", level0: capture ? 1 : 5)
            registry.setDefaultWaveName("USB headset", capture: capture)
        }
        let input = "{0.0.1.00000000}." + b
        let output = "{0.0.0.00000000}." + a
        registry.setCallDefault(input.uppercased(), capture: true)
        registry.setCallDefault(output, capture: false)
        XCTAssertEqual(devices.microphones.count, 2)
        XCTAssertEqual(devices.audioOutputs.count, 2)
        XCTAssertEqual(registry.readCallDefault.wait(timeout: .now()), .timedOut)
        XCTAssertEqual(devices.defaultMicrophone?.uniqueID, input)
        XCTAssertEqual(devices.defaultAudioOutputID, output)
        registry.removeSubkey(b, under: captureRoot)
        XCTAssertEqual(devices.defaultMicrophone?.uniqueID, "{0.0.1.00000000}." + a)
        registry.addSubkey(b, under: captureRoot)
        XCTAssertEqual(devices.defaultMicrophone?.uniqueID, input)
    }

    func testUnavailableLookupKeepsLegacyChoiceButMissingDeviceUsesFirstActive() {
        let registry = FakeWindowsCaptureRegistry()
        let a = "{aaaaaaaa-1111-1111-1111-111111111111}"
        let b = "{bbbbbbbb-2222-2222-2222-222222222222}"
        let c = "{cccccccc-3333-3333-3333-333333333333}"
        let devices = WindowsCaptureDevices(source: WindowsRegistryCaptureSource(registry: registry))
        XCTAssertEqual(devices.defaultAudioOutputID, "")
        XCTAssertNil(devices.defaultMicrophone)
        addAudioEndpoint(to: registry, capture: false, guid: a, explicitName: "First")
        addAudioEndpoint(to: registry, capture: false, guid: b, explicitName: "Second")
        addAudioEndpoint(to: registry, capture: false, guid: c, state: 2, explicitName: "Disabled")
        registry.setDefaultWaveName("Second", capture: false)
        XCTAssertEqual(devices.defaultAudioOutputID, "{0.0.0.00000000}." + b)
        for id in ["", "invalid", "{0.0.1.00000000}." + b, "{0.0.0.00000000}." + c] {
            registry.setCallDefault(id, capture: false)
            XCTAssertEqual(devices.defaultAudioOutputID, "{0.0.0.00000000}." + a)
        }
    }

    func testMissingCommunicationsDeviceUsesLocalizedFirstEndpoint() {
        let registry = FakeWindowsCaptureRegistry()
        let echo = "{aaaaaaaa-1111-1111-1111-111111111111}"
        let zebra = "{bbbbbbbb-2222-2222-2222-222222222222}"
        addAudioEndpoint(to: registry, capture: false, guid: echo, explicitName: "Écho")
        addAudioEndpoint(to: registry, capture: false, guid: zebra, explicitName: "Zebra")
        registry.setCallDefault("{0.0.0.00000000}.{cccccccc-3333-3333-3333-333333333333}", capture: false)

        let source = WindowsRegistryCaptureSource(registry: registry)
        let result = source.endpointsForCalls(.render)
        XCTAssertEqual(result.endpoints.map(\.name), ["Écho", "Zebra"])
        XCTAssertEqual(result.preferredID, result.endpoints.first?.id)
    }

    func testOneEndpointListPerDefaultReadDuringDeviceChanges() {
        let registry = FakeWindowsCaptureRegistry()
        let a = "{aaaaaaaa-1111-1111-1111-111111111111}"
        let b = "{bbbbbbbb-2222-2222-2222-222222222222}"
        let c = "{cccccccc-3333-3333-3333-333333333333}"
        for id in [a, b, c] {
            addAudioEndpoint(to: registry, capture: false, guid: id, explicitName: "Headset")
        }
        registry.supply([[a, b], [b, c], []], at: renderRoot)
        registry.setCallDefault("{0.0.0.00000000}." + c, capture: false)
        let devices = WindowsCaptureDevices(source: WindowsRegistryCaptureSource(registry: registry))
        XCTAssertEqual(devices.defaultAudioOutputID, "{0.0.0.00000000}." + a)
        XCTAssertEqual(devices.defaultAudioOutputID, "{0.0.0.00000000}." + c)
        XCTAssertEqual(devices.defaultAudioOutputID, "")
        XCTAssertEqual(registry.reads(at: renderRoot), 3)
    }

    func testObserverTracksCommunicationRoleWithUnchangedDeviceList() {
        let registry = FakeWindowsCaptureRegistry()
        let a = "{aaaaaaaa-1111-1111-1111-111111111111}"
        let b = "{bbbbbbbb-2222-2222-2222-222222222222}"
        for id in [a, b] {
            addAudioEndpoint(to: registry, capture: true, guid: id, explicitName: "Headset")
        }
        registry.setCallDefault("{0.0.1.00000000}." + a, capture: true)
        let devices = WindowsCaptureDevices(source: WindowsRegistryCaptureSource(registry: registry, interval: 0.1))
        let queue = DispatchQueue(label: "call-default-test")
        let changed = DispatchSemaphore(value: 0)
        let observation = devices.observeChanges(on: queue) {
            dispatchPrecondition(condition: .onQueue(queue))
            changed.signal()
        }
        defer { observation.cancel() }
        XCTAssertEqual(registry.readCallDefault.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(changed.wait(timeout: .now() + 0.35), .timedOut)
        registry.setCallDefault("{0.0.1.00000000}." + b, capture: true)
        XCTAssertEqual(changed.wait(timeout: .now() + 4), .success)
        XCTAssertEqual(changed.wait(timeout: .now() + 0.35), .timedOut)
        observation.cancel()
        registry.setCallDefault("{0.0.1.00000000}." + a, capture: true)
        XCTAssertEqual(changed.wait(timeout: .now() + 0.35), .timedOut)
    }

    func testCamerasDeduplicatePhysicalClassesAndIncludeVirtualCameras() {
        let registry = FakeWindowsCaptureRegistry()
        let camKey = #"##?#USB#VID_046D&PID_082D&MI_00#7&123456&0&0000#{e5323777-f976-4f5b-9b55-b94699c46e44}"#
        let camVideoKey = #"##?#USB#VID_046D&PID_082D&MI_00#7&123456&0&0000#{6994ad05-93ef-11d0-a3cc-00a0c9223196}"#
        let unpluggedKey = #"##?#USB#VID_046D&PID_0892&MI_00#7&999999&0&0000#{e5323777-f976-4f5b-9b55-b94699c46e44}"#
        let instance = #"USB\VID_046D&PID_082D&MI_00\7&123456&0&0000"#

        registry.addSubkey(camKey, under: videoCameraClass)
        registry.setString(instance, for: "DeviceInstance", at: videoCameraClass + #"\"# + camKey)
        registry.addSubkey("#GLOBAL", under: videoCameraClass + #"\"# + camKey)
        registry.setDWord(1, for: "Linked", at: videoCameraClass + "\\" + camKey + "\\#GLOBAL\\Control")
        registry.setString("@usbvideo.inf,%usbvideo.devicedesc%;HD Pro Webcam C920", for: "DeviceDesc", at: enumRoot + #"\"# + instance)

        registry.addSubkey(camVideoKey, under: videoClass)
        registry.setString(instance, for: "DeviceInstance", at: videoClass + #"\"# + camVideoKey)
        registry.addSubkey("#GLOBAL", under: videoClass + #"\"# + camVideoKey)
        registry.setDWord(1, for: "Linked", at: videoClass + "\\" + camVideoKey + "\\#GLOBAL\\Control")

        registry.addSubkey(unpluggedKey, under: videoCameraClass)
        registry.setString(#"USB\VID_046D&PID_0892&MI_00\7&999999&0&0000"#, for: "DeviceInstance", at: videoCameraClass + #"\"# + unpluggedKey)
        registry.addSubkey("#GLOBAL", under: videoCameraClass + #"\"# + unpluggedKey)
        registry.setDWord(0, for: "Linked", at: videoCameraClass + "\\" + unpluggedKey + "\\#GLOBAL\\Control")

        registry.addSubkey("{A3FCE0F5-3493-419F-958A-ABA1250EC20B}", under: directShowCameras)
        registry.setString("OBS Virtual Camera", for: "FriendlyName", at: directShowCameras + #"\{A3FCE0F5-3493-419F-958A-ABA1250EC20B}"#)
        registry.addSubkey("{7BBFF097-B3FB-4B26-B685-7A998DE7CEAC}", under: directShowCameras)
        registry.setString("HD Pro Webcam C920", for: "FriendlyName", at: directShowCameras + #"\{7BBFF097-B3FB-4B26-B685-7A998DE7CEAC}"#)
        registry.setString(#"\\?\usb#vid_046d&pid_082d&mi_00#7&123456&0&0000#{65e8773d-8f56-11d0-a3b9-00a0c9223196}\global"#, for: "DevicePath", at: directShowCameras + #"\{7BBFF097-B3FB-4B26-B685-7A998DE7CEAC}"#)
        registry.addSubkey("{00000000-0000-0000-0000-000000000001}", under: directShowCameras)
        registry.setString("Old Disconnected Camera", for: "FriendlyName", at: directShowCameras + #"\{00000000-0000-0000-0000-000000000001}"#)
        registry.setString(#"\\?\usb#vid_046d&pid_0892&mi_00#7&999999&0&0000#{65e8773d-8f56-11d0-a3b9-00a0c9223196}\global"#, for: "DevicePath", at: directShowCameras + #"\{00000000-0000-0000-0000-000000000001}"#)

        let source = WindowsRegistryCaptureSource(registry: registry)
        let devices = WindowsCaptureDevices(source: source)
        let cameras = devices.cameras(includingMuxed: false)
        XCTAssertEqual(cameras.map(\.localizedName), ["HD Pro Webcam C920", "OBS Virtual Camera"])
        XCTAssertEqual(cameras.map(\.uniqueID), [
            #"\\?\usb#vid_046d&pid_082d&mi_00#7&123456&0&0000"#,
            "{a3fce0f5-3493-419f-958a-aba1250ec20b}"
        ])
        XCTAssertTrue(cameras.allSatisfy { $0.capturesVideo && !$0.capturesMuxedMedia && $0.isConnected && !$0.isSuspended })
        XCTAssertEqual(devices.defaultCamera?.localizedName, "HD Pro Webcam C920")
    }

    func testObserveChangesThroughRegistrySourceFiresOnQueueOnlyOnChanges() {
        let registry = FakeWindowsCaptureRegistry()
        let first = "{4D35F08F-644E-416C-85A7-1CCD4BCDF657}"
        let second = "{68B4F71D-BD0A-443C-9650-A172C77E63FF}"
        addAudioEndpoint(to: registry, capture: false, guid: first, description: "Main 1/2", adapter: "Minifuse 2")

        let source = WindowsRegistryCaptureSource(registry: registry, interval: 0.05)
        let devices = WindowsCaptureDevices(source: source)
        let queue = DispatchQueue(label: "windows-capture-changes-test")
        let changed = DispatchSemaphore(value: 0)
        let observation = devices.observeChanges(on: queue) {
            dispatchPrecondition(condition: .onQueue(queue))
            changed.signal()
        }
        XCTAssertEqual(changed.wait(timeout: .now() + 0.25), .timedOut)

        addAudioEndpoint(to: registry, capture: false, guid: second, description: "Monitor", adapter: "HDMI")
        XCTAssertEqual(changed.wait(timeout: .now() + 5), .success)
        while changed.wait(timeout: .now() + 0.15) == .success {}

        registry.setDefaultWaveName("Monitor (HDMI)", capture: false)
        XCTAssertEqual(changed.wait(timeout: .now() + 5), .success)
        while changed.wait(timeout: .now() + 0.15) == .success {}

        observation.cancel()
        registry.removeSubkey(second, under: renderRoot)
        XCTAssertEqual(changed.wait(timeout: .now() + 0.25), .timedOut)
    }

    func testObserveSampleRatesThroughRegistrySourceFiresOnlyOnRateChange() {
        let registry = FakeWindowsCaptureRegistry()
        let guid = "{4D35F08F-644E-416C-85A7-1CCD4BCDF657}"
        addAudioEndpoint(to: registry, capture: false, guid: guid, description: "Main 1/2", adapter: "Minifuse 2", sampleRate: 44_100)

        let source = WindowsRegistryCaptureSource(registry: registry, interval: 0.05)
        let devices = WindowsCaptureDevices(source: source)
        let outputs = devices.audioOutputs
        XCTAssertEqual(outputs.count, 1)

        let changed = DispatchSemaphore(value: 0)
        let observation = devices.observeSampleRates(of: outputs) { changed.signal() }
        XCTAssertEqual(changed.wait(timeout: .now() + 0.25), .timedOut)

        registry.setBinary(makeFormatBlob(sampleRate: 48_000), for: formatProperty, at: renderRoot + #"\"# + guid + #"\Properties"#)
        XCTAssertEqual(changed.wait(timeout: .now() + 5), .success)
        while changed.wait(timeout: .now() + 0.15) == .success {}

        observation.cancel()
        registry.setBinary(makeFormatBlob(sampleRate: 96_000), for: formatProperty, at: renderRoot + #"\"# + guid + #"\Properties"#)
        XCTAssertEqual(changed.wait(timeout: .now() + 0.25), .timedOut)
    }

    func testFormatNameAndTimestampParsingThroughRegistry() {
        let registry = FakeWindowsCaptureRegistry()
        let valid = "{aaaaaaaa-1111-1111-1111-111111111111}"
        let invalid = "{bbbbbbbb-2222-2222-2222-222222222222}"
        addAudioEndpoint(
            to: registry,
            capture: false,
            guid: valid,
            description: "@usbvideo.inf,%desc%;USB Camera",
            adapter: "USB Camera"
        )
        addAudioEndpoint(to: registry, capture: false, guid: invalid, explicitName: "Invalid Timestamp")

        let validRole = Data([0xaa]) + makeSystemTime(year: 2026, month: 5, day: 12, hour: 12, minute: 30, second: 0)
        let invalidRole = makeSystemTime(year: 2026, month: 13, day: 1, hour: 0, minute: 0, second: 0)
        let validPath = renderRoot + #"\"# + valid
        let invalidPath = renderRoot + #"\"# + invalid
        registry.setBinary(validRole.dropFirst(1), for: "Role:0", at: validPath)
        registry.setBinary(invalidRole, for: "Role:0", at: invalidPath)

        let formatPath = validPath + #"\Properties"#
        let formatBlob = makeFormatBlob(sampleRate: 48_000)
        let prefixedFormat = Data([0xff, 0xff]) + formatBlob
        registry.setBinary(prefixedFormat.dropFirst(2), for: formatProperty, at: formatPath)

        let source = WindowsRegistryCaptureSource(registry: registry)
        let outputID = "{0.0.0.00000000}." + valid
        XCTAssertEqual(source.audioEndpoints(.render).first { $0.id == outputID }?.name, "USB Camera")
        XCTAssertEqual(source.sampleRate(of: outputID), 48_000)
        XCTAssertEqual(source.endpointsForCalls(.render).preferredID, outputID)

        registry.setBinary(formatBlob, for: formatProperty, at: formatPath)
        XCTAssertEqual(source.sampleRate(of: outputID), 48_000)
        registry.setBinary(Data(count: 15), for: formatProperty, at: formatPath)
        XCTAssertNil(source.sampleRate(of: outputID))
        registry.setBinary(Data(repeating: 0, count: 24), for: formatProperty, at: formatPath)
        XCTAssertNil(source.sampleRate(of: outputID))
        registry.setBinary(makeFormatBlob(sampleRate: 100), for: formatProperty, at: formatPath)
        XCTAssertNil(source.sampleRate(of: outputID))
        XCTAssertNil(source.sampleRate(of: "invalid"))
        XCTAssertNil(WindowsRegistryCaptureSource.normalizedGUID("invalid"))
        registry.setBinary(Data(), for: "Role:0", at: validPath)
        XCTAssertNil(source.endpointsForCalls(.render).preferredID)
        for (name, adapter) in [("Minifuse 2", "Minifuse 2"), ("Straße", "STRASSE"), ("Café", "Cafe\u{301}")] {
            registry.setString(name, for: descProperty, at: formatPath)
            registry.setString(adapter, for: adapterProperty, at: formatPath)
            XCTAssertEqual(source.audioEndpoints(.render).first { $0.id == outputID }?.name, name)
        }
    }

    func testRustCaptureDecodersRejectTruncatedAndInvalidPackets() {
        XCTAssertNil(RustWindowsCapture.devices([]))
        XCTAssertNil(RustWindowsCapture.devices([2]))
        XCTAssertNil(RustWindowsCapture.devices([0, 1, 0, 0]))
        XCTAssertNil(RustWindowsCapture.cameraSections([2, 0, 0, 0, 0, 0, 0, 0, 0]))
        XCTAssertNil(RustWindowsCapture.cameraSections([0, 1, 0, 0]))
        XCTAssertEqual(RustWindowsCapture.devices([0, 0, 0, 0, 0])?.devices.count, 0)
        XCTAssertEqual(RustWindowsCapture.cameraSections([0, 0, 0, 0, 0, 0, 0, 0, 0])?.physical.count, 0)
    }

    func testTheRealSystemCanBeRead() {
        let devices = WindowsCaptureDevices()
        let cameras = devices.cameras(includingMuxed: true)
        XCTAssertEqual(Set(cameras.map(\.uniqueID)).count, cameras.count)
        XCTAssertTrue(cameras.allSatisfy { !$0.uniqueID.isEmpty && !$0.localizedName.isEmpty && $0.capturesVideo })
        let microphones = devices.microphones
        XCTAssertEqual(Set(microphones.map(\.uniqueID)).count, microphones.count)
        XCTAssertTrue(microphones.allSatisfy { !$0.uniqueID.isEmpty && !$0.localizedName.isEmpty && !$0.capturesVideo })
        if let defaultMic = devices.defaultMicrophone {
            XCTAssertTrue(microphones.contains { $0.uniqueID == defaultMic.uniqueID })
        }
        let outputs = devices.audioOutputs
        XCTAssertEqual(Set(outputs.map(\.uniqueID)).count, outputs.count)
        XCTAssertEqual(Set(outputs.map(\.id)).count, outputs.count)
        let output = devices.defaultAudioOutputID
        XCTAssertTrue(outputs.isEmpty ? output.isEmpty : outputs.contains { $0.uniqueID == output })
    }
}

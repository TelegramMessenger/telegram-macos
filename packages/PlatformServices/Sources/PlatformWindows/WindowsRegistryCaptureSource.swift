import Dispatch
import Foundation
import PlatformServices
import TelegramRust
#if os(Windows)
import PlatformWindowsAudioNative
import WinSDK
#endif

public protocol WindowsCaptureRegistry: AnyObject {
    func subkeyNames(at path: String) -> [String]
    func stringValue(_ name: String, at path: String) -> String?
    func dwordValue(_ name: String, at path: String) -> UInt32?
    func binaryValue(_ name: String, at path: String) -> Data?
    func defaultWaveName(capture: Bool) -> String?
    func defaultCommunicationsID(capture: Bool) -> String?
}

public extension WindowsCaptureRegistry {
    func defaultWaveName(capture: Bool) -> String? { nil }
    func defaultCommunicationsID(capture: Bool) -> String? { nil }
}

extension BidirectionalCollection where Element == UInt8 {
    func littleEndian(at offset: Int = 0, count: Int) -> UInt64 {
        dropFirst(offset).prefix(count).reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }
}

public final class WindowsRegistryCaptureSource: WindowsCaptureSource {
    private static let renderRoot = #"SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render"#
    private static let captureRoot = #"SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Capture"#
    private static let videoCameraClass = #"SYSTEM\CurrentControlSet\Control\DeviceClasses\{e5323777-f976-4f5b-9b55-b94699c46e44}"#
    private static let videoClass = #"SYSTEM\CurrentControlSet\Control\DeviceClasses\{6994ad05-93ef-11d0-a3cc-00a0c9223196}"#
    private static let enumRoot = #"SYSTEM\CurrentControlSet\Enum"#
    private static let directShowCameras = #"SOFTWARE\Classes\CLSID\{860BB310-5D01-11d0-BD3B-00A0C911CE86}\Instance"#

    private static let friendlyNameProperty = "{a45c254e-df1c-4efd-8020-67d146a850e0},14"
    private static let deviceDescProperty = "{a45c254e-df1c-4efd-8020-67d146a850e0},2"
    private static let adapterNameProperty = "{b3f8fa53-0004-438e-9003-51a46e139bfc},6"
    private static let deviceFormatProperty = "{f19f064d-082c-4e27-bc73-6882a1bb8e4c},0"

    private static let renderPrefix = "{0.0.0.00000000}."

    private let registry: WindowsCaptureRegistry
    private let interval: TimeInterval

    public init(registry: WindowsCaptureRegistry, interval: TimeInterval = 3) {
        self.registry = registry
        self.interval = interval.isFinite ? min(max(0.01, interval), 3600) : 3
    }

    public convenience init(interval: TimeInterval = 3) {
        #if os(Windows)
        self.init(registry: SystemWindowsCaptureRegistry(), interval: interval)
        #else
        self.init(registry: EmptyWindowsCaptureRegistry(), interval: interval)
        #endif
    }

    public func audioEndpoints(_ flow: WindowsAudioFlow) -> [WindowsAudioEndpoint] {
        rustEndpoints(flow, resolvingPreferred: false).endpoints
    }

    public func endpointsForCalls(_ flow: WindowsAudioFlow) -> (endpoints: [WindowsAudioEndpoint], preferredID: String?) {
        rustEndpoints(flow, resolvingPreferred: true)
    }

    public func cameras() -> [WindowsCamera] {
        var physical: [(key: String, texts: [String?])] = [], virtual = physical
        for classPath in [Self.videoCameraClass, Self.videoClass] {
            for deviceKey in registry.subkeyNames(at: classPath).sorted() {
                let devicePath = classPath + #"\"# + deviceKey
                guard let ref = registry.subkeyNames(at: devicePath).sorted().first(where: {
                    registry.dwordValue("Linked", at: devicePath + #"\"# + $0 + #"\Control"#) == 1
                }) else { continue }
                let refPath = devicePath + #"\"# + ref
                let instance = Self.cleanText(registry.stringValue("DeviceInstance", at: devicePath))
                physical.append((deviceKey, [
                    instance,
                    registry.stringValue("FriendlyName", at: refPath),
                    registry.stringValue("FriendlyName", at: refPath + #"\Device Parameters"#),
                    registry.stringValue("FriendlyName", at: devicePath),
                    instance.flatMap { registry.stringValue("FriendlyName", at: Self.enumRoot + #"\"# + $0) },
                    instance.flatMap { registry.stringValue("DeviceDesc", at: Self.enumRoot + #"\"# + $0) }
                ]))
            }
        }

        for instanceKey in registry.subkeyNames(at: Self.directShowCameras).sorted() {
            guard !instanceKey.isEmpty, !instanceKey.contains("\0"), !instanceKey.contains(#"\"#) else { continue }
            let path = Self.directShowCameras + #"\"# + instanceKey
            guard let name = Self.cleanText(registry.stringValue("FriendlyName", at: path)) else { continue }
            virtual.append((instanceKey, [name, Self.cleanText(registry.stringValue("DevicePath", at: path))]))
        }
        var input: [UInt8] = [1]
        for devices in [physical, virtual] {
            input.append(littleEndian: UInt32(devices.count))
            for device in devices {
                RustWindowsCapture.append(&input, device.key)
                for text in device.texts { RustWindowsCapture.appendOptional(&input, text) }
            }
        }
        guard let answer = telegram_windows_capture_cameras(0, input, input.count).bytes,
              let decoded = RustWindowsCapture.cameraSections(answer) else { return [] }
        return (decoded.physical + decoded.virtual).map { WindowsCamera(link: $0.id, name: $0.name) }
    }

    public func sampleRate(of outputID: String) -> UInt32? {
        let lower = outputID.lowercased()
        guard lower.hasPrefix(Self.renderPrefix) else { return nil }
        let guid = String(lower.dropFirst(Self.renderPrefix.count))
        guard let normalized = Self.normalizedGUID(guid) else { return nil }
        let propsPath = Self.renderRoot + #"\"# + normalized + #"\Properties"#
        guard let blob = registry.binaryValue(Self.deviceFormatProperty, at: propsPath) else { return nil }
        let input = [UInt8](blob)
        guard let bytes = telegram_windows_capture_sample_rate(0, input, input.count).bytes,
              bytes.count == 4 else { return nil }
        return UInt32(bytes.littleEndian(count: 4))
    }

    public func observeDeviceChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "windows-capture-registry-poll", qos: .utility))
        let milliseconds = max(10, Int(interval * 1000))
        timer.schedule(
            deadline: .now() + .milliseconds(milliseconds),
            repeating: .milliseconds(milliseconds),
            leeway: .milliseconds(max(5, milliseconds / 5))
        )
        timer.setEventHandler(handler: handler)
        timer.resume()
        return PlatformBlockObservation { timer.cancel() }
    }

    private func rustEndpoints(_ flow: WindowsAudioFlow, resolvingPreferred: Bool) -> (endpoints: [WindowsAudioEndpoint], preferredID: String?) {
        let capture = flow == .capture
        let root = capture ? Self.captureRoot : Self.renderRoot
        let communications = resolvingPreferred ? registry.defaultCommunicationsID(capture: capture) : nil
        var input: [UInt8] = [1, capture ? 1 : 0]
        RustWindowsCapture.appendOptional(&input, communications)
        RustWindowsCapture.appendOptional(&input, resolvingPreferred && communications == nil ? registry.defaultWaveName(capture: capture) : nil)
        let keys = registry.subkeyNames(at: root).sorted()
        input.append(littleEndian: UInt32(keys.count))
        for key in keys {
            let path = root + #"\"# + key
            RustWindowsCapture.append(&input, key)
            input.append(littleEndian: registry.dwordValue("DeviceState", at: path) ?? 0)
            let props = path + #"\Properties"#
            RustWindowsCapture.appendOptional(&input, registry.stringValue(Self.friendlyNameProperty, at: props))
            RustWindowsCapture.appendOptional(&input, registry.stringValue(Self.deviceDescProperty, at: props))
            RustWindowsCapture.appendOptional(&input, registry.stringValue(Self.adapterNameProperty, at: props))
            for name in ["Role:0", "Role:1", "Role:2"] {
                RustWindowsCapture.appendBlob(&input, registry.binaryValue(name, at: path))
            }
            for name in ["Level:0", "Level:1", "Level:2"] {
                input.append(littleEndian: registry.dwordValue(name, at: path) ?? 0)
            }
        }
        guard let answer = telegram_windows_capture_audio(0, input, input.count).bytes,
              let decoded = RustWindowsCapture.devices(answer) else { return ([], nil) }
        let endpoints = decoded.devices.map { WindowsAudioEndpoint(id: $0.id, name: $0.name, state: WindowsAudioEndpoint.active) }
        guard let communications else { return (endpoints, decoded.preferredID) }
        let key = communications.utf8.allSatisfy { $0 < 128 } ? communications.lowercased() : ""
        return (endpoints, endpoints.first { $0.id == key }?.id ?? endpoints.first?.id)
    }

    static func cleanText(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let scalars = raw.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7f }
        let trimmed = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func normalizedGUID(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 38, trimmed.first == "{", trimmed.last == "}" else { return nil }
        let inner = trimmed.dropFirst().dropLast()
        let parts = inner.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [8, 4, 4, 4, 12],
              parts.allSatisfy({ $0.allSatisfy(\.isHexDigit) }) else { return nil }
        return trimmed.lowercased()
    }

}

enum RustWindowsCapture {
    typealias Device = (id: String, name: String)

    static func append(_ output: inout [UInt8], _ text: String) {
        output.append(littleEndian: UInt32(text.utf8.count))
        output.append(contentsOf: text.utf8)
    }

    static func appendOptional(_ output: inout [UInt8], _ text: String?) {
        guard let text else { return output.append(0) }
        output.append(1)
        append(&output, text)
    }

    static func appendBlob(_ output: inout [UInt8], _ data: Data?) {
        output.append(littleEndian: UInt32(data?.count ?? 0))
        if let data { output.append(contentsOf: data) }
    }

    static func devices(_ data: [UInt8]) -> (devices: [Device], preferredID: String?)? {
        var rest = data[...]
        guard let preferred = readOptional(&rest), let devices = readDevices(&rest), rest.isEmpty else { return nil }
        return (devices, preferred)
    }

    static func cameraSections(_ data: [UInt8]) -> (physical: [Device], virtual: [Device])? {
        var rest = data[...]
        guard let preferred = readOptional(&rest), preferred == nil,
              let physical = readDevices(&rest), let virtual = readDevices(&rest), rest.isEmpty else { return nil }
        return (physical, virtual)
    }

    private static func readDevices(_ rest: inout ArraySlice<UInt8>) -> [Device]? {
        guard let count = readCount(&rest), count <= 100_000 else { return nil }
        var devices: [Device] = []
        for _ in 0 ..< count {
            guard let id = readText(&rest), let name = readText(&rest) else { return nil }
            devices.append((id, name))
        }
        return devices.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    private static func readCount(_ rest: inout ArraySlice<UInt8>) -> Int? {
        guard rest.count >= 4 else { return nil }
        defer { rest.removeFirst(4) }
        return Int(rest.littleEndian(count: 4))
    }

    private static func readText(_ rest: inout ArraySlice<UInt8>) -> String? {
        guard let count = readCount(&rest), count <= rest.count else { return nil }
        defer { rest.removeFirst(count) }
        return String(bytes: rest.prefix(count), encoding: .utf8)
    }

    private static func readOptional(_ rest: inout ArraySlice<UInt8>) -> String?? {
        switch rest.popFirst() {
        case 0: return .some(nil)
        case 1: return readText(&rest).map { .some($0) }
        default: return nil
        }
    }
}

private final class EmptyWindowsCaptureRegistry: WindowsCaptureRegistry {
    func subkeyNames(at path: String) -> [String] { [] }
    func stringValue(_ name: String, at path: String) -> String? { nil }
    func dwordValue(_ name: String, at path: String) -> UInt32? { nil }
    func binaryValue(_ name: String, at path: String) -> Data? { nil }
}

#if os(Windows)
struct WindowsRegistryReader {
    var root = HKEY_CURRENT_USER
    var access = REGSAM(KEY_QUERY_VALUE)

    func openKey(_ path: String) -> HKEY? {
        var key: HKEY?
        guard RegOpenKeyExW(root, Array(path.utf16) + [0], 0, access, &key) == ERROR_SUCCESS else { return nil }
        return key
    }

    func value(_ name: String, at path: String) -> (DWORD, ArraySlice<UInt8>)? {
        guard let key = openKey(path) else { return nil }
        defer { RegCloseKey(key) }
        let wideName = Array(name.utf16) + [0]
        var size: DWORD = 0
        guard RegQueryValueExW(key, wideName, nil, nil, nil, &size) == ERROR_SUCCESS,
              size > 0, size <= 65_536 else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(size))
        var type: DWORD = 0
        guard RegQueryValueExW(key, wideName, nil, &type, &bytes, &size) == ERROR_SUCCESS else { return nil }
        return (type, bytes.prefix(Int(size)))
    }

    func string(_ name: String, at path: String) -> String? {
        guard let (type, bytes) = value(name, at: path),
              type == DWORD(REG_SZ) || type == DWORD(REG_EXPAND_SZ),
              bytes.count >= 2 else { return nil }
        let units = stride(from: 0, to: bytes.count - 1, by: 2).map { UInt16(bytes.littleEndian(at: $0, count: 2)) }
        return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
    }

    func number(_ name: String, at path: String) -> UInt32? {
        guard let (type, bytes) = value(name, at: path),
              type == DWORD(REG_DWORD), bytes.count >= 4 else { return nil }
        return UInt32(bytes.littleEndian(count: 4))
    }
}

private final class SystemWindowsCaptureRegistry: WindowsCaptureRegistry {
    private let registry = WindowsRegistryReader(root: HKEY_LOCAL_MACHINE, access: REGSAM(KEY_QUERY_VALUE | KEY_ENUMERATE_SUB_KEYS | KEY_WOW64_64KEY))

    func defaultCommunicationsID(capture: Bool) -> String? {
        var units = [UInt16](repeating: 0, count: 512)
        let capacity = Int32(units.count)
        let count = platform_windows_call_device_id(capture ? 1 : 0, &units, capacity)
        guard count >= 0 else { return nil }
        return String(decoding: units.prefix(Int(count)), as: UTF16.self)
    }

    func subkeyNames(at path: String) -> [String] {
        guard let key = registry.openKey(path) else { return [] }
        defer { RegCloseKey(key) }
        var names: [String] = []
        var index: DWORD = 0
        var buffer = [WCHAR](repeating: 0, count: 512)
        while true {
            var length = DWORD(buffer.count)
            let status = RegEnumKeyExW(key, index, &buffer, &length, nil, nil, nil, nil)
            if status == ERROR_NO_MORE_ITEMS { break }
            index += 1
            if status == ERROR_SUCCESS, length > 0 {
                names.append(String(decoding: buffer.prefix(Int(length)), as: UTF16.self))
            } else if status != ERROR_MORE_DATA {
                break
            }
        }
        return names
    }

    func stringValue(_ name: String, at path: String) -> String? { registry.string(name, at: path) }
    func dwordValue(_ name: String, at path: String) -> UInt32? { registry.number(name, at: path) }

    func binaryValue(_ name: String, at path: String) -> Data? {
        guard let (type, bytes) = registry.value(name, at: path),
              type == DWORD(REG_BINARY) else { return nil }
        return Data(bytes)
    }

    func defaultWaveName(capture: Bool) -> String? {
        if capture {
            var caps = WAVEINCAPSW()
            guard waveInGetDevCapsW(0, &caps, UINT(MemoryLayout<WAVEINCAPSW>.size)) == MMSYSERR_NOERROR else { return nil }
            return Self.decodeFixedWideString(caps.szPname)
        }
        var caps = WAVEOUTCAPSW()
        guard waveOutGetDevCapsW(0, &caps, UINT(MemoryLayout<WAVEOUTCAPSW>.size)) == MMSYSERR_NOERROR else { return nil }
        return Self.decodeFixedWideString(caps.szPname)
    }

    private static func decodeFixedWideString(_ tuple: Any) -> String? {
        let units = Mirror(reflecting: tuple).children.compactMap { $0.value as? UInt16 }.prefix { $0 != 0 }
        return units.isEmpty ? nil : String(decoding: units, as: UTF16.self)
    }
}
#endif

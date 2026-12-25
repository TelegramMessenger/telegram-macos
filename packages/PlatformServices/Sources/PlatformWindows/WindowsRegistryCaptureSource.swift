import Dispatch
import Foundation
import PlatformServices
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

private struct WindowsRoleRank: Equatable, Comparable {
    let role0: UInt64
    let role1: UInt64
    let role2: UInt64
    let level0: UInt32
    let level1: UInt32
    let level2: UInt32

    var hasRoleOrLevel: Bool {
        role0 != 0 || role1 != 0 || role2 != 0 || level0 != 0 || level1 != 0 || level2 != 0
    }

    static func < (lhs: WindowsRoleRank, rhs: WindowsRoleRank) -> Bool {
        if lhs.role0 != rhs.role0 { return lhs.role0 < rhs.role0 }
        if lhs.role1 != rhs.role1 { return lhs.role1 < rhs.role1 }
        if lhs.role2 != rhs.role2 { return lhs.role2 < rhs.role2 }
        if lhs.level0 != rhs.level0 { return lhs.level0 < rhs.level0 }
        if lhs.level1 != rhs.level1 { return lhs.level1 < rhs.level1 }
        return lhs.level2 < rhs.level2
    }
}

private struct RankedAudioEndpoint {
    let endpoint: WindowsAudioEndpoint
    let roleRank: WindowsRoleRank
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
    private static let capturePrefix = "{0.0.1.00000000}."
    private static let waveNameLimit = 31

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
        rankedEndpoints(flow).map(\.endpoint)
    }

    public func communicationsEndpoint(_ flow: WindowsAudioFlow) -> String? {
        endpointsForCalls(flow).preferredID
    }

    public func endpointsForCalls(_ flow: WindowsAudioFlow) -> (endpoints: [WindowsAudioEndpoint], preferredID: String?) {
        let endpoints = rankedEndpoints(flow)
        return (endpoints.map(\.endpoint), preferredID(flow, in: endpoints))
    }

    private func preferredID(_ flow: WindowsAudioFlow, in endpoints: [RankedAudioEndpoint]) -> String? {
        guard !endpoints.isEmpty else { return nil }
        let capture = flow == .capture
        if let id = registry.defaultCommunicationsID(capture: capture) {
            let key = id.utf8.allSatisfy { $0 < 128 } ? id.lowercased() : ""
            return endpoints.first { $0.endpoint.id == key }?.endpoint.id ?? endpoints.first?.endpoint.id
        }
        if let waveName = Self.cleanText(registry.defaultWaveName(capture: capture)) {
            let exact = endpoints.filter { $0.endpoint.name == waveName }
            if let best = Self.highestRanked(in: exact) { return best.endpoint.id }
            if waveName.utf16.count >= Self.waveNameLimit {
                let prefixed = endpoints.filter { Self.utf16Prefix($0.endpoint.name, limit: Self.waveNameLimit) == waveName }
                if let best = Self.highestRanked(in: prefixed) { return best.endpoint.id }
            }
        }
        let ranked = endpoints.filter(\.roleRank.hasRoleOrLevel)
        if let best = Self.highestRanked(in: ranked) { return best.endpoint.id }
        return nil
    }

    public func cameras() -> [WindowsCamera] {
        var seenCanonical: Set<String> = []
        var physical: [WindowsCamera] = []
        for classPath in [Self.videoCameraClass, Self.videoClass] {
            for deviceKey in registry.subkeyNames(at: classPath).sorted() {
                let devicePath = classPath + #"\"# + deviceKey
                let refKeys = registry.subkeyNames(at: devicePath).sorted()
                let linkedRefs = refKeys.filter { ref in
                    registry.dwordValue("Linked", at: devicePath + #"\"# + ref + #"\Control"#) == 1
                }
                guard !linkedRefs.isEmpty else { continue }
                let instance = Self.cleanText(registry.stringValue("DeviceInstance", at: devicePath))
                let canonical = Self.canonicalCameraKey(instance ?? deviceKey)
                guard !canonical.isEmpty, seenCanonical.insert(canonical).inserted else { continue }
                let link = Self.symbolicLink(from: deviceKey) ?? instance ?? deviceKey
                let name = cameraName(devicePath: devicePath, refKey: linkedRefs[0], deviceInstance: instance, fallback: deviceKey)
                physical.append(WindowsCamera(link: link, name: name))
            }
        }

        var virtual: [WindowsCamera] = []
        var seenVirtual: Set<String> = []
        for instanceKey in registry.subkeyNames(at: Self.directShowCameras).sorted() {
            guard !instanceKey.isEmpty, !instanceKey.contains("\0"), !instanceKey.contains(#"\"#) else { continue }
            let path = Self.directShowCameras + #"\"# + instanceKey
            guard let name = Self.cleanText(registry.stringValue("FriendlyName", at: path)) else { continue }
            if let devicePath = Self.cleanText(registry.stringValue("DevicePath", at: path)) {
                let canonical = Self.canonicalCameraKey(devicePath)
                if canonical.isEmpty || seenCanonical.contains(canonical) { continue }
                if Self.looksLikeKernelSymbolicLink(devicePath) { continue }
                guard seenVirtual.insert(canonical).inserted else { continue }
                virtual.append(WindowsCamera(link: devicePath, name: name))
            } else {
                let id = instanceKey.lowercased()
                guard seenVirtual.insert(id).inserted else { continue }
                virtual.append(WindowsCamera(link: id, name: name))
            }
        }

        let sort: (WindowsCamera, WindowsCamera) -> Bool = { lhs, rhs in
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            return order == .orderedSame ? lhs.link < rhs.link : order == .orderedAscending
        }
        return physical.sorted(by: sort) + virtual.sorted(by: sort)
    }

    public func sampleRate(of outputID: String) -> UInt32? {
        let lower = outputID.lowercased()
        guard lower.hasPrefix(Self.renderPrefix) else { return nil }
        let guid = String(lower.dropFirst(Self.renderPrefix.count))
        guard let normalized = Self.normalizedGUID(guid) else { return nil }
        let propsPath = Self.renderRoot + #"\"# + normalized + #"\Properties"#
        guard let blob = registry.binaryValue(Self.deviceFormatProperty, at: propsPath) else { return nil }
        return Self.parseDeviceFormatSampleRate(blob)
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

    private func rankedEndpoints(_ flow: WindowsAudioFlow) -> [RankedAudioEndpoint] {
        let capture = flow == .capture
        let root = capture ? Self.captureRoot : Self.renderRoot
        let prefix = capture ? Self.capturePrefix : Self.renderPrefix
        var seen: Set<String> = []
        var endpoints: [RankedAudioEndpoint] = []
        for subkey in registry.subkeyNames(at: root).sorted() {
            guard let normalizedGUID = Self.normalizedGUID(subkey) else { continue }
            let path = root + #"\"# + subkey
            guard registry.dwordValue("DeviceState", at: path) == WindowsAudioEndpoint.active else { continue }
            let id = prefix + normalizedGUID
            guard seen.insert(id).inserted else { continue }
            let props = path + #"\Properties"#
            let name = Self.audioFriendlyName(
                explicit: registry.stringValue(Self.friendlyNameProperty, at: props),
                description: registry.stringValue(Self.deviceDescProperty, at: props),
                adapter: registry.stringValue(Self.adapterNameProperty, at: props),
                fallback: normalizedGUID
            )
            let rank = WindowsRoleRank(
                role0: Self.roleTimestamp(registry.binaryValue("Role:0", at: path)),
                role1: Self.roleTimestamp(registry.binaryValue("Role:1", at: path)),
                role2: Self.roleTimestamp(registry.binaryValue("Role:2", at: path)),
                level0: registry.dwordValue("Level:0", at: path) ?? 0,
                level1: registry.dwordValue("Level:1", at: path) ?? 0,
                level2: registry.dwordValue("Level:2", at: path) ?? 0
            )
            endpoints.append(RankedAudioEndpoint(
                endpoint: WindowsAudioEndpoint(id: id, name: name, state: WindowsAudioEndpoint.active),
                roleRank: rank
            ))
        }
        return endpoints.sorted { lhs, rhs in
            let order = lhs.endpoint.name.localizedCaseInsensitiveCompare(rhs.endpoint.name)
            return order == .orderedSame ? lhs.endpoint.id < rhs.endpoint.id : order == .orderedAscending
        }
    }

    private static func highestRanked(in endpoints: [RankedAudioEndpoint]) -> RankedAudioEndpoint? {
        endpoints.max { lhs, rhs in
            if lhs.roleRank != rhs.roleRank { return lhs.roleRank < rhs.roleRank }
            return lhs.endpoint.id > rhs.endpoint.id
        }
    }

    private func cameraName(devicePath: String, refKey: String, deviceInstance: String?, fallback: String) -> String {
        let refPath = devicePath + #"\"# + refKey
        let candidates: [String?] = [
            registry.stringValue("FriendlyName", at: refPath),
            registry.stringValue("FriendlyName", at: refPath + #"\Device Parameters"#),
            registry.stringValue("FriendlyName", at: devicePath),
            deviceInstance.flatMap { registry.stringValue("FriendlyName", at: Self.enumRoot + #"\"# + $0) },
            deviceInstance.flatMap { registry.stringValue("DeviceDesc", at: Self.enumRoot + #"\"# + $0) }
        ]
        for candidate in candidates {
            if let cleaned = Self.cleanDeviceDescription(candidate) { return cleaned }
        }
        return Self.cleanText(deviceInstance) ?? fallback
    }

    static func audioFriendlyName(explicit: String?, description: String?, adapter: String?, fallback: String) -> String {
        if let explicit = cleanText(explicit) { return explicit }
        let cleanDesc = cleanDeviceDescription(description)
        let cleanAdapter = cleanText(adapter)
        switch (cleanDesc, cleanAdapter) {
        case let (desc?, adapter?):
            if desc.range(of: adapter, options: .caseInsensitive) != nil { return desc }
            return "\(desc) (\(adapter))"
        case let (desc?, nil):
            return desc
        case let (nil, adapter?):
            return adapter
        case (nil, nil):
            return fallback
        }
    }

    static func cleanDeviceDescription(_ raw: String?) -> String? {
        guard let text = cleanText(raw) else { return nil }
        if text.hasPrefix("@"), let separator = text.lastIndex(of: ";") {
            let suffix = String(text[text.index(after: separator)...])
            return cleanText(suffix) ?? text
        }
        return text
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

    static func roleTimestamp(_ data: Data?) -> UInt64 {
        guard let data else { return 0 }
        let start = data.startIndex
        if data.count == 16 {
            func u16(_ offset: Int) -> UInt64 {
                UInt64(data[start + offset]) | (UInt64(data[start + offset + 1]) << 8)
            }
            let year = u16(0)
            let month = u16(2)
            let day = u16(6)
            let hour = u16(8)
            let minute = u16(10)
            let second = u16(12)
            let millisecond = u16(14)
            guard (1601...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
                  hour < 24, minute < 60, second < 60, millisecond < 1000 else { return 0 }
            let dayCode = ((year * 13 + month) * 32 + day)
            let timeCode = (((hour * 60 + minute) * 60 + second) * 1000 + millisecond)
            return dayCode * 100_000_000 + timeCode
        }
        if data.count == 8 {
            var value: UInt64 = 0
            for index in 0..<8 {
                value |= UInt64(data[start + index]) << (UInt64(index) * 8)
            }
            return value
        }
        return 0
    }

    static func parseDeviceFormatSampleRate(_ data: Data) -> UInt32? {
        guard data.count >= 16 else { return nil }
        let start = data.startIndex
        func u32(_ offset: Int) -> UInt32 {
            UInt32(data[start + offset])
                | (UInt32(data[start + offset + 1]) << 8)
                | (UInt32(data[start + offset + 2]) << 16)
                | (UInt32(data[start + offset + 3]) << 24)
        }
        guard u32(0) == 0x0000_0041 else { return nil }
        let rate = u32(12)
        return (8_000...768_000).contains(rate) ? rate : nil
    }

    static func utf16Prefix(_ text: String, limit: Int) -> String {
        let units = Array(text.utf16.prefix(limit))
        return String(decoding: units, as: UTF16.self)
    }

    static func symbolicLink(from deviceClassKey: String) -> String? {
        guard deviceClassKey.hasPrefix("##?#") else { return nil }
        return #"\\?\"# + deviceClassKey.dropFirst(4)
    }

    static func looksLikeKernelSymbolicLink(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.hasPrefix(#"\\?\"#) || lower.hasPrefix("##?#")
    }

    static func canonicalCameraKey(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix(#"\\?\"#) || text.hasPrefix("##?#") {
            text = String(text.dropFirst(4))
        }
        if let brace = text.range(of: "#{") {
            text = String(text[..<brace.lowerBound])
        }
        return text.replacingOccurrences(of: "#", with: #"\"#)
    }
}

private final class EmptyWindowsCaptureRegistry: WindowsCaptureRegistry {
    func subkeyNames(at path: String) -> [String] { [] }
    func stringValue(_ name: String, at path: String) -> String? { nil }
    func dwordValue(_ name: String, at path: String) -> UInt32? { nil }
    func binaryValue(_ name: String, at path: String) -> Data? { nil }
}

#if os(Windows)
private final class SystemWindowsCaptureRegistry: WindowsCaptureRegistry {
    func defaultCommunicationsID(capture: Bool) -> String? {
        var units = [UInt16](repeating: 0, count: 512)
        let capacity = Int32(units.count)
        let count = platform_windows_call_device_id(capture ? 1 : 0, &units, capacity)
        guard count >= 0 else { return nil }
        return String(decoding: units.prefix(Int(count)), as: UTF16.self)
    }

    private static let maximumValueBytes = 65_536
    private static let access: REGSAM = REGSAM(KEY_QUERY_VALUE | KEY_ENUMERATE_SUB_KEYS | KEY_WOW64_64KEY)

    private func openKey(_ path: String) -> HKEY? {
        var key: HKEY?
        let wide = Array(path.utf16) + [0]
        guard RegOpenKeyExW(HKEY_LOCAL_MACHINE, wide, 0, Self.access, &key) == ERROR_SUCCESS else { return nil }
        return key
    }

    func subkeyNames(at path: String) -> [String] {
        guard let key = openKey(path) else { return [] }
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

    func stringValue(_ name: String, at path: String) -> String? {
        guard let (type, bytes) = rawValue(name, at: path),
              type == DWORD(REG_SZ) || type == DWORD(REG_EXPAND_SZ),
              bytes.count >= 2 else { return nil }
        let unitCount = bytes.count / 2
        var units: [UInt16] = []
        units.reserveCapacity(unitCount)
        for index in 0..<unitCount {
            let unit = UInt16(bytes[index * 2]) | (UInt16(bytes[index * 2 + 1]) << 8)
            if unit == 0 { break }
            units.append(unit)
        }
        return String(decoding: units, as: UTF16.self)
    }

    func dwordValue(_ name: String, at path: String) -> UInt32? {
        guard let (type, bytes) = rawValue(name, at: path),
              type == DWORD(REG_DWORD), bytes.count >= 4 else { return nil }
        return UInt32(bytes[0])
            | (UInt32(bytes[1]) << 8)
            | (UInt32(bytes[2]) << 16)
            | (UInt32(bytes[3]) << 24)
    }

    func binaryValue(_ name: String, at path: String) -> Data? {
        guard let (type, bytes) = rawValue(name, at: path),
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

    private func rawValue(_ name: String, at path: String) -> (DWORD, [UInt8])? {
        guard let key = openKey(path) else { return nil }
        defer { RegCloseKey(key) }
        let wideName = Array(name.utf16) + [0]
        var type: DWORD = 0
        var size: DWORD = 0
        guard RegQueryValueExW(key, wideName, nil, &type, nil, &size) == ERROR_SUCCESS,
              size > 0, Int(size) <= Self.maximumValueBytes else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(size))
        var actual = size
        guard RegQueryValueExW(key, wideName, nil, &type, &bytes, &actual) == ERROR_SUCCESS else { return nil }
        return (type, Array(bytes.prefix(Int(actual))))
    }

    private static func decodeFixedWideString(_ tuple: Any) -> String? {
        var units: [UInt16] = []
        for child in Mirror(reflecting: tuple).children {
            guard let unit = child.value as? UInt16 else { break }
            if unit == 0 { break }
            units.append(unit)
        }
        return units.isEmpty ? nil : String(decoding: units, as: UTF16.self)
    }
}
#endif

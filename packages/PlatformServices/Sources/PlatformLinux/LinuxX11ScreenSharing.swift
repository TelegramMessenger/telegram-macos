import Foundation
import PlatformServices

public struct LinuxX11ShareMonitor: Equatable {
    public var number: Int
    public var monitor: LinuxMonitor

    public init(number: Int, monitor: LinuxMonitor) {
        (self.number, self.monitor) = (number, monitor)
    }
}

public struct LinuxX11ShareWindow: Equatable {
    public var number: UInt32
    public var processIdentifier: Int32?
    public var isShown: Bool
    public var isOfNormalType: Bool?
    public var instanceName: String
    public var skipsTaskbar: Bool
    public var name: String
    public var fullName: String
    public var width: Int
    public var height: Int

    public init(number: UInt32, processIdentifier: Int32? = nil, isShown: Bool = true, isOfNormalType: Bool? = nil, instanceName: String = "",
                skipsTaskbar: Bool = false, name: String, fullName: String = "", width: Int, height: Int) {
        (self.number, self.processIdentifier, self.isShown) = (number, processIdentifier, isShown)
        (self.isOfNormalType, self.instanceName, self.skipsTaskbar) = (isOfNormalType, instanceName, skipsTaskbar)
        (self.name, self.fullName, self.width, self.height) = (name, fullName, width, height)
    }

    func source(ownProcess: Int32) -> PlatformShareSource? {
        guard number != 0, isShown, isOfNormalType ?? !["gnome-panel", "desktop_window"].contains(instanceName), !skipsTaskbar,
              processIdentifier != ownProcess, !name.isEmpty, width > 0, height > 0 else { return nil }
        return .window(Int(number), title: fullName.isEmpty ? name : fullName, width: width, height: height)
    }
}

public protocol LinuxX11ShareSystem: AnyObject {
    func read() -> (monitors: [LinuxX11ShareMonitor], windowsFromFrontToBack: [LinuxX11ShareWindow])
}

public final class LinuxX11ScreenSharing: PlatformListedScreenSharing {
    private let system: LinuxX11ShareSystem
    private let ownProcess: Int32
    private let schedule: (@escaping () -> Void) -> PlatformObservation

    public init(system: LinuxX11ShareSystem, ownProcess: Int32 = ProcessInfo.processInfo.processIdentifier,
                schedule: @escaping (@escaping () -> Void) -> PlatformObservation = { PlatformBlockObservation.repeating(every: 2, $0) }) {
        (self.system, self.ownProcess, self.schedule) = (system, ownProcess, schedule)
    }

    public func currentSources() -> (screens: [PlatformShareSource], windows: [PlatformShareSource]) {
        let read = system.read()
        let monitors = LinuxDisplayLayout.ordered(read.monitors.filter { !$0.monitor.geometry.isEmpty }, by: \.monitor)
        return (PlatformShareSource.screens(monitors.map { (number: $0.number, width: Int($0.monitor.geometry.width), height: Int($0.monitor.geometry.height)) }),
                read.windowsFromFrontToBack.compactMap { $0.source(ownProcess: ownProcess) })
    }

    public func repeatReading(_ read: @escaping () -> Void) -> PlatformObservation { schedule(read) }

    public func preview(of id: String, _ settings: PlatformSharePreviewSettings) -> PlatformSharePreview? { nil }
}

struct LinuxX11Display: Equatable {
    let number: Int
    let screen: Int

    var socketPath: String { "/tmp/.X11-unix/X\(number)" }

    static func text(_ value: ArraySlice<UInt8>, isLatin1: Bool = false) -> String {
        let bytes = value.prefix { $0 != 0 }
        return isLatin1 ? String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) })) : String(decoding: bytes, as: UTF8.self)
    }

    static func className(_ value: ArraySlice<UInt8>) -> String? {
        let parts = value.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        if parts.count >= 2 && !parts[1].isEmpty { return parts[1] }
        return parts.first.flatMap { $0.isEmpty ? nil : $0 }
    }

    static func scale(fromResources text: String?) -> Double {
        guard let text else { return 1 }
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            guard trimmed.hasPrefix("Xft.dpi:") else { continue }
            guard let dpi = Double(trimmed.dropFirst(8).trimmingCharacters(in: .whitespaces)), dpi.isFinite, dpi > 0 else { continue }
            let scale = dpi / 96.0
            if scale >= 0.5 && scale <= 4.0 { return scale }
        }
        return 1
    }

    init?(environment: [String: String]) {
        if environment["XDG_SESSION_TYPE"]?.hasPrefix("wayland") == true, environment["WAYLAND_DISPLAY"] != nil { return nil }
        guard let name = environment["DISPLAY"], let colon = name.lastIndex(of: ":"), ["", "unix"].contains(name[..<colon]) else { return nil }
        let parts = name[name.index(after: colon)...].split(separator: ".", omittingEmptySubsequences: false)
        guard let number = parts.first.flatMap({ Int($0) }), number >= 0 else { return nil }
        self.number = number
        screen = parts.count > 1 ? max(0, Int(parts[1]) ?? 0) : 0
    }

    func cookie(in authority: [UInt8], host: [UInt8]) -> (name: [UInt8], data: [UInt8]) {
        let wanted = [UInt8]("MIT-MAGIC-COOKIE-1".utf8)
        var offset = 0
        func count() -> Int? {
            guard offset + 2 <= authority.count else { return nil }
            defer { offset += 2 }
            return Int(authority[offset]) << 8 | Int(authority[offset + 1])
        }
        func field() -> [UInt8]? {
            guard let length = count(), offset + length <= authority.count else { return nil }
            defer { offset += length }
            return Array(authority[offset ..< offset + length])
        }
        while let family = count(), let address = field(), let display = field(), let name = field(), let data = field() {
            if name == wanted, display.isEmpty || display == [UInt8](String(number).utf8), family == 0xffff || family == 0x100 && address == host {
                return (name, data)
            }
        }
        return ([], [])
    }
}

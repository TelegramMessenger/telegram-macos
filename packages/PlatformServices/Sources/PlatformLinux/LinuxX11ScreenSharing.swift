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

public struct LinuxX11SharePicture: Equatable {
    static let largestAnswer = 1 << 22

    public var width: Int
    public var height: Int
    public var bgrx: [UInt8]

    public init(width: Int, height: Int, bgrx: [UInt8]) {
        (self.width, self.height, self.bgrx) = (width, height, bgrx)
    }

    init?(width: Int, height: Int, _ settings: PlatformSharePreviewSettings, largestAnswer: Int = largestAnswer, rows: (_ top: Int, _ count: Int) -> [UInt8]?) {
        guard min(width, height, settings.maximumWidth, settings.maximumHeight) > 0 else { return nil }
        guard width <= largestAnswer / 4 else { return nil }
        let size = settings.size(fitting: width, height), most = largestAnswer / (width * 4)
        var bgrx: [UInt8] = [], line = 0
        while line < size.height {
            let top = line * height / size.height
            let next = min(size.height, max(line + 1, (top + most) * size.height / height))
            let count = min(most, next * height / size.height - top)
            guard let strip = rows(top, count), strip.count == width * count * 4 else { return nil }
            bgrx += PlatformPixels.averaged(strip, from: (width, count), to: (size.width, next - line), rounded: true)
            line = next
        }
        self.init(width: size.width, height: size.height, bgrx: bgrx)
    }

    var frame: PlatformVideoFrame? {
        var rgba = bgrx
        for index in stride(from: 0, to: rgba.count - 3, by: 4) { rgba.swapAt(index, index + 2) }
        return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(rgba))).flatMap { PlatformVideoFrame($0) }
    }
}

struct LinuxX11SharePointer {
    let left: Int
    let top: Int
    let width: Int
    let height: Int
    let bgra: ArraySlice<UInt8>

    func draw(on rows: inout [UInt8], from first: Int, width length: Int) {
        guard bgra.count >= width * height * 4 else { return }
        let lines = 0 ..< rows.count / (length * 4)
        for y in 0 ..< height where lines.contains(top + y - first) {
            for x in 0 ..< width where (0 ..< length).contains(left + x) {
                let source = bgra.startIndex + (y * width + x) * 4, place = ((top + y - first) * length + left + x) * 4
                let rest = 255 - Int(bgra[source + 3])
                for color in 0 ..< 3 { rows[place + color] = UInt8(clamping: Int(bgra[source + color]) + (Int(rows[place + color]) * rest + 127) / 255) }
            }
        }
    }
}

public protocol LinuxX11ShareSystem: AnyObject {
    func read() -> (monitors: [LinuxX11ShareMonitor], windowsFromFrontToBack: [LinuxX11ShareWindow])
    func pictures(of source: (kind: PlatformShareSource.Kind, number: UInt32), _ settings: PlatformSharePreviewSettings, active: @escaping () -> Bool) -> () -> LinuxX11SharePicture?
}

public final class LinuxX11ScreenSharing: PlatformListedScreenSharing {
    private static let tiles = DispatchQueue(label: "X11 share tiles", qos: .utility)
    private static let selection = DispatchQueue(label: "X11 share selection", qos: .userInitiated)

    private let system: LinuxX11ShareSystem
    private let ownProcess: Int32
    private let makeSurface: () -> PlatformShareSurface?
    private let schedule: (@escaping () -> Void) -> PlatformObservation
    private let takePictures: (TimeInterval, @escaping () -> Void) -> PlatformObservation

    public init(system: LinuxX11ShareSystem, ownProcess: Int32 = ProcessInfo.processInfo.processIdentifier,
                makeSurface: @escaping () -> PlatformShareSurface? = { nil },
                schedule: @escaping (@escaping () -> Void) -> PlatformObservation = LinuxX11ScreenSharing.scheduleSourceUpdates,
                takePictures: ((TimeInterval, @escaping () -> Void) -> PlatformObservation)? = nil) {
        (self.system, self.ownProcess, self.makeSurface, self.schedule) = (system, ownProcess, makeSurface, schedule)
        self.takePictures = takePictures ?? { interval, read in
            PlatformBlockObservation.repeating(every: interval, on: interval >= 1 ? LinuxX11ScreenSharing.tiles : LinuxX11ScreenSharing.selection, read)
        }
    }

    public func currentSources() -> (screens: [PlatformShareSource], windows: [PlatformShareSource]) {
        let read = system.read()
        let monitors = LinuxMonitor.ordered(read.monitors, by: \.monitor)
        return (PlatformShareSource.screens(monitors.map { (number: $0.number, width: Int($0.monitor.geometry.width), height: Int($0.monitor.geometry.height)) }),
                read.windowsFromFrontToBack.compactMap { $0.source(ownProcess: ownProcess) })
    }

    public func repeatReading(_ read: @escaping () -> Void) -> PlatformObservation { schedule(read) }

    public func preview(of id: String, _ settings: PlatformSharePreviewSettings) -> PlatformSharePreview? {
        guard let target = PlatformShareSource.target(of: id), let number = UInt32(exactly: target.number),
              settings.framesPerSecond.isFinite, settings.framesPerSecond > 0, 1 / settings.framesPerSecond < 1e9, let surface = makeSurface() else { return nil }
        return PlatformCapturedSharePreview(surface) { [system, takePictures] receive in
            let lifetime = PlatformBlockObservation {}
            let next = system.pictures(of: (target.kind, number), settings) { [weak lifetime] in lifetime != nil }
            var shown: LinuxX11SharePicture?
            let timer = takePictures(1 / settings.framesPerSecond) {
                guard let picture = next(), picture != shown, let frame = picture.frame else { return }
                shown = picture
                receive(.frame(frame, timestampNanoseconds: Int64(clamping: DispatchTime.now().uptimeNanoseconds)))
            }
            return PlatformBlockObservation { withExtendedLifetime(lifetime) { timer.cancel() } }
        }
    }
}

struct LinuxX11Display: Equatable {
    let number: Int
    let screen: Int

    var socketPath: String { "/tmp/.X11-unix/X\(number)" }

    static func text(_ value: ArraySlice<UInt8>, isLatin1: Bool = false) -> String {
        let bytes = value.prefix { $0 != 0 }
        return isLatin1 ? String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) })) : String(decoding: bytes, as: UTF8.self)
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

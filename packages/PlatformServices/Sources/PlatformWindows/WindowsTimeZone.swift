import Dispatch
import Foundation
import PlatformServices
#if os(Windows)
import _FoundationICU
import CRT
import WinSDK
#endif

public protocol WindowsTimeZoneSource: AnyObject {
    var identifier: String? { get }
    var secondsFromGMT: Int? { get }
    var ignoresDaylightTime: Bool { get }
    func waitForChange() -> Bool
}

public final class WindowsTimeZone {
    private let source: WindowsTimeZoneSource
    private let current: () -> TimeZone
    private let apply: (TimeZone) -> Void
    private let changed: () -> Void

    public init(source: WindowsTimeZoneSource, current: @escaping () -> TimeZone, apply: @escaping (TimeZone) -> Void, changed: @escaping () -> Void) {
        self.source = source
        self.current = current
        self.apply = apply
        self.changed = changed
    }

    public static func zone(identifier: String?, secondsFromGMT: Int?, ignoresDaylightTime: Bool, at date: Date = Date()) -> TimeZone? {
        let named = identifier.flatMap { TimeZone(identifier: FoundationTimeZone.usableIdentifier($0)) }
        if let named, !ignoresDaylightTime, secondsFromGMT == nil || named.secondsFromGMT(for: date) == secondsFromGMT { return named }
        return secondsFromGMT.flatMap { TimeZone(secondsFromGMT: $0) } ?? named
    }

    @discardableResult public func refresh() -> Bool {
        guard let zone = Self.zone(identifier: source.identifier, secondsFromGMT: source.secondsFromGMT, ignoresDaylightTime: source.ignoresDaylightTime),
              zone.identifier != current().identifier else { return false }
        apply(zone)
        return true
    }

    public func follow() {
        while source.waitForChange() {
            if refresh() { changed() }
        }
    }
}

#if os(Windows)
public extension WindowsTimeZone {
    private static let system: WindowsTimeZone? = {
        guard ProcessInfo.processInfo.environment["TZ"] == nil else { return nil }
        let zone = WindowsTimeZone(source: SystemWindowsTimeZoneSource(), current: { TimeZone.current }, apply: SystemWindowsTimeZoneSource.apply) {
            DispatchQueue.main.async { NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil) }
        }
        zone.refresh()
        let thread = Thread { zone.follow() }
        thread.name = "WindowsTimeZone"
        thread.start()
        return zone
    }()

    static func start() { _ = system }

    static func identifier(of name: [UInt16]) -> String? {
        #if compiler(>=6.3)
        let ucal_getTimeZoneIDForWindowsID = swift_ucal_getTimeZoneIDForWindowsID
        #endif
        var units = [UInt16](repeating: 0, count: 128), status = U_ZERO_ERROR
        let count = ucal_getTimeZoneIDForWindowsID(name, -1, nil, &units, Int32(units.count), &status)
        return status == U_ZERO_ERROR && count > 0 ? String(decoding: units.prefix(Int(count)), as: UTF16.self) : nil
    }

    @discardableResult static func repairCurrent() -> Bool {
        let current = TimeZone.current, usable = FoundationTimeZone.usable(current)
        SystemWindowsTimeZoneSource.apply(current.identifier == "GMT" ? NSTimeZone.default : usable)
        return usable.identifier != current.identifier
    }
}

private final class SystemWindowsTimeZoneSource: WindowsTimeZoneSource {
    private static let path = #"SYSTEM\CurrentControlSet\Control\TimeZoneInformation"#
    private static let variable = Array("TZ".utf16) + [0]
    private let registry = WindowsRegistryReader(root: HKEY_LOCAL_MACHINE, access: REGSAM(KEY_QUERY_VALUE | KEY_NOTIFY))
    private let key: HKEY?

    init() { key = registry.openKey(Self.path) }

    deinit {
        if let key { RegCloseKey(key) }
    }

    static func apply(_ zone: TimeZone) {
        let isGiven = GetEnvironmentVariableW(variable, nil, 0) > 0
        _tzset()
        SetEnvironmentVariableW(variable, Array(zone.identifier.utf16) + [0])
        NSTimeZone.resetSystemTimeZone()
        NSTimeZone.default = .current
        _ = TimeZone.current
        if !isGiven { SetEnvironmentVariableW(variable, nil) }
    }

    var identifier: String? { registry.string("TimeZoneKeyName", at: Self.path).flatMap { WindowsTimeZone.identifier(of: Array($0.utf16) + [0]) } }
    var ignoresDaylightTime: Bool { (registry.number("DynamicDaylightTimeDisabled", at: Self.path) ?? 0) != 0 }

    var secondsFromGMT: Int? {
        var information = TIME_ZONE_INFORMATION()
        let state = GetTimeZoneInformation(&information)
        guard state != TIME_ZONE_ID_INVALID else { return nil }
        let season = state == DWORD(TIME_ZONE_ID_DAYLIGHT) ? information.DaylightBias : state == DWORD(TIME_ZONE_ID_STANDARD) ? information.StandardBias : 0
        return -60 * Int(information.Bias + season)
    }

    func waitForChange() -> Bool {
        guard let key else { return false }
        return RegNotifyChangeKeyValue(key, false, DWORD(REG_NOTIFY_CHANGE_LAST_SET), nil, false) == ERROR_SUCCESS
    }
}
#endif

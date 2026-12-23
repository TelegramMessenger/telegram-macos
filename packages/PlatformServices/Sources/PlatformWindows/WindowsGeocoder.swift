import Dispatch
import Foundation
import PlatformServices

public enum WindowsMapLocationStatus: Int32, Sendable {
    case success = 0
    case unknownError = 1
    case invalidCredentials = 2
    case badLocation = 3
    case indexFailure = 4
    case networkFailure = 5
    case notSupported = 6
}

public struct WindowsMapAddress: Equatable, Sendable {
    public let street: String
    public let streetNumber: String
    public let town: String
    public let district: String
    public let region: String
    public let country: String
    public let countryCode: String

    public init(
        street: String = "",
        streetNumber: String = "",
        town: String = "",
        district: String = "",
        region: String = "",
        country: String = "",
        countryCode: String = ""
    ) {
        self.street = street
        self.streetNumber = streetNumber
        self.town = town
        self.district = district
        self.region = region
        self.country = country
        self.countryCode = countryCode
    }

    var place: PlatformPlace? {
        let streetName = Self.cleanField(street)
        let number = Self.cleanField(streetNumber)
        let combinedStreet: String?
        if let streetName {
            if let number {
                let tokens = streetName.split { $0.isWhitespace || $0 == "," }
                let includesNumber = tokens.contains { $0.caseInsensitiveCompare(number) == .orderedSame }
                combinedStreet = includesNumber ? streetName : "\(streetName) \(number)"
            } else {
                combinedStreet = streetName
            }
        } else {
            combinedStreet = nil
        }
        let city = Self.cleanField(town) ?? Self.cleanField(district)
        let countryName = Self.cleanField(country)
        let isoCode = Self.normalizedCountryCode(countryCode)
        let state = Self.cleanField(region)
        guard [combinedStreet, city, countryName, isoCode, state].contains(where: { $0 != nil }) else { return nil }
        return PlatformPlace(street: combinedStreet, city: city, country: countryName, countryCode: isoCode, state: state)
    }

    static func cleanField(_ raw: String, limit: Int = 512) -> String? {
        var scalars: [Unicode.Scalar] = []
        var pendingSpace = false
        for scalar in raw.unicodeScalars {
            if scalar == "\t" || scalar == "\n" || scalar == "\r" || scalar.properties.isWhitespace {
                if !scalars.isEmpty { pendingSpace = true }
                continue
            }
            if scalar.value < 32 || scalar.value == 127 || (0x80 ... 0x9F).contains(scalar.value) {
                continue
            }
            if pendingSpace {
                scalars.append(" ")
                pendingSpace = false
            }
            scalars.append(scalar)
        }
        guard !scalars.isEmpty else { return nil }
        let cleaned = String(String.UnicodeScalarView(scalars))
        guard cleaned.utf8.count <= limit else { return nil }
        return cleaned
    }

    private static func normalizedCountryCode(_ raw: String) -> String? {
        guard let cleaned = cleanField(raw, limit: 16),
              cleaned.unicodeScalars.count == 2,
              cleaned.unicodeScalars.allSatisfy({ (65 ... 90).contains($0.value) || (97 ... 122).contains($0.value) }) else {
            return nil
        }
        return cleaned.uppercased()
    }
}

public struct WindowsMapLocation: Equatable, Sendable {
    public let latitude: Double?
    public let longitude: Double?
    public let address: WindowsMapAddress?

    public init(latitude: Double? = nil, longitude: Double? = nil, address: WindowsMapAddress? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.address = address
    }

    var coordinate: PlatformCoordinate? {
        guard let latitude, let longitude else { return nil }
        return PlatformCoordinate(latitude: latitude, longitude: longitude)
    }
}

public struct WindowsMapLocationResult: Equatable, Sendable {
    public let status: Int32
    public let locations: [WindowsMapLocation]

    public init(status: Int32, locations: [WindowsMapLocation] = []) {
        self.status = status
        self.locations = locations
    }

    public static func success(_ locations: [WindowsMapLocation]) -> WindowsMapLocationResult {
        WindowsMapLocationResult(status: WindowsMapLocationStatus.success.rawValue, locations: locations)
    }
}

public protocol WindowsGeocoderHost: AnyObject {
    func findLocations(at coordinate: PlatformCoordinate, languageTag: String?, reply: @escaping (WindowsMapLocationResult) -> Void) -> PlatformObservation
    func findLocations(for address: String, languageTag: String?, reply: @escaping (WindowsMapLocationResult) -> Void) -> PlatformObservation
}

public final class WindowsGeocoder: PlatformGeocoder {
    public typealias Schedule = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation

    public static let timeout: TimeInterval = 10
    public static let maximumAddressBytes = 1024

    public let languageTag: String?

    private let host: WindowsGeocoderHost
    private let schedule: Schedule
    private let onMain: (@escaping () -> Void) -> Void

    public init(
        host: WindowsGeocoderHost,
        preferredLanguages: [String] = Locale.preferredLanguages,
        schedule: @escaping Schedule = WindowsLocation.scheduleOnBackgroundQueue,
        onMain: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        self.host = host
        self.schedule = schedule
        self.onMain = onMain
        self.languageTag = Self.preferredLanguageTag(from: preferredLanguages)
    }

    public func place(at coordinate: PlatformCoordinate, completion: @escaping (PlatformPlace?) -> Void) -> PlatformObservation {
        run(completion: completion) { reply in
            host.findLocations(at: coordinate, languageTag: languageTag) { result in
                guard result.status == WindowsMapLocationStatus.success.rawValue else { return reply(nil) }
                reply(result.locations.lazy.compactMap { $0.address?.place }.first)
            }
        }
    }

    public func coordinate(of address: String, completion: @escaping (PlatformCoordinate?) -> Void) -> PlatformObservation {
        guard let normalized = Self.normalizedAddress(address) else {
            let pending = WindowsPendingRequest<PlatformCoordinate?>(onMain: onMain, completion: completion)
            pending.finish(nil)
            return pending
        }
        return run(completion: completion) { reply in
            host.findLocations(for: normalized, languageTag: languageTag) { result in
                guard result.status == WindowsMapLocationStatus.success.rawValue else { return reply(nil) }
                reply(result.locations.lazy.compactMap(\.coordinate).first)
            }
        }
    }

    private func run<Value>(
        completion: @escaping (Value?) -> Void,
        start: (@escaping (Value?) -> Void) -> PlatformObservation
    ) -> PlatformObservation {
        let pending = WindowsPendingRequest<Value?>(onMain: onMain, completion: completion)
        guard pending.keep(schedule(Self.timeout) { [weak pending] in pending?.finish(nil) }) else {
            return pending
        }
        pending.keep(start { [weak pending] value in pending?.finish(value) })
        return pending
    }

    static func normalizedAddress(_ raw: String) -> String? {
        guard raw.utf8.count <= maximumAddressBytes else { return nil }
        for scalar in raw.unicodeScalars {
            if scalar == "\n" || scalar == "\r" || scalar == "\t" { continue }
            if scalar.value < 32 || scalar.value == 127 || (0x80 ... 0x9F).contains(scalar.value) {
                return nil
            }
        }
        let lines = raw.components(separatedBy: .newlines).compactMap { WindowsMapAddress.cleanField($0, limit: maximumAddressBytes) }
        guard !lines.isEmpty else { return nil }
        let joined = lines.joined(separator: ", ")
        guard joined.utf8.count <= maximumAddressBytes else { return nil }
        return joined
    }

    static func preferredLanguageTag(from languages: [String]) -> String? {
        for candidate in languages {
            if let tag = normalizedLanguageTag(candidate) { return tag }
        }
        return nil
    }

    static func normalizedLanguageTag(_ raw: String) -> String? {
        guard !raw.isEmpty, raw.utf8.count <= 85 else { return nil }
        guard raw.unicodeScalars.allSatisfy({ scalar in
            let v = scalar.value
            return (65 ... 90).contains(v) || (97 ... 122).contains(v) || (48 ... 57).contains(v) || scalar == "-" || scalar == "_"
        }) else { return nil }
        let parts = raw.split(omittingEmptySubsequences: false) { $0 == "-" || $0 == "_" }.map(String.init)
        guard let first = parts.first,
              (2 ... 3).contains(first.count),
              isASCIILetters(first),
              parts.dropFirst().allSatisfy({ (1 ... 8).contains($0.count) }),
              parts.last?.count != 1 else { return nil }
        let primary = first.lowercased()
        guard !["und", "mul", "mis", "zxx"].contains(primary) else { return nil }
        var formatted = [primary]
        var hasScript = false
        var inExtension = false
        for (offset, part) in parts.dropFirst().enumerated() {
            let lower = part.lowercased()
            if part.count == 1 {
                inExtension = true
                formatted.append(lower)
            } else if !inExtension, offset == 0, part.count == 4, isASCIILetters(part) {
                hasScript = true
                formatted.append(String(lower.prefix(1)).uppercased() + lower.dropFirst())
            } else if !inExtension, (offset == 0 || (offset == 1 && hasScript)), part.count == 2, isASCIILetters(part) {
                formatted.append(lower.uppercased())
            } else {
                formatted.append(lower)
            }
        }
        return formatted.joined(separator: "-")
    }

    private static func isASCIILetters(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { (65 ... 90).contains($0.value) || (97 ... 122).contains($0.value) }
    }
}

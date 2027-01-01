import Foundation
import TelegramRust

public struct PlatformDownloadName {
    private static let lastIndex = 9999
    private let stem: String
    private let suffix: String
    private let windows: Bool

    public init?(_ raw: String, fallbackExtension: @autoclosure () -> String?) {
        #if os(Windows)
        self.init(raw, fallbackExtension: fallbackExtension(), windows: true)
        #else
        self.init(raw, fallbackExtension: fallbackExtension(), windows: false)
        #endif
    }

    init?(_ raw: String, fallbackExtension: @autoclosure () -> String?, windows: Bool) {
        self.windows = windows
        var input: [UInt8] = [windows ? 1 : 0]
        input.append(counted: raw.utf8)
        guard let prepared = telegram_export_text_name(4, input, input.count).bytes else { return nil }
        var reader = TelegramRustReader(prepared)
        switch reader.u8() {
        case 1:
            guard let stem = reader.string(), let suffix = reader.string() else { return nil }
            self.stem = stem
            self.suffix = suffix
        case 2:
            guard let rawStem = reader.string() else { return nil }
            let ext = fallbackExtension() ?? ""
            var finishInput: [UInt8] = [windows ? 1 : 0]
            finishInput.append(counted: rawStem.utf8)
            finishInput.append(counted: ext.utf8)
            guard let finished = telegram_export_text_name(5, finishInput, finishInput.count).bytes else { return nil }
            var finishReader = TelegramRustReader(finished)
            guard let stem = finishReader.string(), let suffix = finishReader.string() else { return nil }
            self.stem = stem
            self.suffix = suffix
        default:
            return nil
        }
    }

    private init(stem: String, suffix: String, windows: Bool) { (self.stem, self.suffix, self.windows) = (stem, suffix, windows) }

    public var fileName: String { candidate(0) }

    public var neutral: PlatformDownloadName {
        let bytes = Array(suffix.utf8)
        let safe = telegram_export_text_name(7, bytes, bytes.count).bytes.map { String(decoding: $0, as: UTF8.self) } ?? ""
        return PlatformDownloadName(stem: "file", suffix: safe, windows: windows)
    }

    private func candidate(_ index: Int, in folder: String? = nil) -> String {
        var input: [UInt8] = [windows ? 1 : 0]
        input.append(counted: stem.utf8)
        input.append(counted: suffix.utf8)
        input.append(littleEndian: UInt32(index))
        if let folder {
            input.append(1)
            input.append(counted: folder.utf8)
        } else {
            input.append(0)
        }
        guard let out = telegram_export_text_name(6, input, input.count).bytes else { return "_" }
        return String(decoding: out, as: UTF8.self)
    }

    public func copy(in folder: String, using copyItem: (String) throws -> Void) -> String? {
        guard !folder.isEmpty, !folder.utf8.contains(0) else { return nil }
        for name in [self, neutral] {
            for index in 0...Self.lastIndex {
                let path = (folder as NSString).appendingPathComponent(name.candidate(index, in: folder))
                if FileManager.default.fileExists(atPath: path) { continue }
                do {
                    try copyItem(path)
                    return path
                } catch let error as CocoaError where error.code == .fileWriteFileExists {
                    continue
                } catch let error as CocoaError where error.code == .fileWriteUnknown {
                    break
                } catch {
                    return nil
                }
            }
        }
        return nil
    }

    public static func windowsComponent(_ raw: String) -> String? {
        let bytes = Array(raw.utf8)
        return telegram_export_text_name(8, bytes, bytes.count).bytes.map { String(decoding: $0, as: UTF8.self) }
    }

    private static func flag(_ kind: UInt8, _ text: String) -> Bool {
        var input: [UInt8] = [kind]
        input.append(contentsOf: text.utf8)
        return telegram_export_text_name(9, input, input.count).bytes?.first == 1
    }

    public static func isWindowsDeviceName(_ name: String) -> Bool { flag(0, name) }

    public static func isDocument(_ name: String) -> Bool {
        #if os(Windows)
        return flag(2, name)
        #else
        return flag(1, name)
        #endif
    }

    public static func isRiskyForSystem(_ fileExtension: String) -> Bool {
        #if os(Windows)
        return isRiskyForWindows(fileExtension)
        #elseif os(Linux) || os(Android)
        return isRiskyForLinux(fileExtension)
        #else
        return false
        #endif
    }

    static func isRiskyForWindows(_ fileExtension: String) -> Bool { flag(3, fileExtension) }
    static func isRiskyForLinux(_ fileExtension: String) -> Bool { flag(4, fileExtension) }
}

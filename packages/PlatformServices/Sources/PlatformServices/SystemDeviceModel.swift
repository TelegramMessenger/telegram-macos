import Foundation
#if os(Windows)
import WinSDK
#endif

struct SystemDeviceModel: Equatable {
    static let current: SystemDeviceModel? = {
        #if os(Windows)
        SystemDeviceModel(registryValue: firmwareValue)
        #else
        nil
        #endif
    }()

    private static let placeholders: Set<String> = [
        "allseries", "defaultstring", "invalid", "na", "none", "notapplicable", "notavailable", "notdefined", "notspecified", "oem",
        "systemmanufacturer", "systemproductname", "systemversion", "type1productconfigid", "undefined", "unknown",
    ]
    private static let companyWords: Set<String> = [
        "co", "computer", "corp", "corporation", "electronics", "gmbh", "inc", "international", "limited", "ltd", "technology",
    ]
    private static let separators = CharacterSet.whitespacesAndNewlines.union(.controlCharacters).union(CharacterSet(charactersIn: "_"))

    var vendor = ""
    var product = ""
    var version = ""
    var boardVendor = ""
    var board = ""

    var name: String {
        let marketing = vendor.lowercased().hasPrefix("lenovo") && version.trimmingCharacters(in: .whitespacesAndNewlines) != "1.0" ? Self.words(version) : []
        return Self.title(marketing.isEmpty ? Self.words(product) : marketing, vendor: vendor)
            ?? Self.title(Self.words(board), vendor: boardVendor) ?? "PC"
    }

    private static func title(_ model: [String], vendor: String) -> String? {
        guard let first = model.first?.lowercased() else { return nil }
        var maker = words(vendor.replacingOccurrences(of: ",", with: " "))
        while maker.count > 1, let last = maker.last, companyWords.contains(letters(last)) { maker.removeLast() }
        if let brand = maker.first?.lowercased(), brand.hasPrefix(first) || first.hasPrefix(brand) { maker = [] }
        return (maker + model).joined(separator: " ")
    }

    private static func words(_ text: String) -> [String] {
        let known = letters(text)
        guard known.contains(where: { $0.isLetter }), !known.hasPrefix("tobefilled"), !placeholders.contains(known) else { return [] }
        var words: [String] = []
        for word in text.components(separatedBy: separators) where !word.isEmpty && word.lowercased() != words.last?.lowercased() {
            words.append(word)
        }
        return words
    }

    private static func letters(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    #if os(Windows)
    private static func firmwareValue(_ name: String) -> String? {
        let key = Array("HARDWARE\\DESCRIPTION\\System\\BIOS".utf16) + [0]
        var text = [WCHAR](repeating: 0, count: 256)
        var size = DWORD(text.count * MemoryLayout<WCHAR>.size)
        guard RegGetValueW(HKEY_LOCAL_MACHINE, key, Array(name.utf16) + [0], DWORD(RRF_RT_REG_SZ), nil, &text, &size) == ERROR_SUCCESS else { return nil }
        return String(decoding: text.prefix { $0 != 0 }, as: UTF16.self)
    }
    #endif
}

extension SystemDeviceModel {
    init(registryValue: (String) -> String?) {
        func text(_ name: String) -> String { registryValue(name) ?? "" }
        self.init(vendor: text("SystemManufacturer"), product: text("SystemProductName"), version: text("SystemVersion"),
                  boardVendor: text("BaseBoardManufacturer"), board: text("BaseBoardProduct"))
    }
}

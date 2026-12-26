import Foundation

public struct PlatformDownloadName {
    private static let componentLimit = 255
    private static let windowsPathLimit = 259
    private static let shortestStem = 16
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
        var name = ""
        for scalar in raw.unicodeScalars {
            name.unicodeScalars.append(scalar == "/" || scalar.value == 0 || Self.isBidiControl(scalar) || (name.isEmpty && (scalar == "." || "/\(Character(scalar))".count == 1)) ? "_" : scalar)
        }
        if windows {
            name = Self.windowsComponent(name) ?? "_"
        }
        if name.last == "." { name.removeLast() }
        if name.isEmpty { name = "_" }
        if let dot = name.lastIndex(of: "."), dot != name.startIndex {
            stem = String(name[..<dot])
            suffix = String(name[dot...])
        } else {
            stem = name
            let ext = fallbackExtension() ?? ""
            guard !ext.unicodeScalars.contains(where: { Self.illegalFileNameScalars.contains($0) || $0.value < 32 || Self.isBidiControl($0) }),
                  ext.last != ".", ext.last != " " else { return nil }
            suffix = ext.isEmpty ? "" : "." + ext
        }
        guard units(suffix + "_ (\(Self.lastIndex))") <= Self.componentLimit else { return nil }
    }

    private init(stem: String, suffix: String, windows: Bool) { (self.stem, self.suffix, self.windows) = (stem, suffix, windows) }

    public var fileName: String { candidate(0) }

    public var neutral: PlatformDownloadName {
        PlatformDownloadName(stem: "file", suffix: Self.isPlainExtension(suffix.dropFirst()) ? suffix : "", windows: windows)
    }

    public static func isPlainExtension(_ fileExtension: Substring) -> Bool {
        fileExtension.count <= 32 && fileExtension.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    private func units(_ text: String) -> Int { windows ? text.utf16.count : text.utf8.count }

    private func candidate(_ index: Int, in folder: String? = nil) -> String {
        let ending = index == 0 ? suffix : " (\(index))" + suffix
        var remaining = Self.componentLimit - units(ending)
        if windows, let folder {
            let room = Self.windowsPathLimit - units(folder + "/" + ending)
            if room >= Self.shortestStem { remaining = min(remaining, room) }
        }
        let prefix = stem.prefix { character in
            remaining -= units(String(character))
            return remaining >= 0
        }
        var name = (prefix.isEmpty ? "_" : String(prefix)) + ending
        if windows {
            name = Self.windowsComponent(name) ?? "_"
            if units(name) > Self.componentLimit { return "_" + ending }
        }
        return name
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

    public static func isBidiControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isBidiControl
    }

    public static func windowsComponent(_ raw: String) -> String? {
        var cleaned = String(raw.map { character -> Character in
            if character.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 || Self.illegalFileNameScalars.contains($0) || Self.isBidiControl($0) }) {
                return "_"
            }
            return character
        })
        while let last = cleaned.last, last == " " || last == "." {
            cleaned.removeLast()
        }
        guard !cleaned.isEmpty else { return nil }
        return isWindowsDeviceName(cleaned) ? "_" + cleaned : cleaned
    }

    public static func isWindowsDeviceName(_ name: String) -> Bool {
        var stem = name.unicodeScalars.prefix { $0 != "." }
        while stem.last == " " { stem.removeLast() }
        return reservedDeviceNames.contains(String(stem).uppercased())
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

    static func isRiskyForWindows(_ fileExtension: String) -> Bool {
        riskyForWindows.contains(fileExtension.lowercased())
    }

    static func isRiskyForLinux(_ fileExtension: String) -> Bool {
        riskyForLinux.contains(fileExtension.lowercased())
    }

    private static let riskyForLinux: Set<String> = ["elf", "flatpak", "flatpakref", "flatpakrepo", "jnlp", "kdelnk", "service", "snap", "ymp"]
    private static let riskyForWindows = Set("""
        ade adp app appcontent-ms appinstaller application appref-ms appx appxbundle asa asp aspx asx bas bat bgi cab cdx cdxml cer chm cmd cnt com cpl crt csh der
        deskthemepack diagcab diagcfg diagpkg exe fxp gadget grp hlp hpj hta htc img inf ins iso isp its jar jnlp js jse ksh library-ms lnk mad maf mag mam maq mar mas
        mat mau mav maw mcf mda mdb mde mdt mdw mdz mht mhtml msc msh msh1 msh1xml msh2 msh2xml mshxml msi msix msixbundle msp mst msu ocx ops osd osdx pcd pif pl plg
        ppkg prf prg printerexport ps1 ps1xml ps2 ps2xml psc1 psc2 psd1 psdm1 psm1 pssc pst py pyc pyd pyo pyw pyz pyzw rdp reg scf scr sct search-ms searchconnector-ms
        settingcontent-ms shb shs theme themepack tmp udl url vb vbe vbp vbs vhd vhdx vsmacros vsto vsw webpnp website ws wsb wsc wsf wsh xbap xll xnk
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let illegalFileNameScalars = Set("<>:\"/\\|?*".unicodeScalars)
    private static let reservedDeviceNames: Set<String> = [
        "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$",
        "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "COM¹", "COM²", "COM³",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9", "LPT¹", "LPT²", "LPT³",
    ]
}

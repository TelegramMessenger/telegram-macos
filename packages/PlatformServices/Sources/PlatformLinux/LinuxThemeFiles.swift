import Foundation

struct LinuxThemeFiles {
    private let desktops: [String]
    private let directories: [String]
    private let themeOverride: String?

    init?(_ environment: [String: String], home: String) {
        desktops = (environment["XDG_CURRENT_DESKTOP"] ?? "").components(separatedBy: ":")
        guard Set(desktops).isDisjoint(with: ["GNOME", "X-Cinnamon", "MATE", "Budgie", "Unity", "Pantheon", "COSMIC"]) else { return nil }
        func value(_ name: String) -> String? { environment[name].flatMap { $0.isEmpty ? nil : $0 } }
        let user = value("XDG_CONFIG_HOME").flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + "/.config"
        directories = [user] + (value("XDG_CONFIG_DIRS") ?? "/etc/xdg").components(separatedBy: ":").filter { $0.hasPrefix("/") }
        themeOverride = value("GTK_THEME")
    }

    func read() -> PortalAppearanceSnapshot { desktops.contains("KDE") ? plasma() : gtk() }

    private func plasma() -> PortalAppearanceSnapshot {
        let settings = values(in: ["kdeglobals"])
        let isDark = settings["[Colors:Window]BackgroundNormal"].flatMap(Self.isDarkColor) ?? settings["[General]ColorScheme"].map(Self.isDarkName)
        return PortalAppearanceSnapshot(colorScheme: isDark.map { $0 ? 1 : 2 },
                                        accentColor: settings["[Colors:Selection]BackgroundNormal"].flatMap(Self.selectionColor),
                                        enableAnimations: settings["[KDE]AnimationDurationFactor"].flatMap(Double.init).map { $0 > 0 })
    }

    private static let gtk4 = "gtk-4.0/settings.ini"
    private static let motionKey = "[Settings]gtk-interface-reduced-motion"

    private func gtk() -> PortalAppearanceSnapshot {
        let settings = values(in: ["gtk-3.0/settings.ini", Self.gtk4])
        func flag(_ key: String) -> Bool? { settings["[Settings]" + key].map { ["1", "true"].contains($0.lowercased()) } }
        let theme = ((desktops.contains("XFCE") ? xfceTheme() : nil) ?? settings["[Settings]gtk-theme-name"]).map(Self.isDarkName)
        let isDark = themeOverride.map(Self.isDarkName) ?? (theme == true ? true : flag("gtk-application-prefer-dark-theme") ?? theme)
        let animations = settings[Self.motionKey] == "reduce" ? false : flag("gtk-enable-animations")
        return PortalAppearanceSnapshot(colorScheme: isDark.map { $0 ? 1 : 2 }, enableAnimations: animations)
    }

    private func xfceTheme() -> String? {
        for directory in directories {
            for line in lines(directory + "/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml") where line.contains("name=\"ThemeName\"") {
                let parts = line.components(separatedBy: " value=\"")
                if parts.count == 2, let theme = parts[1].split(separator: "\"").first { return String(theme) }
            }
        }
        return nil
    }

    private func values(in files: [String]) -> [String: String] {
        var values: [String: String] = [:]
        for directory in directories {
            for file in files {
                var group = ""
                var motion: String?
                for line in lines(directory + "/" + file) {
                    if line.hasPrefix("[") {
                        group = line
                    } else if let equals = line.firstIndex(of: "="), !line.hasPrefix("#") {
                        let key = group + line[..<equals].trimmingCharacters(in: .whitespaces)
                        guard values[key] == nil else { continue }
                        let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
                        if key == Self.motionKey {
                            if file == Self.gtk4 && group == "[Settings]" { motion = value }
                        } else {
                            values[key] = value
                        }
                    }
                }
                if motion == "reduce" || motion == "no-preference" {
                    values[Self.motionKey] = motion
                }
            }
        }
        return values
    }

    private func lines(_ path: String) -> [String] {
        guard let data = FileManager.default.contents(atPath: path) else { return [] }
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isDarkName(_ name: String) -> Bool {
        name.lowercased().split { !$0.isLetter }.contains { $0.hasSuffix("dark") }
    }

    private static func selectionColor(_ color: String) -> PortalRGB? {
        let fields = color.split(separator: ",", maxSplits: 4, omittingEmptySubsequences: false)
        guard fields.count == 3 || fields.count == 4 else { return nil }
        var components: [Double] = []
        for field in fields {
            let value = field.trimmingCharacters(in: .whitespaces)
            guard value.utf8.allSatisfy((48...57).contains), let byte = UInt8(value) else { return nil }
            components.append(Double(byte) / 255)
        }
        return PortalRGB(red: components[0], green: components[1], blue: components[2])
    }

    private static func isDarkColor(_ color: String) -> Bool? {
        let parts = color.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count >= 3, parts.allSatisfy((0...255).contains) else { return nil }
        return (parts[0] * 11 + parts[1] * 16 + parts[2] * 5) / 32 < 192
    }
}

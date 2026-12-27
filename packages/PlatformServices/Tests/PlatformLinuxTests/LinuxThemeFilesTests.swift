#if !os(Windows)
import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxThemeFilesTests: XCTestCase {
    private final class Bus: PortalAppearanceBus {
        var snapshot: PortalAppearanceSnapshot?
        var changed: ((PortalAppearanceSignal) -> Void)?

        func read(_ reply: @escaping (PortalAppearanceSnapshot?) -> Void) { reply(snapshot) }

        func observe(_ handler: @escaping (PortalAppearanceSignal) -> Void) -> PlatformObservation {
            changed = handler
            return PlatformBlockObservation {}
        }
    }

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("theme-\(UUID().uuidString)")

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func write(_ text: String, to path: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func files(_ desktop: String, _ environment: [String: String] = [:]) -> LinuxThemeFiles? {
        LinuxThemeFiles(["XDG_CURRENT_DESKTOP": desktop, "XDG_CONFIG_DIRS": "relative:" + root.path + "/system"].merging(environment) { $1 }, home: root.path)
    }

    private func scheme(_ desktop: String, _ environment: [String: String] = [:]) -> Int? { files(desktop, environment)?.read().colorScheme }

    func testGTKSettingsChooseTheScheme() throws {
        XCTAssertEqual(files("sway")?.read(), PortalAppearanceSnapshot())
        for (settings, expected) in [("gtk-theme-name=Adwaita-dark", 1), ("gtk-theme-name = Mint-Y-Dark-Aqua", 1), ("gtk-theme-name=Arc-Darker", 2), ("gtk-theme-name=Adwaita", 2),
                                     ("gtk-theme-name=Adwaita\ngtk-application-prefer-dark-theme=1", 1), ("gtk-application-prefer-dark-theme=TRUE", 1),
                                     ("gtk-theme-name=Adwaita-dark\ngtk-application-prefer-dark-theme=0", 1), ("#gtk-theme-name=Adwaita-dark\ngtk-application-prefer-dark-theme=false", 2)] {
            try write("[Settings]\r\n\(settings)\r\n", to: ".config/gtk-3.0/settings.ini")
            XCTAssertEqual(scheme("sway"), expected, settings)
        }
        XCTAssertEqual(scheme("sway", ["GTK_THEME": "Adwaita:dark"]), 1)
        try write("[Other]\ngtk-theme-name=Adwaita-dark\n", to: ".config/gtk-3.0/settings.ini")
        XCTAssertNil(scheme("sway"))
        try write("[Settings]\ngtk-theme-name=Adwaita-dark\n", to: "system/gtk-3.0/settings.ini")
        XCTAssertEqual(scheme("sway"), 1)
        XCTAssertEqual(scheme("sway", ["GTK_THEME": "Adwaita"]), 2)
        try write("[Settings]\ngtk-theme-name=Adwaita\n", to: "own/gtk-4.0/settings.ini")
        XCTAssertEqual(scheme("sway", ["XDG_CONFIG_HOME": root.path + "/own"]), 2)
    }

    func testGTK4MotionUsesTheLastEntryOfTheFirstValidFile() throws {
        let user = ".config/gtk-4.0/settings.ini", system = "system/gtk-4.0/settings.ini"
        let key = "gtk-interface-reduced-motion"
        let settings = try XCTUnwrap(files("sway"))
        try write("[Settings]\n\(key)=reduce", to: ".config/gtk-3.0/settings.ini")
        for value in ["", "1", "REDUCE", "true", "reduce-more"] {
            try write("[Settings]\n\(key)=\(value)\n#\(key)=reduce\n[Other]\n\(key)=reduce", to: user)
            XCTAssertNil(settings.read().enableAnimations, value)
        }
        try write("[Settings]\n\(key) = reduce ", to: system)
        XCTAssertEqual(settings.read().enableAnimations, false)
        XCTAssertNil(files("KDE")?.read().enableAnimations)
        try write("[Settings]gtk-\ninterface-reduced-motion=no-preference", to: user)
        XCTAssertEqual(settings.read().enableAnimations, false)
        try write("[Settings]\n\(key)=reduce\n\(key)=no-preference", to: user)
        XCTAssertNil(settings.read().enableAnimations)
        try write("[Settings]\ngtk-enable-animations=true\n\(key)=no-preference", to: user)
        XCTAssertEqual(settings.read().enableAnimations, true)
        try write("[Settings]\n\(key)=no-preference\n\(key)=unknown", to: user)
        XCTAssertEqual(settings.read().enableAnimations, false)
        try write("[Settings]\n\(key)=no-preference", to: system)
        try write("[Settings]\n\(key)=reduce\n\(key)=unknown", to: user)
        XCTAssertNil(settings.read().enableAnimations)
        try write("[Settings]\n\(key)=no-preference\n\(key)=reduce", to: user)
        XCTAssertEqual(settings.read().enableAnimations, false)
    }

    func testGTK4MotionChangesOnlyNotifyWhenTheEffectivePreferenceChanges() throws {
        let path = ".config/gtk-4.0/settings.ini"
        let bus = Bus()
        var poll: (() -> Void)?
        let appearance = PortalAppearance(bus: bus, themeFiles: files("sway"), timer: { _, action in poll = action; return PlatformBlockObservation {} }, watch: { _ in nil }, deliver: { $0() })
        let refresh = try XCTUnwrap(poll)
        var motions: [Bool] = []
        let token = appearance.observeDisplayOptions { motions.append(appearance.reduceMotion) }
        let theme = appearance.observeAppearance { XCTFail("motion changed the theme") }
        defer { token.cancel(); theme.cancel() }
        XCTAssertFalse(appearance.reduceMotion)
        try write("[Settings]\ngtk-enable-animations=true\ngtk-interface-reduced-motion=reduce", to: path)
        refresh()
        refresh()
        XCTAssertEqual(motions, [true])
        bus.snapshot = PortalAppearanceSnapshot(enableAnimations: true)
        bus.changed?(.changed)
        XCTAssertTrue(appearance.reduceMotion)
        try write("[Settings]\ngtk-enable-animations=true", to: path)
        refresh()
        XCTAssertEqual(motions, [true, false])
        bus.snapshot = PortalAppearanceSnapshot(enableAnimations: false)
        bus.changed?(.changed)
        try write("[Settings]\ngtk-interface-reduced-motion=no-preference", to: path)
        refresh()
        XCTAssertTrue(appearance.reduceMotion)
        try write("[Settings]\ngtk-enable-animations=0\ngtk-interface-reduced-motion=no-preference", to: path)
        bus.snapshot = nil
        bus.changed?(.invalidated)
        XCTAssertTrue(appearance.reduceMotion)
        XCTAssertEqual(motions, [true, false, true])
    }

    func testXfceThemeComesBeforeTheGTKFile() throws {
        try write("[Settings]\ngtk-theme-name=Adwaita\n", to: ".config/gtk-3.0/settings.ini")
        try write("""
        <?xml version="1.0" encoding="UTF-8"?>
        <channel name="xsettings" version="1.0">
          <property name="Net" type="empty">
            <property name="ThemeName" type="string" value="Greybird-dark"/>
            <property name="IconThemeName" type="string" value="elementary"/>
          </property>
        </channel>
        """, to: ".config/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml")
        XCTAssertEqual(scheme("XFCE"), 1)
        XCTAssertEqual(scheme("i3"), 2)
    }

    func testPlasmaUsesItsColorsAndAnimationSpeed() throws {
        try write("[Settings]\ngtk-theme-name=Adwaita-dark\n", to: ".config/gtk-3.0/settings.ini")
        XCTAssertNil(scheme("KDE"))
        try write("[General]\nColorScheme=BreezeDark\n\n[KDE]\nAnimationDurationFactor=0\n", to: "system/kdeglobals")
        XCTAssertEqual(files("KDE")?.read(), PortalAppearanceSnapshot(colorScheme: 1, enableAnimations: false))
        for (color, expected) in [("239,240,241", 2), ("32,35,38", 1), ("192,192,192", 2), ("191,191,191,255", 1), ("300,0,0", 1), ("255,255,255,x", 1)] {
            try write("[Colors:View]\nBackgroundNormal=0,0,0\n[Colors:Window]\nBackgroundNormal=\(color)\n[KDE]\nAnimationDurationFactor=0.5\n", to: ".config/kdeglobals")
            XCTAssertEqual(files("KDE")?.read(), PortalAppearanceSnapshot(colorScheme: expected, enableAnimations: true), color)
        }
    }

    func testPlasmaHexColorsMatchByteTriples() throws {
        for accent in ["#369", "#336699", "#80336699"] {
            try write("[Colors:Window]\nBackgroundNormal=#c0C0c0\n[Colors:Selection]\nBackgroundNormal=\(accent)", to: ".config/kdeglobals")
            XCTAssertEqual(files("KDE")?.read(), PortalAppearanceSnapshot(colorScheme: 2, accentColor: PortalRGB(red: 0.2, green: 0.4, blue: 0.6)), accent)
        }
        try write("[Colors:Window]\nBackgroundNormal=#ffBFBFBF", to: ".config/kdeglobals")
        XCTAssertEqual(scheme("KDE"), 1)
    }

    func testPlasmaSelectionColorUsesTheFirstConfiguredByteTriple() throws {
        let selection = "[Colors:Selection]\nBackgroundNormal="
        try write("[General]\nAccentColor=1,2,3\n[Colors:Window]\nBackgroundNormal=4,5,6\n", to: ".config/kdeglobals")
        XCTAssertNil(files("KDE")?.read().accentColor)
        try write(selection + "0,255,0", to: "system/kdeglobals")
        XCTAssertEqual(files("KDE")?.read().accentColor, PortalRGB(red: 0, green: 1, blue: 0))
        try write(selection + " 51, 102,153 , 42\n", to: ".config/kdeglobals")
        XCTAssertEqual(files("KDE")?.read().accentColor, PortalRGB(red: 0.2, green: 0.4, blue: 0.6))
        XCTAssertNil(files("sway")?.read().accentColor)
        for value in ["", "#", "#1234", "#12xz56", "#+12345", "1,2", "1,,2,3", "1,2,3,", "1,2,3,4,5", "1,2,+3", "-1,2,3", "1,2,x", "256,0,0", "1,2,3,256", "1,2,3,x"] {
            try write(selection + value, to: ".config/kdeglobals")
            XCTAssertNil(files("KDE")?.read().accentColor, value)
        }
    }

    func testPlasmaAccentTracksFileChangesWhenThePortalHasNoValidColor() throws {
        let selection = "[Colors:Selection]\nBackgroundNormal="
        let path = ".config/kdeglobals"
        try write(selection + "51,102,153,0", to: path)
        let bus = Bus()
        var poll: (() -> Void)?
        let appearance = PortalAppearance(bus: bus, themeFiles: files("KDE"), timer: { _, action in poll = action; return PlatformBlockObservation {} }, watch: { _ in nil }, deliver: { $0() })
        var changes = 0, displayChanges = 0
        let tokens = [appearance.observeAppearance { changes += 1 }, appearance.observeDisplayOptions { displayChanges += 1 }]
        defer { tokens.forEach { $0.cancel() } }
        let first = PortalRGB(red: 0.2, green: 0.4, blue: 0.6)
        XCTAssertEqual(appearance.accentColorValue, first)
        XCTAssertEqual(appearance.platformAccentColor?.alpha, 1)
        try write(selection + "51,102,153,255", to: path)
        poll?()
        bus.snapshot = PortalAppearanceSnapshot(accentColor: first)
        bus.changed?(.changed)
        XCTAssertEqual(changes, 0)

        let portal = PortalRGB(red: 1, green: 0, blue: 0)
        bus.snapshot = PortalAppearanceSnapshot(accentColor: portal)
        bus.changed?(.changed)
        try write(selection + "0,0,255", to: path)
        poll?()
        XCTAssertEqual(appearance.accentColorValue, portal)
        XCTAssertEqual(changes, 1)

        for red in [Double.nan, .infinity, -1, 2] {
            bus.snapshot = PortalAppearanceSnapshot(accentColor: PortalRGB(red: red, green: 0, blue: 0))
            bus.changed?(.changed)
            XCTAssertEqual(appearance.accentColorValue, PortalRGB(red: 0, green: 0, blue: 1))
            XCTAssertEqual(changes, 2)
        }
        bus.snapshot = PortalAppearanceSnapshot()
        bus.changed?(.changed)
        bus.snapshot = nil
        bus.changed?(.invalidated)
        XCTAssertEqual(changes, 2)
        try write(selection + "0,255,0", to: path)
        poll?()
        poll?()
        XCTAssertEqual(appearance.platformAccentColor?.green, 1)
        XCTAssertEqual(changes, 3)
        try FileManager.default.removeItem(at: root.appendingPathComponent(path))
        poll?()
        XCTAssertNil(appearance.platformAccentColor)
        XCTAssertEqual([changes, displayChanges], [4, 0])
    }

    func testPortalSwitchToLightUsesOnlyTheAvailablePlasmaAccent() throws {
        for hasColor in [false, true] {
            if hasColor { try write("[Colors:Selection]\nBackgroundNormal=0,0,255", to: ".config/kdeglobals") }
            let bus = Bus()
            bus.snapshot = PortalAppearanceSnapshot(colorScheme: 1, accentColor: PortalRGB(red: 0.25, green: 0.5, blue: 1), enableAnimations: false)
            let appearance = PortalAppearance(bus: bus, themeFiles: files("KDE"), timer: { _, _ in PlatformBlockObservation {} }, watch: { _ in nil }, deliver: { $0() })
            var changes = 0, displayChanges = 0
            let tokens = [appearance.observeAppearance { changes += 1 }, appearance.observeDisplayOptions { displayChanges += 1 }]
            defer { tokens.forEach { $0.cancel() } }
            bus.snapshot = PortalAppearanceSnapshot(colorScheme: 2)
            bus.changed?(.changed)
            XCTAssertEqual(appearance.effectiveAppearance, .light)
            XCTAssertEqual(appearance.accentColorValue, hasColor ? PortalRGB(red: 0, green: 0, blue: 1) : nil)
            XCTAssertFalse(appearance.reduceMotion)
            XCTAssertEqual([changes, displayChanges], [1, 1])
        }
    }

    func testDesktopsWithTheirOwnSchemeIgnoreTheFiles() {
        for desktop in ["GNOME", "ubuntu:GNOME", "X-Cinnamon", "MATE", "Budgie", "Unity:Unity7:ubuntu", "Pantheon", "COSMIC"] { XCTAssertNil(files(desktop), desktop) }
    }

    func testFilesFillInForThePortalAndFollowChanges() throws {
        try write("[Settings]\ngtk-theme-name=Adwaita-dark\ngtk-enable-animations=0\n", to: ".config/gtk-3.0/settings.ini")
        let bus = Bus()
        var poll: (() -> Void)?
        let appearance = PortalAppearance(bus: bus, themeFiles: files("sway"), timer: { _, action in poll = action; return PlatformBlockObservation {} }, watch: { _ in nil }, deliver: { $0() })
        var changes = 0, displayChanges = 0
        let tokens = [appearance.observeAppearance { changes += 1 }, appearance.observeDisplayOptions { displayChanges += 1 }]
        defer { tokens.forEach { $0.cancel() } }
        XCTAssertEqual(appearance.effectiveAppearance, .dark)
        XCTAssertTrue(appearance.reduceMotion)

        bus.snapshot = PortalAppearanceSnapshot(colorScheme: 0, enableAnimations: true)
        bus.changed?(.changed)
        XCTAssertEqual(appearance.effectiveAppearance, .dark)
        XCTAssertTrue(appearance.reduceMotion)
        XCTAssertEqual(changes, 0)

        bus.snapshot = PortalAppearanceSnapshot(colorScheme: 2)
        bus.changed?(.changed)
        XCTAssertEqual(appearance.effectiveAppearance, .light)
        poll?()
        XCTAssertEqual(changes, 1)

        bus.snapshot = nil
        bus.changed?(.invalidated)
        XCTAssertEqual(appearance.effectiveAppearance, .dark)
        try write("[Settings]\ngtk-theme-name=Adwaita\n", to: ".config/gtk-3.0/settings.ini")
        poll?()
        poll?()
        XCTAssertEqual(appearance.effectiveAppearance, .light)
        XCTAssertFalse(appearance.reduceMotion)
        XCTAssertEqual([changes, displayChanges], [3, 1])
    }

    #if os(Linux)
    private func waitForScheme(_ appearance: PortalAppearance, _ dark: Bool) -> Bool {
        let end = Date().addingTimeInterval(2)
        while (appearance.effectiveAppearance == .dark) != dark, Date() < end { usleep(10_000) }
        return (appearance.effectiveAppearance == .dark) == dark
    }

    func testAReplacedMissingOrLinkedThemeFileIsSeenAtOnce() throws {
        let path = ".config/gtk-3.0/settings.ini"
        var timers = 0
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".config"), withIntermediateDirectories: true)
        let appearance = PortalAppearance(bus: Bus(), themeFiles: files("sway"), timer: { _, _ in timers += 1; return PlatformBlockObservation {} }, deliver: { $0() })
        XCTAssertEqual(timers, 0)
        XCTAssertEqual(appearance.effectiveAppearance, .light)
        try write("[Settings]\ngtk-theme-name=Adwaita-dark\n", to: path)
        XCTAssertTrue(waitForScheme(appearance, true), "file created in a folder that was missing")
        let file = root.appendingPathComponent(path)
        try Data("[Settings]\ngtk-theme-name=Adwaita\n".utf8).write(to: file.appendingPathExtension("new"))
        _ = try FileManager.default.replaceItemAt(file, withItemAt: file.appendingPathExtension("new"))
        XCTAssertTrue(waitForScheme(appearance, false), "file replaced by a rename")
    }

    func testTheTargetOfALinkedThemeFileIsWatched() throws {
        let file = root.appendingPathComponent(".config/gtk-3.0/settings.ini")
        try write("[Settings]\ngtk-theme-name=Adwaita-dark\n", to: "elsewhere/dark.ini")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: root.appendingPathComponent("elsewhere/dark.ini"))
        let appearance = PortalAppearance(bus: Bus(), themeFiles: files("sway"), timer: { _, _ in XCTFail("timer"); return PlatformBlockObservation {} }, deliver: { $0() })
        XCTAssertTrue(waitForScheme(appearance, true))
        try write("[Settings]\ngtk-theme-name=Adwaita\n", to: "elsewhere/dark.ini")
        XCTAssertTrue(waitForScheme(appearance, false), "target of the link changed")
    }

    func testAThemeFolderRemovedAndMadeAgainIsStillWatched() throws {
        let path = ".config/gtk-3.0/settings.ini"
        try write("[Settings]\ngtk-theme-name=Adwaita-dark\n", to: path)
        let appearance = PortalAppearance(bus: Bus(), themeFiles: files("sway"), timer: { _, _ in PlatformBlockObservation {} }, deliver: { $0() })
        XCTAssertTrue(waitForScheme(appearance, true))
        try FileManager.default.removeItem(at: root.appendingPathComponent(path).deletingLastPathComponent())
        XCTAssertTrue(waitForScheme(appearance, false), "folder removed")
        try write("[Settings]\ngtk-theme-name=Adwaita-dark\n", to: path)
        XCTAssertTrue(waitForScheme(appearance, true), "folder made again")
        try write("[Settings]\ngtk-theme-name=Adwaita\n", to: path)
        XCTAssertTrue(waitForScheme(appearance, false), "file in the new folder changed")
        let folder = root.appendingPathComponent(path).deletingLastPathComponent()
        try FileManager.default.moveItem(at: folder, to: folder.appendingPathExtension("old"))
        try write("[Settings]\ngtk-theme-name=Adwaita-dark\n", to: path)
        XCTAssertTrue(waitForScheme(appearance, true), "folder renamed and made again")
        try write("[Settings]\ngtk-theme-name=Adwaita\n", to: path)
        XCTAssertTrue(waitForScheme(appearance, false), "file in the folder after the rename changed")
    }
    #endif
}
#endif

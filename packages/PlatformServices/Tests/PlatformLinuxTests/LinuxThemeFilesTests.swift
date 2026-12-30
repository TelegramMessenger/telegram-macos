#if !os(Windows)
import Foundation
@testable import PlatformLinux
import PlatformServices
import PlatformTestSupport
import XCTest

final class LinuxThemeFilesTests: XCTestCase {
    private final class Bus: PortalAppearanceBus {
        var snapshot: PortalAppearanceSnapshot?
        var changed: ((PortalAppearanceSignal) -> Void)?
        var poll: (() -> Void)?, changes = [0, 0], tokens: [PlatformObservation] = []

        func read(_ reply: @escaping (PortalAppearanceSnapshot?) -> Void) { reply(snapshot) }

        func observe(_ handler: @escaping (PortalAppearanceSignal) -> Void) -> PlatformObservation {
            changed = handler
            return PlatformBlockObservation {}
        }

        func send(_ snapshot: PortalAppearanceSnapshot?) {
            self.snapshot = snapshot
            changed?(snapshot == nil ? .invalidated : .changed)
        }
    }

    private lazy var root = temporaryFolder("theme-")

    private func write(_ text: String, to path: String) throws {
        try writeFixture(text, to: path, in: root)
    }

    private func files(_ desktop: String, _ environment: [String: String] = [:]) -> LinuxThemeFiles? {
        LinuxThemeFiles(["XDG_CURRENT_DESKTOP": desktop, "XDG_CONFIG_DIRS": "relative:" + root.path + "/system"].merging(environment) { $1 }, home: root.path)
    }

    private func scheme(_ desktop: String, _ environment: [String: String] = [:]) -> Int? { files(desktop, environment)?.read().colorScheme }

    private func follow(_ bus: Bus, _ desktop: String) -> PortalAppearance {
        let appearance = PortalAppearance(bus: bus, themeFiles: files(desktop), timer: { [unowned bus] _, action in bus.poll = action; return PlatformBlockObservation {} }, watch: { _ in nil }, deliver: { $0() })
        bus.tokens = [appearance.observeAppearance { [unowned bus] in bus.changes[0] += 1 }, appearance.observeDisplayOptions { [unowned bus] in bus.changes[1] += 1 }]
        return appearance
    }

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
        bus.send(PortalAppearanceSnapshot(enableAnimations: true))
        XCTAssertTrue(appearance.reduceMotion)
        try write("[Settings]\ngtk-enable-animations=true", to: path)
        refresh()
        XCTAssertEqual(motions, [true, false])
        bus.send(PortalAppearanceSnapshot(enableAnimations: false))
        try write("[Settings]\ngtk-interface-reduced-motion=no-preference", to: path)
        refresh()
        XCTAssertTrue(appearance.reduceMotion)
        try write("[Settings]\ngtk-enable-animations=0\ngtk-interface-reduced-motion=no-preference", to: path)
        bus.send(nil)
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
        let appearance = follow(bus, "KDE")
        let first = PortalRGB(red: 0.2, green: 0.4, blue: 0.6)
        XCTAssertEqual(appearance.accentColorValue, first)
        XCTAssertEqual(appearance.platformAccentColor?.alpha, 1)
        try write(selection + "51,102,153,255", to: path)
        bus.poll?()
        bus.send(PortalAppearanceSnapshot(accentColor: first))
        XCTAssertEqual(bus.changes[0], 0)

        let portal = PortalRGB(red: 1, green: 0, blue: 0)
        bus.send(PortalAppearanceSnapshot(accentColor: portal))
        try write(selection + "0,0,255", to: path)
        bus.poll?()
        XCTAssertEqual(appearance.accentColorValue, portal)
        XCTAssertEqual(bus.changes[0], 1)

        for red in [Double.nan, .infinity, -1, 2] {
            bus.send(PortalAppearanceSnapshot(accentColor: PortalRGB(red: red, green: 0, blue: 0)))
            XCTAssertEqual(appearance.accentColorValue, PortalRGB(red: 0, green: 0, blue: 1))
            XCTAssertEqual(bus.changes[0], 2)
        }
        bus.send(PortalAppearanceSnapshot())
        bus.send(nil)
        XCTAssertEqual(bus.changes[0], 2)
        try write(selection + "0,255,0", to: path)
        bus.poll?()
        bus.poll?()
        XCTAssertEqual(appearance.platformAccentColor?.green, 1)
        XCTAssertEqual(bus.changes[0], 3)
        try FileManager.default.removeItem(at: root.appendingPathComponent(path))
        bus.poll?()
        XCTAssertNil(appearance.platformAccentColor)
        XCTAssertEqual(bus.changes, [4, 0])
    }

    func testPortalSwitchToLightUsesOnlyTheAvailablePlasmaAccent() throws {
        for hasColor in [false, true] {
            if hasColor { try write("[Colors:Selection]\nBackgroundNormal=0,0,255", to: ".config/kdeglobals") }
            let bus = Bus()
            bus.snapshot = PortalAppearanceSnapshot(colorScheme: 1, accentColor: PortalRGB(red: 0.25, green: 0.5, blue: 1), enableAnimations: false)
            let appearance = follow(bus, "KDE")
            bus.send(PortalAppearanceSnapshot(colorScheme: 2))
            XCTAssertEqual(appearance.effectiveAppearance, .light)
            XCTAssertEqual(appearance.accentColorValue, hasColor ? PortalRGB(red: 0, green: 0, blue: 1) : nil)
            XCTAssertFalse(appearance.reduceMotion)
            XCTAssertEqual(bus.changes, [1, 1])
        }
    }

    func testDesktopsWithTheirOwnSchemeIgnoreTheFiles() {
        for desktop in ["GNOME", "ubuntu:GNOME", "X-Cinnamon", "MATE", "Budgie", "Unity:Unity7:ubuntu", "Pantheon", "COSMIC"] { XCTAssertNil(files(desktop), desktop) }
    }

    func testFilesFillInForThePortalAndFollowChanges() throws {
        try write("[Settings]\ngtk-theme-name=Adwaita-dark\ngtk-enable-animations=0\n", to: ".config/gtk-3.0/settings.ini")
        let bus = Bus()
        let appearance = follow(bus, "sway")
        XCTAssertEqual(appearance.effectiveAppearance, .dark)
        XCTAssertTrue(appearance.reduceMotion)

        bus.send(PortalAppearanceSnapshot(colorScheme: 0, enableAnimations: true))
        XCTAssertEqual(appearance.effectiveAppearance, .dark)
        XCTAssertTrue(appearance.reduceMotion)
        XCTAssertEqual(bus.changes[0], 0)

        bus.send(PortalAppearanceSnapshot(colorScheme: 2))
        XCTAssertEqual(appearance.effectiveAppearance, .light)
        bus.poll?()
        XCTAssertEqual(bus.changes[0], 1)

        bus.send(nil)
        XCTAssertEqual(appearance.effectiveAppearance, .dark)
        try write("[Settings]\ngtk-theme-name=Adwaita\n", to: ".config/gtk-3.0/settings.ini")
        bus.poll?()
        bus.poll?()
        XCTAssertEqual(appearance.effectiveAppearance, .light)
        XCTAssertFalse(appearance.reduceMotion)
        XCTAssertEqual(bus.changes, [3, 1])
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

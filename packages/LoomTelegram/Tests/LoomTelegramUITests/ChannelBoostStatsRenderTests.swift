import AppKit
import ImageIO
import LoomTelegram
import XCTest
import LoomCore
import LoomCompiler
@_spi(LoomTools) import LoomUI

final class ChannelBoostStatsRenderTests: XCTestCase {
    private static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private final class BoostImages: LoomImageSource {
        private let icons: [String: CGImage]

        init() throws {
            func load(_ path: String) throws -> CGImage {
                let url = repository.appendingPathComponent("Telegram-Mac/Assets.xcassets/" + path)
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
                return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            }
            let bolt = try load("Icon_Booster_Multiplier.imageset/boost_8x12@2x.png")
            let tint = try XCTUnwrap(CGContext(data: nil, width: bolt.width, height: bolt.height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let bounds = CGRect(x: 0, y: 0, width: bolt.width, height: bolt.height)
            tint.clip(to: bounds, mask: bolt)
            tint.setFillColor(CGColor(gray: 1, alpha: 1))
            tint.fill(bounds)
            icons = [
                "boostStats:lightning": try load("Icon_Boost_Lighting.imageset/lightning_30@2x.png"),
                "boostStats:multiplier": try XCTUnwrap(tint.makeImage()),
            ]
        }

        func handles(_ name: String) -> Bool { icons[name] != nil }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            update(icons[name], false)
            return nil
        }
    }

    private func data(boosts: Int, next: Int?) -> Value {
        let status: Value = .record([
            "level": .int(0), "boosts": .int(boosts), "current": .int(0), "next": next.map(Value.int) ?? .null,
            "counterWidth": .int(74), "levelLabelWidth": .int(43), "premiumCount": .int(5), "premiumFraction": .double(0.25),
        ])
        let booster: Value = .record([
            "id": .string("alice"), "title": .string("Alice"), "subtitle": .string("Boost expires in one month"),
            "avatar": .string(""), "multiplier": .int(4), "reason": .string(""),
        ])
        return .record([
            "status": status, "boosters": .list([booster]), "boosterCount": .int(1), "prepaid": .list([]),
            "link": .string(""), "premiumColors": .list([.string("#6B93FF"), .string("#976FFF"), .string("#E46ACE")]),
        ])
    }

    private func view(theme base: LoomTheme, width: Int, boosts: Int, next: Int?, layers: LoomHostedLayerFactory? = nil) throws -> LoomView {
        let url = Self.repository.appendingPathComponent("packages/StatisticsUI/Sources/StatisticsUI/Loom/channel.booststats.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        var theme = base
        theme.colors["background"] = LoomTheme.rgb(theme.isDark ? 0x202020 : 0xeeeef2)
        theme.colors["premiumAccent"] = LoomTheme.rgb(0x976fff)
        var context = LoomUIContext(theme: theme, localize: { key in
            switch key {
            case "Boost.Badge.Level": return "Level %d"
            case "Stats.Boosts.GroupInfo": return "Boosted groups get more features."
            case "Stats.Boosts.Action.Boost": return "Boost Group"
            default: return key
            }
        })
        context.format = { key, arguments in
            if key == "VoiceOver.Boost.Progress" {
                return "\(arguments[0].text) of \(arguments[1].text) boosts to \(arguments[2].text)"
            }
            return nil
        }
        context.libraries = LoomTelegramLibraries.registry()
        let view = LoomView(document: document, context: context,
                            initialState: ["data": data(boosts: boosts, next: next), "screenWidth": .int(width),
                                           "hostedBoostTrack": .bool(layers != nil)],
                            frame: CGRect(x: 0, y: 0, width: width, height: 450), images: try BoostImages(), layers: layers,
                            trust: .app, startsSources: false)
        view.updateNow()
        return view
    }

    private func element(in view: LoomView, where matches: (Element) -> Bool) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, matches($0) { found = $0 } }
        return found
    }

    private func named(_ id: String, in view: LoomView) throws -> Element {
        try XCTUnwrap(element(in: view) { $0.style.id == id }, id)
    }

    private func pixel(_ image: NSBitmapImageRep, x: Int, y: Int) throws -> NSColor {
        try XCTUnwrap(image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
    }

    func testBoostsPaintUprightBoltsAndOneGradientAcrossTheCounterAndTail() throws {
        try LoomView.withSoftwareSnapshot {
            for theme in [LoomTheme.light, .dark] {
                let view = try view(theme: theme, width: 528, boosts: 93, next: 3236)
                let png = try XCTUnwrap(view.snapshotPNG(scale: 2))
                let image = try XCTUnwrap(NSBitmapImageRep(data: png))

                for (name, size, sample) in [
                    ("boostStats:lightning", CGSize(width: 30, height: 30), CGPoint(x: 35, y: 14)),
                    ("boostStats:multiplier", CGSize(width: 8, height: 12), CGPoint(x: 9, y: 4)),
                ] {
                    let icon = try XCTUnwrap(element(in: view) { $0.kind == .image && $0.style.image == name })
                    let rect = view.absoluteFrame(icon)
                    XCTAssertEqual(rect.size, size)
                    let x = Int(rect.minX * 2 + sample.x)
                    let top = try pixel(image, x: x, y: Int(rect.minY * 2 + sample.y))
                    let bottom = try pixel(image, x: x, y: Int(rect.maxY * 2 - sample.y) - 1)
                    XCTAssertGreaterThan(top.greenComponent, 0.9, name)
                    XCTAssertLessThan(bottom.greenComponent, 0.7, name)
                }

                let counter = view.absoluteFrame(try named("boost-counter", in: view))
                let x = Int(counter.midX * 2)
                let body = try pixel(image, x: x, y: Int((counter.minY + 37) * 2))
                let tail = try pixel(image, x: x, y: Int((counter.minY + 45) * 2))
                let outside = try pixel(image, x: x - 32, y: Int((counter.minY + 45) * 2))
                XCTAssertGreaterThan(tail.blueComponent, 0.8)
                XCTAssertEqual(tail.redComponent, body.redComponent, accuracy: 0.02)
                XCTAssertEqual(tail.greenComponent, body.greenComponent, accuracy: 0.02)
                XCTAssertEqual(tail.blueComponent, body.blueComponent, accuracy: 0.02)
                XCTAssertGreaterThan(abs(outside.greenComponent - tail.greenComponent), 0.1)

                let track = view.absoluteFrame(try named("boost-track", in: view))
                let fill = try pixel(image, x: Int((track.minX + 10) * 2), y: Int((track.minY + 7) * 2))
                let remainder = try pixel(image, x: Int(track.midX * 2), y: Int((track.minY + 7) * 2))
                let clippedCorner = try pixel(image, x: Int((track.minX + 1) * 2), y: Int((track.minY + 1) * 2))
                let overview = view.absoluteFrame(try named("overview", in: view))
                let card = try pixel(image, x: Int((overview.minX + 70) * 2), y: Int((overview.minY + 8) * 2))
                let background = try pixel(image, x: Int((track.minX - 4) * 2), y: Int((track.minY + 1) * 2))
                XCTAssertGreaterThan(fill.blueComponent, 0.8)
                XCTAssertLessThan(fill.greenComponent, 0.7)
                XCTAssertEqual(remainder.greenComponent, card.greenComponent, accuracy: 0.01)
                XCTAssertEqual(clippedCorner.greenComponent, background.greenComponent, accuracy: 0.01)
            }
        }
    }

    func testTrackUsesTheThresholdsKeepsBothLabelsAndResizes() throws {
        let view = try view(theme: .light, width: 528, boosts: 93, next: 3236)
        func check(fill expectedFill: CGFloat, labelColor: String, nextColor: String, width: CGFloat, badgeX: CGFloat) throws {
            let track = view.absoluteFrame(try named("boost-track", in: view))
            let counter = view.absoluteFrame(try named("boost-counter", in: view))
            let current = try named("boost-current-level", in: view)
            let next = try named("boost-next-level", in: view)
            XCTAssertEqual(track.width, width)
            XCTAssertEqual(counter.minX - track.minX, badgeX, accuracy: 1)
            XCTAssertEqual(view.absoluteFrame(current).minX - track.minX, 10, accuracy: 1)
            XCTAssertEqual(track.maxX - view.absoluteFrame(next).maxX, 10, accuracy: 1)
            XCTAssertEqual(current.effectiveForeground, .token(labelColor))
            XCTAssertEqual(next.effectiveForeground, .token(nextColor))
            if expectedFill == 0 {
                XCTAssertNil(element(in: view) { $0.style.id == "boost-fill" })
            } else {
                let fill = view.absoluteFrame(try named("boost-fill", in: view))
                XCTAssertEqual(fill.minX, track.minX)
                XCTAssertEqual(fill.width, expectedFill, accuracy: 0.5)
            }
        }
        try check(fill: 488 * 93 / 3236, labelColor: "text", nextColor: "text", width: 488, badgeX: 0)

        view.runtime.set("data", data(boosts: 12, next: 100))
        view.updateNow()
        try check(fill: 58.56, labelColor: "white", nextColor: "text", width: 488, badgeX: 21.56)

        view.setFrameSize(CGSize(width: 360, height: 450))
        view.runtime.set("data", data(boosts: 25, next: 100))
        view.updateNow()
        try check(fill: 80, labelColor: "white", nextColor: "text", width: 320, badgeX: 43)

        view.runtime.set("data", data(boosts: 0, next: 100))
        view.updateNow()
        try check(fill: 0, labelColor: "text", nextColor: "text", width: 320, badgeX: 0)

        view.runtime.set("data", data(boosts: 98, next: 100))
        view.updateNow()
        try check(fill: 313.6, labelColor: "white", nextColor: "white", width: 320, badgeX: 246)

        view.runtime.set("data", data(boosts: 100, next: nil))
        view.updateNow()
        try check(fill: 320, labelColor: "white", nextColor: "white", width: 320, badgeX: 246)
    }

    func testHostedTrackReceivesUnroundedProgressAcrossResizeAndCompletion() throws {
        final class TrackProbe: LoomHostedLayer {
            let layer = CALayer()
            var trackWidth: CGFloat = 0
            var fraction: Double = 0

            func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
                trackWidth = size.width
                fraction = element.style.value
            }
        }
        let probe = TrackProbe()
        let view = try view(theme: .light, width: 380, boosts: 531, next: 3400, layers: { element in
            element.style.image == "boostStats:track:0" ? probe : nil
        })
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        let level = try named("level", in: view)
        func levelIndicators() -> [NSAccessibilityElement] {
            view.accessibilityChildrenThroughScrollAreas().compactMap { $0 as? NSAccessibilityElement }
                .filter { $0.accessibilityRole() == .levelIndicator }
        }
        let indicators = levelIndicators()
        XCTAssertEqual(indicators.count, 1)
        let indicator = try XCTUnwrap(indicators.first)
        XCTAssertEqual(indicator.accessibilityLabel(), "Level 0")
        XCTAssertEqual(indicator.accessibilityValue() as? String, "531 of 3400 boosts to Level 1")
        XCTAssertEqual(indicator.accessibilityFrame().height, view.absoluteFrame(level).height)
        XCTAssertEqual(probe.trackWidth, 340)
        XCTAssertEqual(probe.trackWidth * probe.fraction, 53.1, accuracy: 0.000_001)

        view.runtime.set("screenWidth", .int(420))
        view.frame.size.width = 420
        view.updateNow()
        XCTAssertEqual(probe.trackWidth, 380)
        XCTAssertEqual(probe.fraction, 531.0 / 3400.0, accuracy: 0.000_001)

        view.runtime.set("data", data(boosts: 3400, next: nil))
        view.updateNow()
        XCTAssertEqual(probe.fraction, 1)
        XCTAssertNil(levelIndicators().first?.accessibilityValue())
        let maxChildren = view.accessibilityChildrenThroughScrollAreas().compactMap { $0 as? NSAccessibilityElement }
        for label in ["3400", "Level 1"] {
            XCTAssertTrue(maxChildren.contains {
                $0.accessibilityRole() == .staticText && $0.accessibilityLabel() == label
            })
        }
        XCTAssertEqual(view.absoluteFrame(try named("boost-track", in: view)).height, 30)

        view.runtime.set("isGroup", .bool(true))
        view.updateNow()
        let groupChildren = view.accessibilityChildrenThroughScrollAreas().compactMap { $0 as? NSAccessibilityElement }
        XCTAssertEqual(levelIndicators().count, 1)
        XCTAssertTrue(groupChildren.contains {
            $0.accessibilityRole() == .staticText && $0.accessibilityLabel() == "Boosted groups get more features."
        })
        XCTAssertTrue(groupChildren.contains {
            $0.accessibilityRole() == .button && $0.accessibilityLabel() == "Boost Group"
        })
    }
}

import XCTest
import Foundation
import PlatformServices
#if !LOOM_PORTABLE
import PlatformMac
import WebKit
import ImageIO
import AppKit
#endif
@testable import LockdownMode

final class LockdownModeTests: XCTestCase {
    private func withDefaults(_ test: (UserDefaults) -> Void) {
        let suite = "LockdownModeTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = LockdownMode.defaults
        LockdownMode.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = previous
        }
        test(defaults)
    }

    func testLockdownUsesTheSettingsThatAreSaved() {
        XCTAssertTrue(LockdownMode.defaults === UserDefaults.settings)
    }

    func testRuleDefaultsPreserveExistingRestrictions() {
        let expected: [LockdownMode.Category: LockdownMode.Rule] = [
            .nonContactChats: .ask,
            .bots: .allow,
            .media: .ask,
            .automaticMedia: .never,
            .riskyFiles: .ask,
            .links: .ask,
            .miniApps: .ask,
            .webEmbeds: .allow,
            .webPayments: .never,
            .advancedWebFeatures: .never,
            .rareImageFormats: .never,
            .destructiveActions: .ask,
            .assistant: .ask,
        ]
        XCTAssertEqual(Set(expected.keys), Set(LockdownMode.Category.allCases))
        withDefaults { _ in
            for category in LockdownMode.Category.allCases {
                XCTAssertEqual(category.defaultRule, expected[category])
                XCTAssertEqual(LockdownMode.rule(for: category), expected[category])
                XCTAssertEqual(LockdownMode.effectiveRule(for: category), .allow)
            }
            LockdownMode.isEnabled = true
            for category in LockdownMode.Category.allCases {
                XCTAssertEqual(LockdownMode.effectiveRule(for: category), expected[category])
            }
        }
    }

    func testExtendedDefaultsAndInvalidRulesPreserveBaseBehavior() {
        withDefaults { defaults in
            LockdownMode.isEnabled = true
            for category in LockdownMode.Category.allCases {
                XCTAssertEqual(LockdownMode.effectiveRule(for: category, scope: .extended), .allow, category.rawValue)
                for stored: Any in [category.defaultRule.rawValue, "future-rule", 9, false, ["never"]] {
                    defaults.set(stored, forKey: category.key)
                    var confirmations = 0
                    var blocks = 0
                    var result: Bool?
                    LockdownMode.authorize(category, scope: .extended, confirm: { _ in confirmations += 1 }, blocked: { blocks += 1 }, completion: { result = $0 })
                    XCTAssertEqual(result, true, category.rawValue)
                    XCTAssertEqual(confirmations, 0, category.rawValue)
                    XCTAssertEqual(blocks, 0, category.rawValue)
                }
            }
        }
    }

    func testExtendedRulesEnforceOnlyStrictlyStrongerStoredChoices() {
        withDefaults { _ in
            let strictness: [LockdownMode.Rule: Int] = [.allow: 0, .ask: 1, .never: 2]
            for category in LockdownMode.Category.allCases {
                for rule in category.supportedRules {
                    LockdownMode.setRule(rule, for: category)
                    for enabled in [false, true] {
                        LockdownMode.isEnabled = enabled
                        let expected: LockdownMode.Rule = enabled && strictness[rule]! > strictness[category.defaultRule]! ? rule : .allow
                        XCTAssertEqual(LockdownMode.effectiveRule(for: category, scope: .extended), expected, category.rawValue)
                        var confirmations = 0
                        var blocks = 0
                        var result: Bool?
                        LockdownMode.authorize(category, scope: .extended, confirm: { answer in
                            confirmations += 1
                            answer(true)
                        }, blocked: { blocks += 1 }, completion: { result = $0 })
                        XCTAssertEqual(result, expected != .never, category.rawValue)
                        XCTAssertEqual(confirmations, expected == .ask ? 1 : 0, category.rawValue)
                        XCTAssertEqual(blocks, expected == .never ? 1 : 0, category.rawValue)
                    }
                }
            }
        }
    }

    func testRuleStrictnessIsAllowThenAskThenNever() {
        let rules: [LockdownMode.Rule] = [.allow, .ask, .never]
        for (index, rule) in rules.enumerated() {
            for (otherIndex, other) in rules.enumerated() {
                XCTAssertEqual(rule.isStricter(than: other), index > otherIndex)
            }
        }
    }

    func testExtendedPendingApprovalRechecksCurrentRule() {
        withDefaults { _ in
            LockdownMode.isEnabled = true
            LockdownMode.setRule(.ask, for: .bots)
            var answer: ((Bool) -> Void)?
            var result: Bool?
            LockdownMode.authorize(.bots, scope: .extended, confirm: { answer = $0 }, blocked: { XCTFail() }, completion: { result = $0 })
            XCTAssertNil(result)
            LockdownMode.setRule(.never, for: .bots)
            answer?(true)
            XCTAssertEqual(result, false)
        }
    }

    func testLegacyChatRuleMigratesBothValuesAndPersists() {
        for legacy in [true, false] {
            withDefaults { defaults in
                defaults.set(legacy, forKey: LockdownMode.nonContactKey)
                let expected: LockdownMode.Rule = legacy ? .ask : .allow
                XCTAssertEqual(LockdownMode.rule(for: .nonContactChats), expected)
                XCTAssertEqual(defaults.string(forKey: LockdownMode.Category.nonContactChats.key), expected.rawValue)
                defaults.set(!legacy, forKey: LockdownMode.nonContactKey)
                XCTAssertEqual(LockdownMode.rule(for: .nonContactChats), expected)
            }
        }
    }

    func testEveryCategoryAuthorizationUsesItsEffectiveRule() {
        withDefaults { _ in
            for category in LockdownMode.Category.allCases {
                for rule in category.supportedRules {
                    LockdownMode.setRule(rule, for: category)
                    for enabled in [false, true] {
                        LockdownMode.isEnabled = enabled
                        var confirmations = 0
                        var blocks = 0
                        var result: Bool?
                        LockdownMode.authorize(category, confirm: { reply in
                            confirmations += 1
                            reply(true)
                        }, blocked: {
                            blocks += 1
                        }, completion: { result = $0 })
                        XCTAssertEqual(result, !enabled || rule != .never, category.rawValue)
                        XCTAssertEqual(confirmations, enabled && rule == .ask ? 1 : 0, category.rawValue)
                        XCTAssertEqual(blocks, enabled && rule == .never ? 1 : 0, category.rawValue)
                    }
                }
            }
        }
    }

    func testPendingCategoryApprovalCannotBypassNeverOrCancellation() {
        withDefaults { _ in
            LockdownMode.isEnabled = true
            for category in LockdownMode.Category.allCases where category.supportedRules.contains(.ask) {
                for approved in [false, true] {
                    LockdownMode.setRule(.ask, for: category)
                    var reply: ((Bool) -> Void)?
                    var result: Bool?
                    LockdownMode.authorize(category, confirm: { reply = $0 }, blocked: { XCTFail(category.rawValue) }, completion: { result = $0 })
                    XCTAssertNil(result)
                    if approved { LockdownMode.setRule(.never, for: category) }
                    reply?(approved)
                    XCTAssertEqual(result, false, category.rawValue)
                }
            }
        }
    }

    func testMalformedRulesFallBackToCurrentBehavior() {
        withDefaults { defaults in
            defaults.set(false, forKey: LockdownMode.nonContactKey)
            for category in LockdownMode.Category.allCases {
                for malformed: Any in ["future-rule", 9, false, ["allow"]] {
                    defaults.set(malformed, forKey: category.key)
                    XCTAssertEqual(LockdownMode.rule(for: category), category.defaultRule)
                }
                if !category.supportedRules.contains(.ask) {
                    defaults.set(LockdownMode.Rule.ask.rawValue, forKey: category.key)
                    XCTAssertEqual(LockdownMode.rule(for: category), category.defaultRule)
                }
            }
        }
    }

    func testRulesPersistNotifyAndApplyOnlyWhileEnabled() {
        withDefaults { defaults in
            var notifications = 0
            let token = NotificationCenter.default.addObserver(forName: LockdownMode.changed, object: nil, queue: nil) { _ in
                notifications += 1
            }
            defer { NotificationCenter.default.removeObserver(token) }
            LockdownMode.setRule(.never, for: .bots)
            LockdownMode.setRule(.never, for: .bots)
            XCTAssertEqual(notifications, 1)
            XCTAssertEqual(defaults.string(forKey: LockdownMode.Category.bots.key), "never")
            XCTAssertEqual(LockdownMode.rule(for: .bots), .never)
            XCTAssertEqual(LockdownMode.effectiveRule(for: .bots), .allow)
            LockdownMode.isEnabled = true
            XCTAssertEqual(LockdownMode.effectiveRule(for: .bots), .never)
            LockdownMode.setRule(.allow, for: .nonContactChats)
            XCTAssertTrue(LockdownMode.requiresChatAuthorization(scope: .baseline))
            LockdownMode.setRule(.allow, for: .bots)
            XCTAssertFalse(LockdownMode.requiresChatAuthorization(scope: .baseline))
            LockdownMode.setRule(.never, for: .nonContactChats)
            XCTAssertTrue(LockdownMode.requiresChatAuthorization(scope: .baseline))
            LockdownMode.isEnabled = false
            for category in LockdownMode.Category.allCases {
                XCTAssertEqual(LockdownMode.effectiveRule(for: category), .allow)
            }
        }
    }

    func testUnsupportedRuleCannotWeakenStoredRule() {
        withDefaults { _ in
            LockdownMode.setRule(.ask, for: .webPayments)
            XCTAssertEqual(LockdownMode.rule(for: .webPayments), .never)
            LockdownMode.setRule(.ask, for: .automaticMedia)
            XCTAssertEqual(LockdownMode.rule(for: .automaticMedia), .never)
        }
    }

    func testTogglePersistsAndNotifiesOnce() {
        withDefaults { defaults in
            var received: [Bool] = []
            let token = NotificationCenter.default.addObserver(forName: LockdownMode.changed, object: nil, queue: nil) { note in
                received.append(note.userInfo?["enabled"] as? Bool ?? false)
            }
            defer { NotificationCenter.default.removeObserver(token) }
            XCTAssertFalse(LockdownMode.isEnabled)
            LockdownMode.isEnabled = true
            LockdownMode.isEnabled = true
            XCTAssertTrue(LockdownMode.isEnabled)
            XCTAssertTrue(defaults.bool(forKey: LockdownMode.key))
            LockdownMode.isEnabled = false
            XCTAssertEqual(received, [true, false])
        }
    }

    func testWebPolicyForwardsOnlyRestrictedConfigurations() {
        final class Configuration: PlatformWebViewConfiguration {
            var requests: [Bool] = []
            func enableLockdown(ephemeral: Bool) { requests.append(ephemeral) }
        }
        withDefaults { _ in
            let configuration = Configuration()
            LockdownMode.applyWebLockdown(to: configuration)
            XCTAssertTrue(configuration.requests.isEmpty)
            LockdownMode.isEnabled = true
            LockdownMode.applyWebLockdown(to: configuration)
            LockdownMode.applyWebLockdown(to: configuration, ephemeral: false)
            LockdownMode.setRule(.allow, for: .advancedWebFeatures)
            LockdownMode.applyWebLockdown(to: configuration)
            XCTAssertEqual(configuration.requests, [true, false])
        }
    }

    func testPagesAreBlockedOnlyWhereTheEngineCannotRestrictThem() {
        let previous = Platform.current, webViews = HeadlessWebViews()
        defer { Platform.install(previous) }
        withDefaults { _ in
            for (engine, isEnabled, rule, opens, expected) in [(webViews, true, LockdownMode.Rule.never, false, true), (webViews, false, .never, false, false), (webViews, true, .allow, false, false),
                                                               (webViews, true, .never, true, false), (nil, true, .never, false, false)] as [(HeadlessWebViews?, Bool, LockdownMode.Rule, Bool, Bool)] {
                Platform.install(Platform.headless(webViews: engine))
                (LockdownMode.isEnabled, webViews.opensLockedDownPages) = (isEnabled, opens)
                LockdownMode.setRule(rule, for: .advancedWebFeatures)
                XCTAssertEqual(LockdownMode.blocksWebPages, expected)
            }
        }
    }

    #if !LOOM_PORTABLE
    @available(macOS 13.0, *) func testWebLockdownAppliesOnlyWhenEnabled() {
        withDefaults { _ in
            let off = WKWebViewConfiguration()
            LockdownMode.applyWebLockdown(to: off)
            XCTAssertTrue(off.websiteDataStore.isPersistent)
            LockdownMode.isEnabled = true
            let on = WKWebViewConfiguration()
            LockdownMode.applyWebLockdown(to: on)
            XCTAssertFalse(on.websiteDataStore.isPersistent)
            XCTAssertTrue(on.defaultWebpagePreferences.isLockdownModeEnabled)
            let keep = WKWebViewConfiguration()
            LockdownMode.applyWebLockdown(to: keep, ephemeral: false)
            XCTAssertTrue(keep.websiteDataStore.isPersistent)
            XCTAssertTrue(keep.defaultWebpagePreferences.isLockdownModeEnabled)
            LockdownMode.setRule(.allow, for: .advancedWebFeatures)
            let allowed = WKWebViewConfiguration()
            LockdownMode.applyWebLockdown(to: allowed)
            XCTAssertTrue(allowed.websiteDataStore.isPersistent)
            XCTAssertFalse(allowed.defaultWebpagePreferences.isLockdownModeEnabled)
        }
    }

    func testWebViewsShareAProcessPoolThatOutlivesThem() {
        let pools = autoreleasepool { () -> [ObjectIdentifier] in
            let page = WKWebView(frame: .zero, configuration: .sharingAppLifetimeProcessPool())
            let privatePage = WKWebViewConfiguration.sharingAppLifetimeProcessPool()
            privatePage.websiteDataStore = .nonPersistent()
            return [page.configuration, privatePage].map { ObjectIdentifier($0.processPool) }
        }
        let later = WKWebViewConfiguration.sharingAppLifetimeProcessPool()
        XCTAssertEqual(Set(pools), [ObjectIdentifier(later.processPool)])
        XCTAssertTrue(later.websiteDataStore.isPersistent)
    }

    func testImageAllowlistRejectsBMPButDecodesPNG() throws {
        guard #available(macOS 14.2, *) else {
            throw XCTSkip("needs macOS 14.2")
        }
        let previous = Platform.current
        MacPlatform.install()
        defer { Platform.install(previous) }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = rep.representation(using: .png, properties: [:])!
        let bmp = rep.representation(using: .bmp, properties: [:])!
        withDefaults { _ in
            XCTAssertFalse(LockdownMode.restrictImageFormats())
            LockdownMode.setRule(.allow, for: .rareImageFormats)
            LockdownMode.isEnabled = true
            XCTAssertFalse(LockdownMode.restrictImageFormats())
            LockdownMode.setRule(.never, for: .rareImageFormats)
            XCTAssertTrue(LockdownMode.restrictImageFormats())
            let decodedPNG = CGImageSourceCreateWithData(png as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            let decodedBMP = CGImageSourceCreateWithData(bmp as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            XCTAssertNotNil(decodedPNG)
            XCTAssertNil(decodedBMP)
            LockdownMode.setRule(.allow, for: .rareImageFormats)
            XCTAssertTrue(LockdownMode.restrictImageFormats())
        }
    }
    #else
    func testImageFormatsAreRestrictedWithoutAPictureDecoderInTheApp() {
        withDefaults { _ in
            XCTAssertFalse(LockdownMode.restrictImageFormats())
            LockdownMode.setRule(.allow, for: .rareImageFormats)
            LockdownMode.isEnabled = true
            XCTAssertFalse(LockdownMode.restrictImageFormats())
            LockdownMode.setRule(.never, for: .rareImageFormats)
            XCTAssertTrue(LockdownMode.restrictImageFormats())
        }
    }
    #endif
}

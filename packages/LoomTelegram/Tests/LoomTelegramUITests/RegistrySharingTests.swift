import Darwin
import XCTest
import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class RegistrySharingTests: XCTestCase {
    private func rebuilt() -> LoomLibraries {
        let l = LoomLibraries(LoomTelegramLibraries.declarations + [LoomTelegramLibraries.payments])
        l.declare(LoomTelegramLibraries.paidPrice)
        l.declare(LoomTelegramLibraries.storyViewers)
        l.declare(LoomTelegramLibraries.monetization)
        l.declare(LoomTelegramLibraries.folderSharing)
        l.declare(LoomTelegramLibraries.StarAuctionPreview)
        l.declare(LoomTelegramLibraries.peerCallVideo)
        return LoomLibraries.standard.merged(with: l)
    }

    func testRegistryDeclaresEveryLibraryOfAFreshBuild() {
        let registry = LoomTelegramLibraries.registry()
        let fresh = rebuilt()
        XCTAssertEqual(registry.libraries, fresh.libraries)
        XCTAssertEqual(registry.unimplemented, fresh.unimplemented)
        for library in fresh.libraries.values {
            for f in library.functions {
                XCTAssertEqual(registry.function(f.name, kind: f.kind), f, f.name)
            }
        }
        XCTAssertNotNil(registry.function("storyMedia.openStory"))
        XCTAssertNotNil(registry.function("format.bytes"))
        XCTAssertEqual(registry.callPure("format.duration", [.double(65)]), .string("1:05"))
    }

    func testImplementationsStayInTheirOwnRegistry() {
        let a = LoomTelegramLibraries.registry()
        let b = LoomTelegramLibraries.registry()
        var calls = 0
        a.implementAction("storyMedia.openStory") { _, _ in calls += 1 }
        a.implementSource("storyMedia.grid") { _, _, update in
            update(.string("a"))
            return {}
        }
        XCTAssertFalse(a.unimplemented.contains("storyMedia.openStory"))
        XCTAssertFalse(a.unimplemented.contains("storyMedia.grid"))
        XCTAssertTrue(b.unimplemented.contains("storyMedia.openStory"))
        XCTAssertTrue(b.unimplemented.contains("storyMedia.grid"))
        XCTAssertTrue(LoomTelegramLibraries.registry().unimplemented.contains("storyMedia.openStory"))
        XCTAssertEqual(calls, 0)
    }

    func testADeclarationOnOneRegistryDoesNotReachAnother() {
        let a = LoomTelegramLibraries.registry()
        let b = LoomTelegramLibraries.registry()
        a.declare(LoomLibrary(name: "registrySharingProbe", summary: "Test only.", functions: [LoomFunction("ping", kind: .action, summary: "Test only.")]))
        XCTAssertNotNil(a.function("registrySharingProbe.ping"))
        XCTAssertNil(b.function("registrySharingProbe.ping"))
        XCTAssertNil(LoomTelegramLibraries.registry().function("registrySharingProbe.ping"))
        XCTAssertEqual(b.libraries, rebuilt().libraries)
    }

    private final class Probe {
        let value: Value
        var taps = 0
        var starts = 0

        init(_ name: String) {
            value = .string(name)
        }
    }

    private func probeLibrary(_ name: String, access: LoomAccess = .public) -> LoomLibrary {
        LoomLibrary(name: name, summary: "Registry fixture", functions: [
            LoomFunction("value", access: access, summary: "Reads the probe value"),
            LoomFunction("tap", kind: .action, access: access, summary: "Records a tap"),
            LoomFunction("feed", kind: .source, access: access, summary: "Publishes the probe value"),
        ])
    }

    private func install(_ probe: Probe, in registry: LoomLibraries, library: String = "probe") {
        registry.implement("\(library).value") { _ in probe.value }
        registry.implementAction("\(library).tap") { _, call in
            probe.taps += 1
            call.send("tap", [probe.value])
        }
        registry.implementSource("\(library).feed") { _, _, update in
            probe.starts += 1
            update(probe.value)
            return {}
        }
    }

    private func assertImplementations(_ expected: Value?, in registry: LoomLibraries, library: String = "probe", file: StaticString = #filePath, line: UInt = #line) {
        let name = "\(library).value"
        let document = Document(functions: [name, "\(library).tap", "\(library).feed"])
        let resolved = registry.resolve(document, trust: .app)
        var tapped: Value?
        let tap = LoomCall { _, values in tapped = values.first }
        var fed: Value?
        resolved.actions[1]?([], tap)
        if let source = resolved.sources[2] {
            let cancel = source([], tap) { fed = $0 }
            cancel()
        }
        XCTAssertEqual(tapped, expected, file: file, line: line)
        XCTAssertEqual(fed, expected, file: file, line: line)
        XCTAssertEqual(resolved.pure[0]?([]), expected, file: file, line: line)
        XCTAssertEqual(registry.callPure(name, []), expected ?? .null, file: file, line: line)
        for function in document.functions {
            XCTAssertEqual(registry.unimplemented.contains(function), expected == nil, file: file, line: line)
        }
    }

    func testMergedRegistriesKeepEachScreensClosures() {
        let probe = probeLibrary("probe")
        let big = probeLibrary("big")
        let base = LoomLibraries([big, probe])
        let first = LoomLibraries([probe])
        let second = LoomLibraries([probe])
        let baseProbe = Probe("base")
        let firstProbe = Probe("first")
        let secondProbe = Probe("second")
        install(baseProbe, in: base, library: "big")
        install(firstProbe, in: first)
        install(secondProbe, in: second)

        let firstMerge = base.merged(with: first)
        let secondMerge = base.merged(with: second)
        assertImplementations(firstProbe.value, in: firstMerge)
        XCTAssertEqual(firstProbe.taps, 1)
        XCTAssertEqual(firstProbe.starts, 1)
        XCTAssertEqual(secondProbe.taps, 0)
        XCTAssertEqual(secondProbe.starts, 0)
        assertImplementations(secondProbe.value, in: secondMerge)
        XCTAssertEqual(firstProbe.taps, 1)
        XCTAssertEqual(firstProbe.starts, 1)
        XCTAssertEqual(secondProbe.taps, 1)
        XCTAssertEqual(secondProbe.starts, 1)
        assertImplementations(baseProbe.value, in: firstMerge, library: "big")
        assertImplementations(baseProbe.value, in: secondMerge, library: "big")
        XCTAssertEqual(baseProbe.taps, 2)
        XCTAssertEqual(baseProbe.starts, 2)
        assertImplementations(nil, in: base)
    }

    func testMergedRegistryPrecedenceAndLinkValue() {
        let probe = probeLibrary("probe")
        let base = LoomLibraries([probe, probeLibrary("baseOnly")])
        let screen = LoomLibraries([probe])
        install(Probe("base"), in: base)
        install(Probe("base only"), in: base, library: "baseOnly")
        install(Probe("screen"), in: screen)
        base.linkValue = { _ in "base" }
        screen.linkValue = { _ in "screen" }

        let merged = base.merged(with: screen)
        assertImplementations(.string("screen"), in: merged)
        assertImplementations(.string("base only"), in: merged, library: "baseOnly")
        XCTAssertEqual(merged.linkValue?("link") as? String, "screen")
        screen.linkValue = nil
        XCTAssertEqual(merged.linkValue?("link") as? String, "screen")
        XCTAssertEqual(base.merged(with: screen).linkValue?("link") as? String, "base")
    }

    func testMergedRegistrySnapshotsTheScreenAndIsolatesTheBase() {
        let probe = probeLibrary("probe")
        let base = LoomLibraries([probe, probeLibrary("big"), probeLibrary("missing")])
        let screen = LoomLibraries([probe])
        install(Probe("original base"), in: base, library: "big")
        install(Probe("original screen"), in: screen)

        let merged = base.merged(with: screen)
        install(Probe("new base"), in: base, library: "big")
        install(Probe("new base entry"), in: base, library: "missing")
        install(Probe("new screen"), in: screen)
        assertImplementations(.string("original base"), in: merged, library: "big")
        assertImplementations(.string("original screen"), in: merged)
        assertImplementations(nil, in: merged, library: "missing")

        install(Probe("merge base override"), in: merged, library: "big")
        install(Probe("merge screen override"), in: merged)
        assertImplementations(.string("merge base override"), in: merged, library: "big")
        assertImplementations(.string("merge screen override"), in: merged)
        assertImplementations(.string("new base"), in: base, library: "big")
        assertImplementations(.string("new screen"), in: screen)
        assertImplementations(nil, in: base)
    }

    func testNestedMergesAndMergeWithSelfUseEffectiveImplementations() {
        let declarations = ["baseOnly", "screenOnly", "baseConflict", "screenConflict", "otherOnly"].map { probeLibrary($0) }
        let base = LoomLibraries(declarations)
        let screen = LoomLibraries(declarations)
        let other = LoomLibraries(declarations)
        install(Probe("base"), in: base, library: "baseOnly")
        install(Probe("base conflict"), in: base, library: "baseConflict")
        install(Probe("screen"), in: screen, library: "screenOnly")
        install(Probe("screen conflict"), in: screen, library: "screenConflict")
        install(Probe("other"), in: other, library: "otherOnly")
        install(Probe("other base conflict"), in: other, library: "baseConflict")
        install(Probe("other screen conflict"), in: other, library: "screenConflict")

        let overlay = base.merged(with: screen)
        let leftOverlay = overlay.merged(with: other)
        let rightOverlay = other.merged(with: overlay)
        let bothOverlays = overlay.merged(with: other.merged(with: LoomLibraries()))
        for merged in [leftOverlay, rightOverlay, bothOverlays] {
            assertImplementations(.string("base"), in: merged, library: "baseOnly")
            assertImplementations(.string("screen"), in: merged, library: "screenOnly")
            assertImplementations(.string("other"), in: merged, library: "otherOnly")
        }
        for merged in [leftOverlay, bothOverlays] {
            assertImplementations(.string("other base conflict"), in: merged, library: "baseConflict")
            assertImplementations(.string("other screen conflict"), in: merged, library: "screenConflict")
        }
        assertImplementations(.string("base conflict"), in: rightOverlay, library: "baseConflict")
        assertImplementations(.string("screen conflict"), in: rightOverlay, library: "screenConflict")

        let selfMerge = overlay.merged(with: overlay)
        install(Probe("mutated overlay"), in: overlay, library: "screenOnly")
        assertImplementations(.string("base"), in: selfMerge, library: "baseOnly")
        assertImplementations(.string("screen"), in: selfMerge, library: "screenOnly")
        assertImplementations(.string("base conflict"), in: selfMerge, library: "baseConflict")
        assertImplementations(.string("screen conflict"), in: selfMerge, library: "screenConflict")
        assertImplementations(nil, in: selfMerge, library: "otherOnly")
    }

    func testMergedRegistryReleasesTheScreenLibrary() {
        let probe = probeLibrary("probe")
        let base = LoomLibraries([probe, probeLibrary("baseOnly")])
        install(Probe("base"), in: base, library: "baseOnly")
        weak var releasedScreen: LoomLibraries?
        weak var releasedMerge: LoomLibraries?
        weak var releasedProbe: Probe?
        autoreleasepool {
            let screen = LoomLibraries([probe])
            let token = Probe("screen")
            install(token, in: screen)
            let merged = base.merged(with: screen)
            releasedScreen = screen
            releasedMerge = merged
            releasedProbe = token
        }
        XCTAssertNil(releasedScreen)
        XCTAssertNil(releasedMerge)
        XCTAssertNil(releasedProbe)
        assertImplementations(.string("base"), in: base, library: "baseOnly")
    }

    func testLiveMergeKeepsOnlySelectedClosuresAfterInputsAreReleased() throws {
        let probe = probeLibrary("probe")
        let inherited = probeLibrary("inherited")
        weak var releasedBase: LoomLibraries?
        weak var releasedScreen: LoomLibraries?
        weak var replacedProbe: Probe?
        weak var replacedLink: Probe?
        weak var inheritedProbe: Probe?
        weak var screenProbe: Probe?
        weak var screenLink: Probe?
        var merged: LoomLibraries? = autoreleasepool {
            let base = LoomLibraries([probe, inherited])
            let screen = LoomLibraries([probe])
            let oldProbe = Probe("overridden")
            let oldLink = Probe("overridden link")
            let inheritedToken = Probe("inherited")
            let screenToken = Probe("screen")
            let screenLinkToken = Probe("screen link")
            base.implement("probe.value") { _ in oldProbe.value }
            install(inheritedToken, in: base, library: "inherited")
            install(screenToken, in: screen)
            base.linkValue = { _ in oldLink.value }
            screen.linkValue = { _ in screenLinkToken.value }
            releasedBase = base
            releasedScreen = screen
            replacedProbe = oldProbe
            replacedLink = oldLink
            inheritedProbe = inheritedToken
            screenProbe = screenToken
            screenLink = screenLinkToken
            return base.merged(with: screen)
        }
        XCTAssertNil(releasedBase)
        XCTAssertNil(releasedScreen)
        XCTAssertNil(replacedProbe)
        XCTAssertNil(replacedLink)
        XCTAssertNotNil(inheritedProbe)
        XCTAssertNotNil(screenProbe)
        XCTAssertNotNil(screenLink)
        try autoreleasepool {
            let registry = try XCTUnwrap(merged)
            assertImplementations(.string("inherited"), in: registry, library: "inherited")
            assertImplementations(.string("screen"), in: registry)
            XCTAssertEqual(registry.linkValue?("link") as? Value, .string("screen link"))
        }
        merged = nil
        XCTAssertNil(inheritedProbe)
        XCTAssertNil(screenProbe)
        XCTAssertNil(screenLink)
    }

    func testWritingAnInheritedImplementationReleasesItsOldCapture() {
        let library = probeLibrary("probe")
        weak var replaced: Probe?
        let merged = autoreleasepool {
            let token = Probe("inherited")
            replaced = token
            let base = LoomLibraries([library])
            install(token, in: base)
            return base.merged(with: LoomLibraries())
        }
        XCTAssertNotNil(replaced)
        install(Probe("replacement"), in: merged)
        XCTAssertNil(replaced)
        assertImplementations(.string("replacement"), in: merged)
    }

    func testMergedRegistryRuntimeDispatch() throws {
        let probe = probeLibrary("probe")
        let base = LoomLibraries([probe, probeLibrary("big")])
        let first = LoomLibraries([probe])
        let second = LoomLibraries([probe])
        let firstProbe = Probe("first")
        let secondProbe = Probe("second")
        let baseProbe = Probe("base")
        install(baseProbe, in: base, library: "big")
        install(firstProbe, in: first)
        install(secondProbe, in: second)
        let firstMerge = base.merged(with: first)
        let secondMerge = base.merged(with: second)
        let document = try LoomCompiler.compile("""
            import probe
            import big
            state feed = "" from probe.feed()
            on tap() {
                probe.tap()
                big.tap()
            }
            Text(probe.value())
            """, libraries: firstMerge)
        let firstRuntime = LoomRuntime(document: document, libraries: firstMerge)
        let secondRuntime = LoomRuntime(document: document, libraries: secondMerge)
        firstRuntime.activateSources()
        secondRuntime.activateSources()
        XCTAssertEqual(firstRuntime.root.style.text, "first")
        XCTAssertEqual(secondRuntime.root.style.text, "second")
        XCTAssertEqual(firstRuntime.value(of: "feed"), firstProbe.value)
        XCTAssertEqual(secondRuntime.value(of: "feed"), secondProbe.value)
        XCTAssertEqual(firstProbe.starts, 1)
        XCTAssertEqual(secondProbe.starts, 1)
        XCTAssertTrue(firstRuntime.handle("tap"))
        XCTAssertEqual(firstProbe.taps, 1)
        XCTAssertEqual(secondProbe.taps, 0)
        XCTAssertTrue(secondRuntime.handle("tap"))
        XCTAssertEqual(firstProbe.taps, 1)
        XCTAssertEqual(secondProbe.taps, 1)
        XCTAssertEqual(baseProbe.taps, 2)
    }

    func testMergedRegistryResolutionPerformance() {
        let inherited = probeLibrary("inherited")
        let overridden = probeLibrary("overridden", access: .app)
        let screenOnly = probeLibrary("screenOnly")
        let base = LoomLibraries([inherited, overridden, screenOnly])
        let screen = LoomLibraries([overridden, screenOnly])
        install(Probe("inherited"), in: base, library: "inherited")
        base.implement("overridden.value") { _ in .string("base") }
        install(Probe("screen"), in: screen, library: "overridden")
        install(Probe("screen only"), in: screen, library: "screenOnly")
        let merged = base.merged(with: screen)
        let document = Document(functions: [inherited, overridden, screenOnly].flatMap { $0.functions.map(\.name) })
        let allowed = merged.resolve(document, trust: .app)
        XCTAssertEqual(allowed.pure[0]?([]), .string("inherited"))
        XCTAssertEqual(allowed.pure[3]?([]), .string("screen"))
        XCTAssertEqual(allowed.pure[6]?([]), .string("screen only"))
        XCTAssertNotNil(allowed.actions[4])
        XCTAssertNotNil(allowed.sources[5])
        XCTAssertNil(merged.violation(document, trust: .app))
        let restricted = merged.resolve(document, trust: .untrusted)
        XCTAssertNil(restricted.pure[3])
        XCTAssertNil(restricted.actions[4])
        XCTAssertNil(restricted.sources[5])
        XCTAssertNotNil(restricted.actions[1])
        XCTAssertNotNil(restricted.sources[8])
        XCTAssertNotNil(merged.violation(document, trust: .untrusted))

        measure {
            for _ in 0..<2_000 {
                withExtendedLifetime(merged.resolve(document, trust: .app)) {}
                withExtendedLifetime(merged.resolve(document, trust: .untrusted)) {}
            }
        }
    }

    func testMergedRegistryDoesNotCopyTheBaseTables() {
        let probe = probeLibrary("probe")
        let actions = (0..<400).map { LoomFunction("tap\($0)", kind: .action, summary: "Base action") }
        let pure = (0..<200).map { LoomFunction("value\($0)", summary: "Base value") }
        let sources = (0..<100).map { LoomFunction("feed\($0)", kind: .source, summary: "Base source") }
        let big = LoomLibrary(name: "big", summary: "Large base registry", functions: actions + pure + sources)
        let base = LoomLibraries([big, probe])
        for function in big.functions {
            switch function.kind {
            case .action: base.implementAction(function.name) { _, _ in }
            case .pure: base.implement(function.name) { _ in .null }
            case .source: base.implementSource(function.name) { _, _, _ in {} }
            case .async: base.implementAsync(function.name) { _, _ in }
            }
        }
        let screen = LoomLibraries([probe])
        install(Probe("screen"), in: screen)

        let count = 200
        func sample(_ make: () -> LoomLibraries) -> (bytes: Int, blocks: Int) {
            autoreleasepool {
                var results: [LoomLibraries] = []
                results.reserveCapacity(count)
                var before = malloc_statistics_t()
                var after = malloc_statistics_t()
                malloc_zone_statistics(nil, &before)
                for _ in 0..<count { results.append(make()) }
                withExtendedLifetime(results) { malloc_zone_statistics(nil, &after) }
                return ((Int(after.size_in_use) - Int(before.size_in_use)) / count,
                        (Int(after.blocks_in_use) - Int(before.blocks_in_use)) / count)
            }
        }
        func shared() -> LoomLibraries { base.merged(with: screen) }
        func copied() -> LoomLibraries { base.merged(with: base.merged(with: screen)) }

        _ = sample(shared)
        _ = sample(copied)
        let measured = sample(shared)
        let control = sample(copied)
        print("Registry merge: \(measured.bytes) bytes, \(measured.blocks) blocks per merge")
        print("Copying control: \(control.bytes) bytes, \(control.blocks) blocks per merge")
        XCTAssertLessThan(measured.bytes, 1_024)
        XCTAssertLessThan(measured.blocks, 4)
        XCTAssertGreaterThanOrEqual(control.bytes, 16 * 1_024)
    }
}

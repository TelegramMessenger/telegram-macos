import XCTest
import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class RegistrySharingTests: XCTestCase {
    private func rebuilt() -> LoomLibraries {
        let l = LoomLibraries(LoomTelegramLibraries.declarations)
        l.declare(LoomTelegramLibraries.library("monetization"))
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
        XCTAssertNotNil(registry.function("stories.mediaLoadMore"))
        XCTAssertNotNil(registry.function("format.bytes"))
        XCTAssertEqual(registry.callPure("format.duration", [.double(65)]), .string("1:05"))
    }

    func testImplementationsStayInTheirOwnRegistry() {
        let a = LoomTelegramLibraries.registry()
        let b = LoomTelegramLibraries.registry()
        var calls = 0
        a.implementAction("stories.mediaLoadMore") { _, _ in calls += 1 }
        a.implementSource("stories.mediaGrid") { _, _, update in
            update(.string("a"))
            return {}
        }
        XCTAssertFalse(a.unimplemented.contains("stories.mediaLoadMore"))
        XCTAssertFalse(a.unimplemented.contains("stories.mediaGrid"))
        XCTAssertTrue(b.unimplemented.contains("stories.mediaLoadMore"))
        XCTAssertTrue(b.unimplemented.contains("stories.mediaGrid"))
        XCTAssertTrue(LoomTelegramLibraries.registry().unimplemented.contains("stories.mediaLoadMore"))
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

    final class Probe {
        let value: Value
        var taps = 0
        var starts = 0

        init(_ name: String) {
            value = .string(name)
        }
    }

    func probeLibrary(_ name: String, access: LoomAccess = .public) -> LoomLibrary {
        LoomLibrary(name: name, summary: "Registry fixture", functions: [
            LoomFunction("value", access: access, summary: "Reads the probe value"),
            LoomFunction("tap", kind: .action, access: access, summary: "Records a tap"),
            LoomFunction("feed", kind: .source, access: access, summary: "Publishes the probe value"),
        ])
    }

    func install(_ probe: Probe, in registry: LoomLibraries, library: String = "probe") {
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

    private func page(_ libraries: String...) throws -> Document {
        let calls = libraries.map { "import \($0)\nstate \($0)Feed = \"\" from \($0).feed()\non \($0)Tap() { \($0).tap() }\n" }.joined()
        let texts = libraries.map { "Text(\($0).value())" }.joined(separator: " ")
        return try LoomCompiler.compile(calls + "VStack { \(texts) }", libraries: LoomLibraries(libraries.map { probeLibrary($0) }))
    }

    private func index(_ name: String, in document: Document) -> Int { document.functions.firstIndex(of: name)! }

    private func assertImplementations(_ expected: Value?, in registry: LoomLibraries, library: String = "probe", file: StaticString = #filePath, line: UInt = #line) {
        let name = "\(library).value"
        guard let document = try? page(library) else { return XCTFail("no page", file: file, line: line) }
        let resolved = registry.resolve(document, trust: .app)
        var tapped: Value?
        let tap = LoomCall { _, values in tapped = values.first }
        var fed: Value?
        resolved.actions[index("\(library).tap", in: document)]?([], tap)
        if let source = resolved.sources[index("\(library).feed", in: document)] {
            let cancel = source([], tap) { fed = $0 }
            cancel()
        }
        XCTAssertEqual(tapped, expected, file: file, line: line)
        XCTAssertEqual(fed, expected, file: file, line: line)
        XCTAssertEqual(resolved.pure[index(name, in: document)]?([]), expected, file: file, line: line)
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
        let firstRuntime = LoomRustSession(document: document, libraries: firstMerge)
        let secondRuntime = LoomRustSession(document: document, libraries: secondMerge)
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

    func testMergedRegistryResolutionTrustRestrictions() throws {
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
        let document = try page("inherited", "overridden", "screenOnly")
        let at = { self.index($0, in: document) }
        let allowed = merged.resolve(document, trust: .app)
        XCTAssertEqual(allowed.pure[at("inherited.value")]?([]), .string("inherited"))
        XCTAssertEqual(allowed.pure[at("overridden.value")]?([]), .string("screen"))
        XCTAssertEqual(allowed.pure[at("screenOnly.value")]?([]), .string("screen only"))
        XCTAssertNotNil(allowed.actions[at("overridden.tap")])
        XCTAssertNotNil(allowed.sources[at("overridden.feed")])
        XCTAssertNil(merged.violation(document, trust: .app))
        let restricted = merged.resolve(document, trust: .untrusted)
        XCTAssertNil(restricted.pure[at("overridden.value")])
        XCTAssertNil(restricted.actions[at("overridden.tap")])
        XCTAssertNil(restricted.sources[at("overridden.feed")])
        XCTAssertNotNil(restricted.actions[at("inherited.tap")])
        XCTAssertNotNil(restricted.sources[at("screenOnly.feed")])
        XCTAssertNotNil(merged.violation(document, trust: .untrusted))
    }
}

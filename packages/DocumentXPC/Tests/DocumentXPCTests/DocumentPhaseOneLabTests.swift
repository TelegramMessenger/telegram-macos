import XCTest

final class DocumentPhaseOneLabTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func evaluate(_ modification: String = "") throws -> [String: Any] {
        let script = """
        import importlib.util, json
        spec = importlib.util.spec_from_file_location('budget', 'tools/tests/docs-lab/budget.py')
        budget = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(budget)
        names = ['received-pdf-preview', 'received-pdf-portrait-preview', 'secret-chat-scaled-pdf-photo', 'vision-text-qr', 'vision-text-qr-6k']
        report = {'baseline_revision':'8c4109ea0','sandbox_verified':True,'recovery_verified':True,'cases':[{'name':name,'baseline_ns':[100]*30,'isolated_ns':[109]*30,'cold_baseline_ns':100,'cold_isolated_ns':109,'prewarm_verified':True,'first_after_prewarm_baseline_ns':100,'first_after_prewarm_isolated_ns':109,'parity':True} for name in names]}
        \(modification)
        print(json.dumps(budget.evaluate(report)))
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-c", script]
        process.currentDirectoryURL = root
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    }

    func testSliceAloneSatisfiesRequiredWorkloads() throws {
        XCTAssertEqual(try evaluate()["failures"] as? [String], [])
    }

    func testDeferredTimingAndParityAreInformational() throws {
        let result = try evaluate("report['cases'].append({'name':'rtf-import','baseline_ns':[100]*30,'isolated_ns':[600]*30,'cold_baseline_ns':100,'cold_isolated_ns':10000,'parity':False})")
        XCTAssertEqual(result["failures"] as? [String], [])
        let comparisons = try XCTUnwrap(result["comparisons"] as? [[String: Any]])
        XCTAssertTrue(comparisons.contains { $0["case"] as? String == "rtf-import" && $0["gated"] as? Bool == false })
    }

    func testSliceFirstAfterPrewarmMedianAndTailKeepStrictBudget() throws {
        for modification in ["report['cases'][0]['first_after_prewarm_isolated_ns']=111", "report['cases'][0]['isolated_ns']=[111]*30", "report['cases'][0]['isolated_ns'][-3:]=[200]*3"] {
            XCTAssertFalse(try XCTUnwrap(evaluate(modification)["failures"] as? [String]).isEmpty)
        }
    }

    func testRawColdTimingDoesNotReplaceFirstAfterPrewarmGate() throws {
        let result = try evaluate("report['cases'][0]['cold_isolated_ns']=100000")
        XCTAssertEqual(result["failures"] as? [String], [])
        let failed = try evaluate("del report['cases'][0]['first_after_prewarm_isolated_ns']")
        XCTAssertFalse(try XCTUnwrap(failed["failures"] as? [String]).isEmpty)
    }

    func testMissingOrFailedWarmupCannotPassAcceptance() throws {
        for modification in ["report['cases'][0]['prewarm_verified']=False", "del report['cases'][0]['prewarm_verified']"] {
            XCTAssertFalse(try XCTUnwrap(evaluate(modification)["failures"] as? [String]).isEmpty)
        }
    }

    func testReceivedPreviewPixelMismatchFails() throws {
        let result = try evaluate("report['cases'][0]['parity']=False")
        XCTAssertTrue(try XCTUnwrap(result["failures"] as? [String]).contains("received-pdf-preview: output parity failed"))
    }

    func testDeferredStageFailureCannotFailAcceptance() throws {
        let runner = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/signed-run.sh"))
        XCTAssertTrue(runner.contains("if [ \"$lab_budget_status\" -ne 0 ]; then"))
        XCTAssertFalse(runner.contains("if [ \"$lab_stages_status\" -ne 0 ] ||"))
    }
    func testLabPinsDeferredSourcesAndExtractsReceivedBetaPreview() throws {
        let preparation = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/prepare.py"))
        XCTAssertTrue(preparation.contains("DEFERRED_REVISION = \"ec3719164\""))
        XCTAssertTrue(preparation.contains("func originalReceivedPDFPreview("))
        XCTAssertTrue(preparation.contains("deferred_source_revision"))
        let host = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLab/main.swift"))
        XCTAssertTrue(host.contains("originalReceivedPDFPreview(data)"))
        XCTAssertTrue(host.contains("received-pdf-portrait-preview"))
    }

    func testRecoveryUsesReceivedPDFAndDoesNotRequireDeferredParsers() throws {
        let host = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLab/main.swift"))
        let start = try XCTUnwrap(host.range(of: "func verifyRecovery("))
        let end = try XCTUnwrap(host.range(of: "@available(macOS 10.15, *)", range: start.upperBound..<host.endIndex))
        let recovery = String(host[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(recovery.contains("recovered: DocumentPDFPage?"))
        XCTAssertTrue(recovery.contains("renderReceivedPDFPreview(data: pdf"))
        XCTAssertFalse(recovery.contains("fastClient.importText"))
        XCTAssertFalse(recovery.contains("fastClient.parseContact"))
    }

    func testDeferredRuntimeFailureIsRecordedWhileSliceFailurePropagates() throws {
        let host = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLab/main.swift"))
        let measureStart = try XCTUnwrap(host.range(of: "func measure<"))
        let measureEnd = try XCTUnwrap(host.range(of: "func signature(", range: measureStart.upperBound..<host.endIndex))
        let benchmarkStart = try XCTUnwrap(host.range(of: "func benchmark<"))
        let benchmarkEnd = try XCTUnwrap(host.range(of: "func verifySandbox(", range: benchmarkStart.upperBound..<host.endIndex))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("main.swift")
        let program = "import Foundation\n" + host[measureStart.lowerBound..<measureEnd.lowerBound] + host[benchmarkStart.lowerBound..<benchmarkEnd.lowerBound] + """
        struct ProbeError: Error {}
        runInformational { throw ProbeError() }
        let deferred = try benchmark(name: "rtf-import", baseline: { () throws -> Int in throw ProbeError() }, isolated: { 1 }, equivalent: ==)
        precondition(deferred["error"] is String)
        do {
            _ = try benchmark(name: "received-pdf-preview", baseline: { () throws -> Int in throw ProbeError() }, isolated: { 1 }, equivalent: ==)
            preconditionFailure("slice error was suppressed")
        } catch {}
        """
        try program.write(to: source, atomically: true, encoding: .utf8)
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", source.path, "-o", directory.appendingPathComponent("probe").path, "-module-cache-path", directory.appendingPathComponent("module-cache").path]
        try compiler.run()
        compiler.waitUntilExit()
        XCTAssertEqual(compiler.terminationStatus, 0)
        let probe = Process()
        probe.executableURL = directory.appendingPathComponent("probe")
        probe.standardError = Pipe()
        try probe.run()
        probe.waitUntilExit()
        XCTAssertEqual(probe.terminationStatus, 0)
    }

    func testRequiredMeasurementsPrecedeDeferredSetup() throws {
        let host = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLab/main.swift"))
        let start = try XCTUnwrap(host.range(of: "func run(output:"))
        let run = String(host[start.lowerBound...])
        let deferred = try XCTUnwrap(run.range(of: "runInformational {"))
        for operation in ["received-pdf-preview", "secret-chat-scaled-pdf-photo", "benchmark(name: \"vision-text-qr\"", "benchmark(name: \"vision-text-qr-6k\""] {
            XCTAssertLessThan(try XCTUnwrap(run.range(of: operation)).lowerBound, deferred.lowerBound)
        }
        XCTAssertLessThan(deferred.lowerBound, try XCTUnwrap(run.range(of: "pdf-thumbnail")).lowerBound)
    }

    func testDeferredSetupErrorsAndClientAreSeparateInMetrics() throws {
        let host = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLab/main.swift"))
        XCTAssertTrue(host.contains("let informationalError = runInformational {"))
        XCTAssertTrue(host.contains("\"informational_error\": informationalError"))
        XCTAssertTrue(host.contains("deferred-poison.json"))
        let runner = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/signed-run.sh"))
        XCTAssertTrue(runner.contains("for lab_journal in poison.json recovery-poison.json fast-poison.json deferred-poison.json;"))
    }

    func testVisionMeasurementsIncludeProductionProgressSubscription() throws {
        let preparation = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/prepare.py"))
        XCTAssertTrue(preparation.contains("request.progressHandler = { _, _, _ in }"))
        let host = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLab/main.swift"))
        XCTAssertTrue(host.contains("client.recognize(image: sliceFixtures.visionImage, mode: .textAndQR, progress: { _ in }, completion: completion)"))
        XCTAssertTrue(host.contains("client.recognize(image: largeImage, mode: .textAndQR, progress: { _ in }, completion: completion)"))
    }

    func testSliceFixtureCreationExcludesDeferredRichText() throws {
        let host = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLab/main.swift"))
        let start = try XCTUnwrap(host.range(of: "func makeSliceFixtures("))
        let end = try XCTUnwrap(host.range(of: "func makeDeferredFixtures(", range: start.upperBound..<host.endIndex))
        let slice = String(host[start.lowerBound..<end.lowerBound])
        XCTAssertFalse(slice.contains(".rtf"))
        XCTAssertFalse(slice.contains(".rtfd"))
        XCTAssertFalse(slice.contains("NSTextAttachment"))
        let deferred = try XCTUnwrap(host.range(of: "let informationalError = runInformational {"))
        XCTAssertGreaterThan(try XCTUnwrap(host.range(of: "let fixtures = try makeDeferredFixtures(")).lowerBound, deferred.lowerBound)
    }

    func testPDFStageDiagnosticIncludesCompatibleReceivedSurfacePath() throws {
        let stage = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLabStages/main.swift"))
        let start = try XCTUnwrap(stage.range(of: "(\"current_received_surface_render_decode\", {"))
        let end = try XCTUnwrap(stage.range(of: "\n        })", range: start.upperBound..<stage.endIndex))
        let operation = String(stage[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(operation.contains("DocumentParser.renderReceivedPDFSurface(data: data)"))
        XCTAssertTrue(operation.contains("DocumentReceivedPDFWire.decode(metadata: metadata, surface: surface)?.image"))
        XCTAssertTrue(stage.contains("current_received_surface_render_decode measures the compatible production received-PDF IOSurface parser and reconstruction"))
    }

}

import XCTest

final class DocumentColdDiagnosticTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func check(_ body: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.currentDirectoryURL = root
        process.arguments = ["-c", """
        import importlib.util, json, os, pathlib, tempfile
        spec = importlib.util.spec_from_file_location('cold', 'tools/tests/docs-lab/cold-ocr.py')
        cold = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cold)
        with tempfile.TemporaryDirectory() as directory:
            output = pathlib.Path(directory)
            (output / 'metrics.json').write_text('acceptance metrics')
            (output / 'budget.json').write_text('acceptance budget')
            host = output / 'host'
            sampler = output / 'sampler'
            sampler.write_text('#!/bin/sh\\nprintf "%s\\n" "$@" > "' + str(output / 'sample-arguments') + '"\\nexit 7\\n')
            sampler.chmod(0o755)
            exec(\(String(reflecting: body)))
            assert (output / 'metrics.json').read_text() == 'acceptance metrics'
            assert (output / 'budget.json').read_text() == 'acceptance budget'
        """]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testExplicitDelayKeepsFastDiagnosticUnsampledAndPreservesAcceptance() throws {
        try check("""
        host.write_text('#!/usr/bin/python3\\nimport os, pathlib, sys\\nassert os.environ["DOCS_LAB_OCR_DIAGNOSTIC"] == "1"\\npathlib.Path(sys.argv[1], "ocr-diagnostic-pid").write_text(str(os.getpid()))\\n')
        host.chmod(0o755)
        result = cold.capture(host, output, stall_seconds=1, sampler=sampler)
        assert result == 0
        assert not (output / 'sample-arguments').exists()
        """)
    }

    func testStalledDiagnosticSamplesOnlyItsOwnPIDAndFailureIsInformational() throws {
        try check("""
        host.write_text('#!/usr/bin/python3\\nimport os, pathlib, sys, time\\npathlib.Path(sys.argv[1], "ocr-diagnostic-pid").write_text(str(os.getpid()))\\ndeadline = time.monotonic() + 5\\nwhile not pathlib.Path(sys.argv[1], "sample-arguments").exists() and time.monotonic() < deadline:\\n    time.sleep(0.01)\\nsys.exit(4)\\n')
        host.chmod(0o755)
        result = cold.capture(host, output, stall_seconds=0.05, sampler=sampler)
        assert result == 4
        arguments = (output / 'sample-arguments').read_text().splitlines()
        assert arguments[0] == (output / 'ocr-diagnostic-pid').read_text()
        assert arguments[1:3] == ['1', '1']
        assert str(output / 'ocr-diagnostic-sample.txt') in arguments
        """)
    }

    func testDefaultCaptureSamplesSubsecondRecognitionAfterHelperPIDAppears() throws {
        try check("""
        host.write_text('#!/usr/bin/python3\\nimport os, pathlib, sys, time\\ntime.sleep(0.04)\\npathlib.Path(sys.argv[1], "ocr-diagnostic-pid").write_text(str(os.getpid()))\\ndeadline = time.monotonic() + 0.3\\nwhile not pathlib.Path(sys.argv[1], "sample-arguments").exists() and time.monotonic() < deadline:\\n    time.sleep(0.005)\\n')
        host.chmod(0o755)
        assert cold.capture(host, output, sampler=sampler) == 0
        report = json.loads((output / 'ocr-diagnostic-capture.json').read_text())
        assert report['sample_attempted'], report
        assert report['sample_exit'] == 7
        assert 0 < report['sample_started_ns'] < 1_000_000_000, report
        assert (output / 'sample-arguments').read_text().splitlines()[0] == (output / 'ocr-diagnostic-pid').read_text()
        """)
    }

    func testDefaultCaptureNeverSamplesStalePIDWhenFreshHostExitsWithoutAHelper() throws {
        try check("""
        (output / 'ocr-diagnostic-pid').write_text('123456')
        host.write_text('#!/usr/bin/python3\\nimport time\\ntime.sleep(0.05)\\n')
        host.chmod(0o755)
        assert cold.capture(host, output, sampler=sampler) == 0
        report = json.loads((output / 'ocr-diagnostic-capture.json').read_text())
        assert not report['sample_attempted']
        assert 'sample_started_ns' not in report
        assert not (output / 'sample-arguments').exists()
        """)
    }

    func testDefaultCaptureMissingSamplerDoesNotFailTheHostOrAcceptance() throws {
        try check("""
        host.write_text('#!/usr/bin/python3\\nimport os, pathlib, sys, time\\npathlib.Path(sys.argv[1], "ocr-diagnostic-pid").write_text(str(os.getpid()))\\ntime.sleep(0.3)\\n')
        host.chmod(0o755)
        assert cold.capture(host, output, sampler=output / 'missing-sampler') == 0
        report = json.loads((output / 'ocr-diagnostic-capture.json').read_text())
        assert report['sample_attempted'], report
        assert report['sample_error'] == 'Sampler unavailable'
        assert report['host_exit'] == 0
        """)
    }
}

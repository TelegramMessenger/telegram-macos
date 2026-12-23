import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
PACKAGE = os.path.join(ROOT, "packages", "ChatExportUI")
MANIFEST = """// swift-tools-version:5.5
import PackageDescription
let package = Package(
    name: "EncryptedExportMutants",
    platforms: [.macOS(.v10_13)],
    dependencies: [.package(name: "BoundedInflate", path: "BoundedInflate")],
    targets: [
        .target(name: "ExportArchive", dependencies: [.product(name: "ContentDigest", package: "BoundedInflate")], path: "Sources/ExportArchive"),
        .testTarget(name: "ExportArchiveTests", dependencies: ["ExportArchive", .product(name: "ContentDigest", package: "BoundedInflate")], path: "Tests/ExportArchiveTests"),
    ]
)
"""

MUTANTS = [
    ("modulo bias instead of rejection sampling", "ExportPassword.swift", "where filled < length && Int(byte) < limit", "where filled < length", "testPasswordSamplingRejectsBiasedBytes"),
    ("password classes not enforced", "ExportPassword.swift", "if containsEveryClass(output) {", "if true {", "testPasswordShapeClassesAndEntropy"),
    ("fixed chunk nonce", "ExportCrypto.swift", "let prefix = try nonce ?? ExportPassword.secureRandomBytes(8)", "let prefix = nonce ?? [UInt8](repeating: 0, count: 8)", "testSealedChunkMatchesOpensslAndPythonHmac"),
    ("fixed salt", "EncryptedWebExport.swift", "let salt = try ExportPassword.secureRandomBytes(ExportCrypto.saltLength)", "let salt = [UInt8](repeating: 7, count: ExportCrypto.saltLength)", "testTwoExportsAreIndependent"),
    ("weaker default iterations", "EncryptedWebExport.swift", "public static let defaultIterations = 600_000", "public static let defaultIterations = 10_000", "testDefaultParametersAndLargeFileChunking"),
    ("plaintext index written next to the data", "EncryptedWebExport.swift", "let indexChunks = try writer.encryptData(indexData, fileId: indexId)", "let indexChunks = try writer.encryptData(indexData, fileId: indexId)\n        try writer.writeFile(at: partial.appendingPathComponent(\"index.json\").path, data: indexData)", "testNoNamesOrContentLeakIntoTheOutput"),
    ("partial folder kept after failure", "EncryptedWebExport.swift", "            if !succeeded {\n                try? FileManager.default.removeItem(at: partial)\n            }\n", "", "testJobFailureAndCancelCleanUp"),
    ("locked partial folders swept", "EncryptedWebExport.swift", "guard (lockInfo.st_mode & S_IFMT) == S_IFREG, isUnlockedFile(lockPath) else {", "guard (lockInfo.st_mode & S_IFMT) == S_IFREG else {", "testLeftoverPartialsAreRemovedOnlyWhenStale"),
    ("plain rename may replace folders", "EncryptedWebExport.swift", "if renamex_np(source, destination, UInt32(RENAME_EXCL)) == 0 {", "if rename(source, destination) == 0 {", "testNeutralNamesAndNoOverwrite"),
    ("fallback rename without reserving the name", "EncryptedWebExport.swift", "if mkdir(candidate.path, 0o700) == 0 {", "if access(candidate.path, F_OK) != 0 || true {", "testPublishFallbackNeverReplacesAFolder"),
    ("no free space check up front", "EncryptedWebExport.swift", "            if available < required {\n                throw ExportArchiveError.insufficientSpace(required: required, available: available)\n            }\n", "", "testFreeSpaceCountsTheWholeExport"),
    ("no free space check while writing", "EncryptedWebExport.swift", "            try checkSpace()\n", "", "testWritingStopsWhenFreeSpaceRunsLow"),
    ("staged plaintext kept", "EncryptedWebExport.swift", "                _ = unlink(item.url.path)\n", "", "testSourceFilesAreRemovedAsTheyAreEncrypted"),
    ("size change ignored", "EncryptedWebExport.swift", "        guard size == expectedSize else {\n            throw ExportArchiveError.sizeChanged(url.path)\n        }\n", "", "testFileChangingDuringExportIsDetected"),
    ("cancel after publishing keeps the export", "EncryptedExportJob.swift", "                try? FileManager.default.removeItem(at: url)\n", "", "testCancelRacingCompletionDiscardsTheExport"),
    ("crashed export partials not swept", "ExportStagingDirectory.swift", "            removeRecordedPartial(in: directory, now: now)\n", "", "testStagingDirectoryIsPrivateAndSweptByLock"),
    ("index bound to nothing (no export id in the header)", "ExportCrypto.swift", "return magic + exportId + fileId + [", "return magic + [UInt8](repeating: 0, count: exportIdLength) + fileId + [", "testSealedChunkMatchesOpensslAndPythonHmac"),
]


def run_mutant(work, name, file_name, original, replacement, test):
    package = os.path.join(work, "package")
    if os.path.exists(os.path.join(package, "Sources")):
        shutil.rmtree(os.path.join(package, "Sources"))
    shutil.copytree(os.path.join(PACKAGE, "Sources", "ExportArchive"), os.path.join(package, "Sources", "ExportArchive"))
    path = os.path.join(package, "Sources", "ExportArchive", file_name)
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    if text.count(original) != 1:
        return "stale mutant (pattern not found once)"
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text.replace(original, replacement))
    environment = dict(os.environ, TGX_DECRYPTOR=os.path.join(HERE, "decrypt_export.py"))
    result = subprocess.run(["swift", "test", "--filter", "ExportArchiveTests.ExportArchiveTests/" + test], cwd=package, env=environment, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    output = result.stdout.decode("utf-8", "replace")
    if result.returncode == 0:
        return "SURVIVED"
    if ": error:" in output and "/Sources/ExportArchive/" in output:
        for line in output.splitlines():
            if ": error:" in line and "/Sources/ExportArchive/" in line:
                return "compile error: " + line.split(": error:", 1)[1].strip()[:80]
    return "killed"


VIEWER_MUTANTS = [
    ("viewer skips the chunk MAC", "ExportViewerPage.swift", 'if (!valid) { throw new ViewerError("auth", n); }', "", "a modified chunk is rejected"),
    ("viewer skips the password check", "ExportViewerPage.swift", 'if (!valid) { throw new ViewerError("password", 0); }', "", "wrong password is rejected with a message"),
    ("GoToMessage writes location.hash inside the viewer", "ChatExportHtmlAssets.swift", "if (!window.TGXViewer && location.hash != hash) {", "if (location.hash != hash) {", "browser back again returns to the entry page"),
]


def run_viewer_mutant(work, name, file_name, original, replacement, check):
    build = os.path.join(work, "viewer-build")
    subprocess.run([os.path.join(HERE, "fixture", "build.sh"), build], check=True, stdout=subprocess.DEVNULL)
    path = os.path.join(build, "src", file_name)
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    if text.count(original) != 1:
        return "stale mutant (pattern not found once)"
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text.replace(original, replacement))
    sources = sorted(os.path.join(build, "src", name) for name in os.listdir(os.path.join(build, "src")) if name.endswith(".swift"))
    sdk = subprocess.run(["xcrun", "--show-sdk-path", "--sdk", "macosx"], stdout=subprocess.PIPE, check=True).stdout.decode().strip()
    subprocess.run(["xcrun", "swiftc", "-O", "-module-name", "TGXFixture", "-target", os.uname().machine + "-apple-macos12.0", "-sdk", sdk] + sources + ["-o", os.path.join(build, "tgx-fixture")], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    fixture = os.path.join(work, "viewer-fixture.json")
    with open(fixture, "w") as handle:
        subprocess.run([os.path.join(build, "tgx-fixture"), os.path.join(work, "viewer-out"), "Kp7=mXq2!r"], stdout=handle, check=True)
    node = os.environ.get("NODE", "/opt/homebrew/bin/node")
    result = subprocess.run([node, os.path.join(HERE, "browser", "chrome.mjs"), fixture, "Kp7=mXq2!r", os.path.join(work, "viewer-shots")], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    output = result.stdout.decode("utf-8", "replace")
    if result.returncode == 0:
        return "SURVIVED"
    return "killed" if ("FAIL " + check) in output else "failed elsewhere"


def main():
    work = tempfile.mkdtemp(prefix="export-mutants-")
    try:
        package = os.path.join(work, "package")
        os.makedirs(os.path.join(package, "Tests"))
        os.symlink(os.path.join(PACKAGE, "Tests", "ExportArchiveTests"), os.path.join(package, "Tests", "ExportArchiveTests"))
        os.symlink(os.path.join(ROOT, "packages", "BoundedInflate"), os.path.join(package, "BoundedInflate"))
        with open(os.path.join(package, "Package.swift"), "w") as handle:
            handle.write(MANIFEST)
        survived = 0
        for name, file_name, original, replacement, test in MUTANTS:
            verdict = run_mutant(work, name, file_name, original, replacement, test)
            print("%-55s %-50s %s" % (name, test, verdict), flush=True)
            if verdict != "killed":
                survived += 1
        total = len(MUTANTS)
        if "--browser" in sys.argv:
            for name, file_name, original, replacement, check in VIEWER_MUTANTS:
                verdict = run_viewer_mutant(work, name, file_name, original, replacement, check)
                print("%-55s %-50s %s" % (name, check, verdict), flush=True)
                if verdict != "killed":
                    survived += 1
            total += len(VIEWER_MUTANTS)
        print("mutants: %d, not killed by a failing test: %d" % (total, survived))
        return 1 if survived else 0
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())

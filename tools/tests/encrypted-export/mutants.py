import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
ROOT_RUST = os.path.join(ROOT, "rust")
PACKAGE = os.path.join(ROOT, "packages", "ChatExportUI")
SWIFT_OPTIONS = os.environ.get("SWIFT_OPTIONS", "").split()
PASSWORD = "Kp7=mXq2!r"
MANIFEST = """// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "EncryptedExportMutants",
    platforms: [.macOS(.v10_13)],
    dependencies: [
        .package(name: "BoundedInflate", path: "../packages/BoundedInflate"),
        .package(name: "TelegramRust", path: "../packages/TelegramRust"),
    ],
    targets: [
        .target(name: "ExportArchive", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")], path: "Sources/ExportArchive"),
        .testTarget(name: "ExportArchiveTests", dependencies: ["ExportArchive", .product(name: "ContentDigest", package: "BoundedInflate")], path: "Tests/ExportArchiveTests"),
    ]
)
"""

MUTANTS = [
    ("modulo bias in the sampling Swift tests", "ExportPassword.swift", "where filled < length && Int(byte) < limit", "where filled < length", "testPasswordSamplingRejectsBiasedBytes"),
    ("modulo bias instead of rejection sampling", "password.rs", ".filter(|&byte| byte < limit)", ".filter(|&byte| byte < limit.max(256))", "passwords_are_drawn_evenly"),
    ("password classes not enforced", "password.rs", "if CLASSES.iter().all(|class| password.iter().any(|letter| class.contains(letter))) {", "if password.iter().any(|&letter| letter != 0) {", "testPasswordShapeClassesAndEntropy"),
    ("fixed chunk nonce in the seal Swift tests", "ExportCrypto.swift", "let prefix = try nonce ?? ExportPassword.secureRandomBytes(8)", "let prefix = nonce ?? [UInt8](repeating: 0, count: 8)", "testSealedChunkMatchesOpensslAndPythonHmac"),
    ("fixed salt", "export.rs", "host.fill_random(&mut salt)?;", "salt.fill(7);", "testTwoExportsAreIndependent"),
    ("weaker default iterations", "EncryptedWebExport.swift", "public static let defaultIterations = 600_000", "public static let defaultIterations = 10_000", "testDefaultParametersAndLargeFileChunking"),
    ("plaintext index written next to the data", "writer.rs", "let text = index(&files).into_bytes();", "let text = index(&files).into_bytes();\n        write_file(&self.export.root.join(\"index.json\"), &text, self.export.settings)?;", "testNoNamesOrContentLeakIntoTheOutput"),
    ("partial folder kept after failure", "temporary.rs", "            self.lock.discard(&self.path);\n", "", "testJobFailureAndCancelCleanUp"),
    ("locked partial folders swept", "temporary.rs", "Ok(info) => info.kind == Kind::File && Lock::is_free(&lock),", "Ok(info) => info.kind == Kind::File,", "testLeftoverPartialsAreRemovedOnlyWhenStale"),
    ("plain rename may replace folders", "files.rs", "        DirBuilder::new().mode(0o700).create(to)?;\n        fs::rename(from, to)", "        let _ = DirBuilder::new().mode(0o700).create(to);\n        fs::rename(from, to)", "testNeutralNamesAndNoOverwrite"),
    ("fallback rename without reserving the name", "ExportFiles.swift", "guard mkdir(destination, 0o700) == 0 else { return errno }", "_ = mkdir(destination, 0o700)", "testPublishFallbackNeverReplacesAFolder"),
    ("no free space check up front", "export.rs", "if available < required {", "if available < required.min(i64::MIN) {", "testFreeSpaceCountsTheWholeExport"),
    ("no free space check while writing", "writer.rs", "Some(available) if available < SAFETY_MARGIN =>", "Some(available) if available < SAFETY_MARGIN.min(i64::MIN) =>", "testWritingStopsWhenFreeSpaceRunsLow"),
    ("staged plaintext kept", "writer.rs", "            let _ = files::remove(&path);\n", "            let _ = path;\n", "testSourceFilesAreRemovedAsTheyAreEncrypted"),
    ("size change ignored", "chunks.rs", ("!= *size {", "if is_end && !matches!"), ("!= *size && chunk.length == u64::MAX {", "if is_end && piece.is_empty() && !matches!"), "files_that_change_while_they_are_read_are_refused"),
    ("cancel after publishing keeps the export", "job.rs", "            files::remove_folder(&path);\n", "            let _ = path;\n", "testCancelRacingCompletionDiscardsTheExport"),
    ("crashed export partials not swept", "job.rs", "            remove_partial_if_stale(&partial, now, random);\n", "            let _ = (partial, now, random);\n", "testStagingDirectoryIsPrivateAndSweptByLock"),
    ("index bound to nothing (no export id in the header)", "seal.rs", "header[4..20].copy_from_slice(export_id);", "let _ = export_id;", "testSealedChunkMatchesOpensslAndPythonHmac"),
]


def skipped(folder, names):
    products = {ROOT_RUST: "target", os.path.join(ROOT_RUST, "app"): "build"}
    return {products[folder]} if folder in products else set()


class Workspace:
    def __init__(self, work):
        self.work = work
        self.package = os.path.join(work, "package")
        self.rust = os.path.join(work, "rust")
        packages = os.path.join(work, "packages")
        os.makedirs(os.path.join(self.package, "Tests"))
        os.makedirs(packages)
        os.symlink(os.path.join(PACKAGE, "Tests", "ExportArchiveTests"), os.path.join(self.package, "Tests", "ExportArchiveTests"))
        shutil.copytree(os.path.join(PACKAGE, "Sources", "ExportArchive"), os.path.join(self.package, "Sources", "ExportArchive"))
        with open(os.path.join(self.package, "Package.swift"), "w") as handle:
            handle.write(MANIFEST)
        for name in ("BoundedInflate", "TelegramRust"):
            shutil.copytree(os.path.join(ROOT, "packages", name), os.path.join(packages, name), ignore=shutil.ignore_patterns(".build"))
        os.symlink(os.path.join(ROOT, "packages", "Loom"), os.path.join(packages, "Loom"))
        shutil.copytree(ROOT_RUST, self.rust, ignore=skipped)
        self.environment = dict(os.environ, TGX_DECRYPTOR=os.path.join(HERE, "decrypt_export.py"), TGX_RUST=self.rust, CARGO_TARGET_DIR=os.path.join(work, "target"), CARGO_NET_OFFLINE="true")
        self.environment["PATH"] = os.environ.get("PATH", "") + os.pathsep + os.path.expanduser("~/.cargo/bin")

    def path(self, file_name):
        if file_name.endswith(".swift"):
            return os.path.join(self.package, "Sources", "ExportArchive", file_name)
        return os.path.join(self.rust, "export-archive", "src", file_name)

    def run(self, command, folder):
        result = subprocess.run(command, cwd=folder, env=self.environment, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        return result.returncode, result.stdout.decode("utf-8", "replace")

    def build(self):
        steps = [([os.path.join(self.rust, "app", "build.sh")], self.rust), (["swift", "build", "--build-tests"] + SWIFT_OPTIONS, self.package)]
        for command, folder in steps:
            status, output = self.run(command, folder)
            if status != 0:
                errors = [line for line in output.splitlines() if "error" in line]
                return "compile error: " + (errors or output.splitlines() or ["?"])[0].strip()[:120]
        return None

    def test(self, tests):
        swift = [name for name in tests if name.startswith("test")]
        rust = [name for name in tests if not name.startswith("test")]
        failed = []
        if swift:
            status, output = self.run(["swift", "test", "--skip-build"] + SWIFT_OPTIONS + ["--filter", "ExportArchiveTests.ExportArchiveTests/(" + "|".join(swift) + ")$"], self.package)
            failed += [name for name in swift if name + "]' passed" not in output]
            if status == 0 and failed:
                sys.exit("tests that didn't run: " + ", ".join(failed))
        for name in rust:
            status, output = self.run(["cargo", "test", "--release", "--locked", "--package", "telegram-export-archive", "--test", "archive", "--", "--exact", name], self.rust)
            if "running 1 test" not in output:
                sys.exit("the test %s didn't run\n%s" % (name, output))
            if status != 0:
                failed.append(name)
        return failed


def with_mutant(path, original, replacement, body):
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    changes = list(zip(original, replacement)) if isinstance(original, tuple) else [(original, replacement)]
    if any(text.count(pattern) != 1 for pattern, _ in changes):
        return "stale mutant (pattern not found once)"
    changed = text
    for pattern, new in changes:
        changed = changed.replace(pattern, new)
    try:
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(changed)
        return body()
    finally:
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(text)


def run_mutant(workspace, file_name, original, replacement, test):
    def body():
        return workspace.build() or ("killed" if workspace.test([test]) else "SURVIVED")

    return with_mutant(workspace.path(file_name), original, replacement, body)


VIEWER_MUTANTS = [
    ("viewer skips the chunk MAC", "viewer.html", 'if (!valid) { throw new ViewerError("auth", n); }', "", "a modified chunk is rejected"),
    ("viewer skips the password check", "viewer.html", 'if (!valid) { throw new ViewerError("password", 0); }', "", "wrong password is rejected with a message"),
    ("GoToMessage writes location.hash inside the viewer", "script.js", "if (!window.TGXViewer && location.hash != hash) {", "if (location.hash != hash) {", "browser back again returns to the entry page"),
]


def run_viewer_mutant(workspace, file_name, original, replacement, check):
    work = workspace.work
    build = os.path.join(work, "viewer-build")
    program = os.path.join(build, "tgx-fixture")
    make = [os.path.join(HERE, "fixture", "build.sh"), build]
    is_template = file_name == "script.js"
    if is_template:
        subprocess.run(make, check=True, env=workspace.environment, stdout=subprocess.DEVNULL)
    path = os.path.join(build, "Templates", file_name) if is_template else workspace.path(file_name)

    def body():
        if not is_template:
            subprocess.run(make, check=True, env=workspace.environment, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        fixture = os.path.join(work, "viewer-fixture.json")
        with open(fixture, "w") as handle:
            subprocess.run([program, os.path.join(work, "viewer-out"), PASSWORD], stdout=handle, check=True)
        node = os.environ.get("NODE", "/opt/homebrew/bin/node")
        status, output = workspace.run([node, os.path.join(HERE, "browser", "chrome.mjs"), fixture, PASSWORD, os.path.join(work, "viewer-shots")], work)
        if status == 0:
            return "SURVIVED"
        return "killed" if ("FAIL " + check) in output else "failed elsewhere"

    return with_mutant(path, original, replacement, body)


def main():
    work = tempfile.mkdtemp(prefix="export-mutants-")
    try:
        workspace = Workspace(work)
        error = workspace.build()
        if error:
            sys.exit("the sources without a mutant don't build: " + error)
        failed = workspace.test(sorted({mutant[-1] for mutant in MUTANTS}))
        if failed:
            sys.exit("tests that fail without a mutant: " + ", ".join(failed))
        survived = 0
        for name, file_name, original, replacement, test in MUTANTS:
            verdict = run_mutant(workspace, file_name, original, replacement, test)
            print("%-55s %-50s %s" % (name, test, verdict), flush=True)
            if verdict != "killed":
                survived += 1
        total = len(MUTANTS)
        if "--browser" in sys.argv:
            for name, file_name, original, replacement, check in VIEWER_MUTANTS:
                verdict = run_viewer_mutant(workspace, file_name, original, replacement, check)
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

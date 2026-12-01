import base64
import json
from pathlib import Path
import plistlib
import subprocess

from build import extract, framework_path, ROOT, UPDATER
from test_signing import SigningFixture


class ArchiveSignatureTests(SigningFixture):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        folder = Path(cls.build.name)
        source = extract((ROOT / UPDATER).read_text()).replace("private static func validatedValidator", "static func validatedValidator")
        main = folder / "main.swift"
        main.write_text(source + '''
let arguments = CommandLine.arguments
let host = UpdateHost(bundle: Bundle(path: arguments[2])!)
if arguments.last == "version" {
    print(UpdateArchive.verifyExtracted(updateDirectory: arguments[1], host: host) ?? "accepted")
    exit(0)
}
let properties = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: arguments[3]))) as! [String: String]
let item = SUAppcastItem(dictionary: ["enclosure": properties])!
if arguments.last == "extract" {
    let directory = arguments[4]
    switch UpdateArchive.extract(archivePath: arguments[1], updateDirectory: directory, item: item, host: host) {
    case .success:
        print("extracted verified archive")
        exit(0)
    case let .failure(error):
        print(error.localizedDescription)
        exit(2)
    }
}
let data = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
let descriptor = open(arguments[1], O_RDONLY | O_NOFOLLOW)
precondition(descriptor >= 0)
defer { close(descriptor) }
let validator = arguments.last == "file" ? UpdateArchive.validatedValidator(descriptor: descriptor, item: item, host: host) : UpdateArchive.validatedValidator(for: data, item: item, host: host)
if let validator = validator {
    print("verified exact bytes")
    exit(0)
}
exit(2)
''')
        framework = framework_path()
        cls.verifier = folder / "verify-archive"
        subprocess.run(["xcrun", "swiftc", "-D", "DEBUG", "-O", "-module-cache-path", str(folder / "modules"), "-F", str(framework.parent), "-framework", "Sparkle", "-Xlinker", "-rpath", "-Xlinker", str(framework.parent), str(Path(__file__).with_name("Stubs.swift")), str(main), "-o", str(cls.verifier)], check=True, capture_output=True)

    def setUp(self):
        super().setUp()
        self.archive = self.directory / "update.delta"
        self.archive.write_bytes(bytes(range(256)) * 4096)
        self.signature = self.run_tool("sign", self.archive, self.key).stdout.strip()
        self.host = self.directory / "Host.app"
        (self.host / "Contents/Resources").mkdir(parents=True)
        self.info = {"CFBundleIdentifier": "org.telegram.signature-lab", "CFBundleVersion": "100", "SUPublicEDKey": self.public}
        self.enclosure = {"url": "https://update-lab.invalid/update.delta", "length": str(self.archive.stat().st_size), "sparkle:version": "101", "sparkle:edSignature": self.signature}

    def verify(self, accepted):
        (self.host / "Contents/Info.plist").write_bytes(plistlib.dumps(self.info))
        properties = self.directory / "enclosure.json"
        properties.write_text(json.dumps(self.enclosure))
        for mode in ["file", "bytes"]:
            with self.subTest(mode=mode):
                result = subprocess.run([str(self.verifier), str(self.archive), str(self.host), str(properties), mode], capture_output=True, timeout=15)
                self.assertEqual(result.returncode, 0 if accepted else 2, result.stderr.decode())

    def test_ed_only_host_and_delta_are_accepted(self):
        self.verify(True)

    def test_bad_ed_signature_rejected(self):
        self.enclosure["sparkle:edSignature"] = "A" * 86 + "=="
        self.verify(False)

    def test_tampered_delta_bytes_rejected(self):
        with self.archive.open("ab") as file:
            file.write(b"tampered")
        self.verify(False)

    def test_new_key_cannot_authorize_update(self):
        self.info["SUPublicEDKey"] = self.run_tool("generate", self.directory / "other-key").stdout.strip()
        self.verify(False)

    def test_missing_signature_fails_closed(self):
        del self.enclosure["sparkle:edSignature"]
        self.verify(False)

    def test_malformed_old_key_fails_closed(self):
        self.info["SUPublicEDKey"] = "AA=="
        self.verify(False)

    def add_dsa(self):
        parameters = self.directory / "parameters.pem"
        private = self.directory / "dsa.pem"
        subprocess.run(["openssl", "dsaparam", "-out", str(parameters), "1024"], check=True, capture_output=True)
        subprocess.run(["openssl", "gendsa", "-out", str(private), str(parameters)], check=True, capture_output=True)
        subprocess.run(["openssl", "dsa", "-in", str(private), "-pubout", "-out", str(self.host / "Contents/Resources/dsa.pem")], check=True, capture_output=True)
        self.info["SUPublicDSAKeyFile"] = "dsa.pem"
        digest = subprocess.check_output(["openssl", "dgst", "-sha1", "-binary", str(self.archive)])
        signature = subprocess.check_output(["openssl", "dgst", "-sha1", "-sign", str(private)], input=digest)
        self.enclosure["sparkle:dsaSignature"] = base64.b64encode(signature).decode()

    def test_sparkle2_requires_ed_key_even_when_dsa_is_valid(self):
        self.add_dsa()
        del self.info["SUPublicEDKey"]
        self.verify(False)

    def test_valid_dsa_cannot_override_invalid_ed(self):
        self.add_dsa()
        self.enclosure["sparkle:edSignature"] = "A" * 86 + "=="
        self.verify(False)

    def test_host_with_both_keys_uses_ed_without_pipe_reread(self):
        self.add_dsa()
        self.verify(True)

    def test_extracted_bundle_must_be_newer_than_host(self):
        (self.host / "Contents/Info.plist").write_bytes(plistlib.dumps(self.info))
        for version in ["99", "100", None, "101"]:
            with self.subTest(version=version):
                folder = self.directory / ("extracted-" + str(version))
                contents = folder / "Update.app/Contents"
                contents.mkdir(parents=True)
                info = dict(self.info)
                if version is None:
                    del info["CFBundleVersion"]
                else:
                    info["CFBundleVersion"] = version
                (contents / "Info.plist").write_bytes(plistlib.dumps(info))
                result = subprocess.run([str(self.verifier), str(folder), str(self.host), "version"], check=True, capture_output=True, text=True)
                if version == "101":
                    self.assertEqual(result.stdout, "accepted\n")
                else:
                    self.assertIn("newer than the installed app", result.stdout)

    def extract(self, tampered=False):
        app = self.directory / "Update.app"
        (app / "Contents").mkdir(parents=True)
        info = dict(self.info, CFBundleVersion="101")
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
        self.archive = self.directory / "update.zip"
        subprocess.run(["ditto", "-c", "-k", "--keepParent", str(app), str(self.archive)], check=True, capture_output=True)
        self.enclosure["url"] = "https://update-lab.invalid/update.zip"
        self.enclosure["length"] = str(self.archive.stat().st_size)
        self.enclosure["sparkle:edSignature"] = self.run_tool("sign", self.archive, self.key).stdout.strip()
        if tampered:
            with self.archive.open("ab") as file:
                file.write(b"tampered")
        (self.host / "Contents/Info.plist").write_bytes(plistlib.dumps(self.info))
        properties = self.directory / "enclosure.json"
        properties.write_text(json.dumps(self.enclosure))
        output = self.directory / "extracted"
        output.mkdir()
        result = subprocess.run([str(self.verifier), str(self.archive), str(self.host), str(properties), str(output), "extract"], capture_output=True, text=True, timeout=15)
        return result, output

    def test_ed_only_full_archive_is_verified_and_extracted(self):
        result, output = self.extract()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(plistlib.loads((output / "Update.app/Contents/Info.plist").read_bytes())["CFBundleVersion"], "101")

    def test_tampered_full_archive_is_rejected_before_extraction(self):
        result, output = self.extract(tampered=True)
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn("signature", result.stdout)
        self.assertEqual(list(output.iterdir()), [])

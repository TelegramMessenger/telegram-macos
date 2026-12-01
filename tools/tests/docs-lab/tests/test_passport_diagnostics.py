from pathlib import Path
import os
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class PassportDiagnosticsTests(unittest.TestCase):
    def test_failed_acceptance_identifies_baseline_and_reply_fields(self):
        source = (ROOT / "Sources/DocsLab/main.swift").read_text()
        function = source[source.index("func passportMatches("):source.index("func passportFixture(")]
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            fixture = directory / "main.swift"
            fixture.write_text('''import Foundation
struct TGPassportMRZ {
    var documentType: String? = "P"
    var issuingCountry: String? = "UTO"
    var nationality: String? = "UTO"
    var firstName: String? = "ANNA MARIA"
    var lastName: String? = "ERIKSSON"
    var documentNumber: String? = "999999999"
    var gender: String? = "F"
    var birthDate: Date? = Calendar.current.date(from: DateComponents(year: 1990, month: 2, day: 2))
    var expiryDate: Date? = Calendar.current.date(from: DateComponents(year: 2029, month: 2, day: 2))
}
struct DocumentPassport {
    var documentType = "P"
    var issuingCountry = "UTO"
    var nationality = "UTO"
    var firstName = "ANNA MARIA"
    var lastName = "ERIKSSON"
    var documentNumber = "999999999"
    var gender = "F"
    var birthDate = TGPassportMRZ().birthDate!
    var expiryDate = TGPassportMRZ().expiryDate!
    var isValid = true
}
''' + function + '''
let mode = CommandLine.arguments[1]
var original = TGPassportMRZ()
var isolated = DocumentPassport()
switch mode {
case "missing-baseline": _ = passportMatches(nil, isolated)
case "missing-reply": _ = passportMatches(original, nil)
case "baseline-field": original.documentNumber = "WRONG"; _ = passportMatches(original, isolated)
case "reply-field": isolated.firstName = "WRONG"; _ = passportMatches(original, isolated)
case "date": isolated.birthDate.addTimeInterval(14400); _ = passportMatches(original, isolated)
default: precondition(passportMatches(original, isolated))
}
''')
            environment = dict(os.environ)
            environment["CLANG_MODULE_CACHE_PATH"] = str(directory / "cache")
            subprocess.run(["swiftc", str(fixture), "-o", str(directory / "diagnostics")], env=environment, capture_output=True, check=True)
            for mode, field in [("missing-baseline", "baseline"), ("missing-reply", "isolated"), ("baseline-field", "baseline.documentNumber"), ("reply-field", "firstName"), ("date", "birthDate")]:
                with self.subTest(mode=mode):
                    result = subprocess.run([str(directory / "diagnostics"), mode], capture_output=True, text=True, check=True)
                    self.assertIn(field, result.stdout)
            result = subprocess.run([str(directory / "diagnostics"), "matching"], capture_output=True, text=True, check=True)
            self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main()

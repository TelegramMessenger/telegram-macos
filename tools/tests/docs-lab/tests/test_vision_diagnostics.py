from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]

class VisionDiagnosticsTests(unittest.TestCase):
    def test_mismatches_identify_count_payload_kind_and_geometry(self):
        source = (ROOT / 'Sources/DocsLab/main.swift').read_text()
        function = source[source.index('func recognitionMatches('):source.index('func contactMatches(')]
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            fixture = directory / 'main.swift'
            fixture.write_text('''import Foundation
import CoreGraphics
struct DocumentRecognition {
    enum Kind { case text, qr }
    var kind = Kind.qr
    var text = "payload"
    var boundingBox = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
    var topLeft = CGPoint(x: 0.1, y: 0.6)
    var topRight = CGPoint(x: 0.4, y: 0.6)
    var bottomLeft = CGPoint(x: 0.1, y: 0.2)
    var bottomRight = CGPoint(x: 0.4, y: 0.2)
}
''' + function + '''
let value = DocumentRecognition()
let original = [(value.text, value.boundingBox, [value.topLeft, value.topRight, value.bottomLeft, value.bottomRight], true)]
var actual = value
switch CommandLine.arguments[1] {
case "missing": precondition(!recognitionMatches(original, nil))
case "count": precondition(!recognitionMatches(original, []))
case "text": actual.text = "wrong"; precondition(!recognitionMatches(original, [actual]))
case "kind": actual.kind = .text; precondition(!recognitionMatches(original, [actual]))
case "bounds": actual.boundingBox.origin.x += 0.01; precondition(!recognitionMatches(original, [actual]))
case "corner": actual.topLeft.x += 0.01; precondition(!recognitionMatches(original, [actual]))
default: precondition(recognitionMatches(original, [actual]))
}
''')
            env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'cache'))
            subprocess.run(['swiftc', str(fixture), '-o', str(directory / 'diagnostics')], env=env, check=True)
            for mode, field in [('missing', 'missing'), ('count', 'count'), ('text', 'text'), ('kind', 'kind'), ('bounds', 'boundingBox'), ('corner', 'topLeft')]:
                with self.subTest(mode=mode):
                    result = subprocess.run([str(directory / 'diagnostics'), mode], capture_output=True, text=True, check=True)
                    self.assertIn(field, result.stdout)
            result = subprocess.run([str(directory / 'diagnostics'), 'matching'], capture_output=True, text=True, check=True)
            self.assertEqual(result.stdout, '')

if __name__ == '__main__':
    unittest.main()

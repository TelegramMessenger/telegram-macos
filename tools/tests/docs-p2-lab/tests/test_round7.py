from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[4]


def read(path):
    return (ROOT / path).read_text()


def method(source, start, end):
    return source.split(start, 1)[1].split(end, 1)[0]


class RoundSevenTests(unittest.TestCase):
    def test_mini_app_prompts_substitute_external_values_after_parsing(self):
        source = read('packages/WebAppUI/Sources/WebAppUI/WebpageModalController.swift')
        media = method(source, 'requestMediaCapturePermissionFor', 'switch type {\n                case .camera:\n                    _ = requestMediaPermission')
        download = method(source, 'case .allow:\n            let information = webAppAlertInformation', 'fileprivate func requestWriteAccess()')
        write = method(source, 'fileprivate func requestWriteAccess()', 'fileprivate func shareAccountContact()')
        contact = method(source, 'fileprivate func shareAccountContact()', 'private func authenticateBiometricToken(')
        for name, body in [('media', media), ('download', download), ('write', write), ('contact', contact)]:
            with self.subTest(prompt=name):
                self.assertIn('webAppAlertInformation {' if name != 'download' else 'values.insert(', body)
                self.assertIn('attributedInfo:', body)
                self.assertNotRegex(body, r'information: (info|text),')
        self.assertIn('values.insert(fileName)', download)
        self.assertNotIn('"**\\(fileName)**\\(fileSize)"', source)
        self.assertNotIn('webAppAccessVideo(peer.displayTitle)', media)
        self.assertNotIn('webappAllowMessagesText(data.bot.displayTitle)', write)
        self.assertNotIn('conversationShareBotContactConfirmation(botPeer.displayTitle)', contact)
        helper = read('packages/WebAppUI/Sources/WebAppUI/WebAppAlertInformation.swift')
        self.assertIn('MarkdownTemplateValues()', helper)
        self.assertIn('values.render(', helper)

    def test_language_pack_title_is_literal(self):
        source = read('packages/SettingsUI/Sources/SettingsUI/LocalizationPreviewModalController.swift')
        body = method(source, 'private func entries(', 'return entries')
        self.assertIn('values.insert(info.title)', body)
        self.assertNotIn('ChangeLanguageOfficialText(info.title)', body)
        self.assertNotIn('UnofficialText1(info.title', body)
        self.assertIn('text: .attributed(', body)
        self.assertNotIn('text: .markdown(', body)

    def test_composer_markdown_is_bounded_and_regex_free(self):
        source = read('packages/InputView/Sources/InputView/ChatTextInputState.swift')
        self.assertNotIn('NSRegularExpression(pattern: markdownRegexFormat', source)
        self.assertNotIn('regex.matches(in: subText.string', source)
        self.assertNotIn('regex.firstMatch(in: raw', source)
        self.assertNotIn('raw = raw.nsstring.substring(from:', source)
        self.assertIn('ComposerMarkdownScanner(', source)
        self.assertIn('markdownParsingLimit', source)
        scanner = read('packages/InputView/Sources/InputView/ComposerMarkdownScanner.swift')
        self.assertNotIn('NSRegularExpression', scanner)

    def test_composer_scanner_matches_regex_and_stays_linear(self):
        with tempfile.TemporaryDirectory() as directory:
            main = Path(directory) / 'main.swift'
            shutil.copy(ROOT / 'tools/tests/docs-p2-lab/Fixtures/ComposerMarkdownFuzz.swift', main)
            binary = Path(directory) / 'fuzz'
            subprocess.run(['xcrun', 'swiftc', '-O', '-module-name', 'ComposerFuzz', str(ROOT / 'packages/InputView/Sources/InputView/ComposerMarkdownScanner.swift'), str(main), '-o', str(binary)], check=True, capture_output=True)
            result = subprocess.run([str(binary), '100000'], capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout[-4000:])
            self.assertIn('random cases equivalent', result.stdout)

    def test_edit_checks_length_before_markdown(self):
        source = read('packages/ChatUI/Sources/ChatUI/ChatController.swift')
        body = method(source, 'let editMessage:(ChatEditState, Date?)->Void = {', 'chatInteraction.blockMediaEdit(.captionLimit)')
        self.assertIn('ChatTextInputState.markdownParsingLimit', body)
        self.assertLess(body.index('ChatTextInputState.markdownParsingLimit'), body.index('subInputState(from:'))


if __name__ == '__main__':
    unittest.main()

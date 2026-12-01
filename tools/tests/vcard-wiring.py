import pathlib
import re
import json
import plistlib
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


class VCardWiringTests(unittest.TestCase):
    def test_contacts_do_not_share_the_recognition_or_pdf_process(self):
        source = (ROOT / 'packages/DocumentXPC/Sources/DocumentXPC/DocumentClient.swift').read_text()
        shared = source[source.index('public static let shared'):source.index('private static func bundledConnection')]
        recognition = re.search(r'recognitionConnection:\s*\{([^}]+)\}', shared)
        self.assertIsNotNone(recognition)
        self.assertIn('bundledConnection("DocumentRecognitionService.xpc")', recognition[1])
        self.assertNotIn('DocumentFastService', recognition[1])
        self.assertNotIn('DocumentLimits.bundleName', recognition[1])

    def test_recognition_instance_is_embedded_with_its_own_sandbox_entitlements(self):
        project = json.loads(subprocess.check_output(['plutil', '-convert', 'json', '-o', '-', str(ROOT / 'Telegram.xcodeproj/project.pbxproj')]))
        objects = project['objects']
        targets = [(key, value) for key, value in objects.items() if value.get('isa') == 'PBXNativeTarget' and value.get('name') == 'DocumentRecognitionService']
        self.assertEqual(len(targets), 1)
        key, target = targets[0]
        self.assertIn(key, objects[project['rootObject']]['targets'])
        app = next(value for value in objects.values() if value.get('isa') == 'PBXNativeTarget' and value.get('name') == 'Telegram')
        self.assertTrue(any(objects[dependency].get('target') == key for dependency in app['dependencies']))
        embeds = [objects[phase] for phase in app['buildPhases'] if objects[phase].get('name') == 'Embed XPC Services']
        self.assertTrue(any(objects[item].get('fileRef') == target['productReference'] for phase in embeds for item in phase['files']))
        optimization = (ROOT / 'buildbox/swift-optimization.xcconfig').read_text()
        self.assertIn('TELEGRAM_SWIFT_OPTIMIZATION_DocumentRecognitionService = -O\n', optimization)
        self.assertIn('TELEGRAM_SWIFT_REFLECTION_DocumentRecognitionService = none\n', optimization)
        for configuration in objects[target['buildConfigurationList']]['buildConfigurations']:
            settings = objects[configuration]['buildSettings']
            path = 'Telegram-Mac/DocumentRecognitionService/DocumentRecognitionService.entitlements'
            self.assertEqual(settings['CODE_SIGN_ENTITLEMENTS'], path)
            self.assertEqual(settings['MACOSX_DEPLOYMENT_TARGET'], '10.13')
            self.assertEqual(settings['ENABLE_HARDENED_RUNTIME'], 'YES')
            self.assertEqual(plistlib.loads((ROOT / path).read_bytes()), {'com.apple.security.app-sandbox': True})

    def test_native_vcard_decoding_exists_only_in_document_server(self):
        for directory in ['packages', 'Telegram-Mac', 'TelegramShare']:
            for path in (ROOT / directory).rglob('*.swift'):
                if 'Tests' in path.parts or 'DocumentServer' in path.parts:
                    continue
                self.assertIsNone(re.search(r'CNContactVCardSerialization\s*\.\s*contacts\s*\(', path.read_text()), str(path))

    def test_visible_chat_keeps_the_contact_helper_warm(self):
        source = (ROOT / 'packages/ChatUI/Sources/ChatUI/ChatController.swift').read_text()
        appear = source[source.index('public override func viewDidAppear('):source.index('isAnalyticsVisible = true', source.index('public override func viewDidAppear('))]
        self.assertIn('contactWarmth = DocumentClient.fast.keepWarm(prewarm: false)', appear)
        disappear = source[source.index('public override func viewWillDisappear('):source.index('super.viewWillDisappear(', source.index('public override func viewWillDisappear('))]
        self.assertIn('contactWarmth?.cancel()', disappear)
        self.assertIn('contactWarmth = nil', disappear)
        teardown = source[source.index('    deinit {', source.index('public override func readyToDetach(')):]
        self.assertIn('contactWarmth?.cancel()', teardown[:teardown.index('cleanup()')])

    def test_received_contact_has_no_in_process_parser(self):
        source = (ROOT / 'packages/ChatUI/Sources/ChatUI/ChatContactRowItem.swift').read_text()
        self.assertNotIn('CNContactVCardSerialization', source)
        self.assertIn('DocumentClient.fast.parseContact', source)

    def test_modal_consumes_validated_records(self):
        source = (ROOT / 'packages/ChatUI/Sources/ChatUI/VCardModalController.swift').read_text()
        self.assertNotIn('CNContact', source)
        self.assertIn('vCard: DocumentContact', source)
        self.assertNotIn('formatPhoneNumber(', source)

    def test_contact_rows_prefetch_before_the_click_and_release_on_reuse(self):
        source = (ROOT / 'packages/ChatUI/Sources/ChatUI/ChatContactRowItem.swift').read_text()
        init = source[source.index('public override init'):source.index('public var color:')]
        self.assertIn('prepareContactPreview()', init)
        self.assertIn('DocumentClient.fast.prefetchContact(message:', source)
        self.assertIn('contactPreview?.value', source)
        self.assertIn('deinit { contactPreview?.cancel() }', source)


if __name__ == '__main__':
    unittest.main()

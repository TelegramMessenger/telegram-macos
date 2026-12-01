import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class WarmRecoveryTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        schedule = '    private func scheduleRecovery(' + source.split('    private func scheduleRecovery(', 1)[1].split('    private func reopen(', 1)[0]
        support = Path(__file__).with_name('warm-recovery-support.swift').read_text()
        cls.scratch = tempfile.TemporaryDirectory(prefix='media-warm-recovery-')
        path = Path(cls.scratch.name)
        (path / 'main.swift').write_text(support.replace('RECOVERY_METHOD', schedule))
        cls.binary = path / 'test'
        result = subprocess.run(['swiftc', str(path / 'main.swift'), '-o', str(cls.binary)], env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache'), capture_output=True, text=True)
        if result.returncode:
            raise AssertionError(result.stderr)
        standby = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeStandby.swift').read_text()
        standby = standby.replace('import IOSurface', '').replace('NSXPCConnection', 'Connection').replace('DispatchQueue', 'Queue')
        support = Path(__file__).with_name('standby-support.swift').read_text()
        connect = '    private func connect(' + source.split('    private func connect(', 1)[1].split('    private func proxy(', 1)[0]
        connect = connect.replace('NSXPCConnection', 'Connection')
        (path / 'standby.swift').write_text(support.replace('STANDBY_IMPLEMENTATION', standby).replace('CONNECT_IMPLEMENTATION', connect))
        cls.standby_binary = path / 'standby'
        result = subprocess.run(['swiftc', str(path / 'standby.swift'), '-o', str(cls.standby_binary)], env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache'), capture_output=True, text=True)
        if result.returncode:
            raise AssertionError(result.stderr)

    @classmethod
    def tearDownClass(cls):
        cls.scratch.cleanup()

    def check(self, scenario):
        result = subprocess.run([str(self.binary), scenario], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_healthy_streams_use_ready_standby_without_relaunch_delay(self):
        self.check('warm')

    def test_unavailable_standby_keeps_bounded_retry(self):
        self.check('cold')

    def test_expired_recovery_still_fails_with_ready_standby(self):
        self.check('expired')

    def standby_check(self, scenario):
        result = subprocess.run([str(self.standby_binary), scenario], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_standby_does_not_complete_before_ping_and_transfers_once(self):
        self.standby_check('handoff')

    def test_standby_interruption_cannot_invalidate_adopted_connection(self):
        self.standby_check('late')

    def test_standby_timeout_drops_late_ping_and_can_retry(self):
        self.standby_check('timeout')

    def test_idle_standby_crash_is_not_ready_for_recovery(self):
        self.standby_check('crash')

    def test_standby_release_cancels_pending_callbacks_without_timer_retention(self):
        self.standby_check('lifetime')

    def test_missing_standby_fails_without_leaking_waiters(self):
        self.standby_check('missing')

    def test_standby_prewarm_waiters_are_bounded(self):
        self.standby_check('bounded')

    def test_client_uses_warm_connection_and_fresh_board_then_replenishes_old_service(self):
        self.standby_check('connection')

    def test_idle_helper_retains_transaction_only_until_session_invalidates(self):
        server = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer'
        source = (server / 'MediaDecodeService.swift').read_text().split('    private static let surfaceBudget', 1)[1]
        fields = '    private let lock = NSLock()' + source.split('    private let lock = NSLock()', 1)[1].split('    private func entry(', 1)[0]
        invalidate = '    func invalidate()' + source.split('    func invalidate()', 1)[1].split('    private static let prewarmed', 1)[0]
        activity = server / 'MediaDecodeServiceActivity.swift'
        implementation = activity.read_text().replace('import XPC', '') if activity.exists() else ''
        program = '''
import Foundation
var transactions = 0
func xpc_transaction_begin() { transactions += 1 }
func xpc_transaction_end() { transactions -= 1; precondition(transactions >= 0) }
enum Key { case invalidation }
var pendingCleanup: [() -> Void] = []
final class Lane { func cleanup(key: Key, _ body: @escaping () -> Void) { pendingCleanup.append(body) } }
final class Entry { let lane = Lane(); func cancelInput() {} }
final class MediaDecodeInputReader { func cancel() {} }
ACTIVITY
final class Session {
    FIELDS
    INVALIDATE
    func destroy(_ entry: Entry) {}
    func open() { entries[1] = Entry() }
}
var session: Session? = Session(sandboxed: true)
precondition(transactions == 1, "Idle standby can be terminated before recovery")
session!.invalidate()
precondition(transactions == 0, "Disconnected session retained idle helper")
session!.invalidate()
session = nil
precondition(transactions == 0)
session = Session(sandboxed: true)
precondition(transactions == 1)
session = nil
precondition(transactions == 0, "Session release leaked a transaction")
session = Session(sandboxed: true)
session!.open()
session!.invalidate()
session = nil
precondition(transactions == 1, "Helper can exit while native teardown is queued")
pendingCleanup.removeFirst()()
precondition(transactions == 0, "Native teardown leaked the activity")
'''.replace('ACTIVITY', implementation).replace('FIELDS', fields).replace('INVALIDATE', invalidate)
        path = Path(self.scratch.name)
        (path / 'activity.swift').write_text(program)
        result = subprocess.run(['swiftc', str(path / 'activity.swift'), '-o', str(path / 'activity')], env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache'), capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        result = subprocess.run([str(path / 'activity')], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_standby_is_embedded_with_identical_sandbox_and_optimized_code(self):
        project = json.loads(subprocess.check_output(['plutil', '-convert', 'json', '-o', '-', str(ROOT / 'Telegram.xcodeproj/project.pbxproj')]))
        objects = project['objects']
        targets = {value.get('name'): (key, value) for key, value in objects.items() if value.get('isa') == 'PBXNativeTarget'}
        self.assertIn('MediaDecodeStandbyService', targets)
        standby_id, standby = targets['MediaDecodeStandbyService']
        _, primary = targets['MediaDecodeService']
        _, app = targets['Telegram']
        self.assertIn(standby_id, [objects[key].get('target') for key in app['dependencies']])
        embed = next(objects[key] for key in app['buildPhases'] if objects[key].get('name') == 'Embed XPC Services')
        self.assertEqual(embed['dstPath'], '$(CONTENTS_FOLDER_PATH)/XPCServices')
        self.assertIn(standby['productReference'], [objects[key]['fileRef'] for key in embed['files']])
        self.assertEqual(objects[standby['productReference']]['path'], 'MediaDecodeStandbyService.xpc')
        configs = {objects[key]['name']: objects[key]['buildSettings'] for key in objects[standby['buildConfigurationList']]['buildConfigurations']}
        for settings in configs.values():
            self.assertEqual(settings['CODE_SIGN_ENTITLEMENTS'], 'Telegram-Mac/MediaDecodeStandbyService/MediaDecodeStandbyService.entitlements')
            self.assertEqual(settings['SWIFT_REFLECTION_METADATA_LEVEL'], 'none')
            self.assertEqual(settings['PRODUCT_BUNDLE_IDENTIFIER'], 'ru.keepcoder.Telegram.MediaDecodeStandby')
        self.assertEqual(configs['Release']['SWIFT_OPTIMIZATION_LEVEL'], '-O')
        def sources(target):
            phase = next(objects[key] for key in target['buildPhases'] if objects[key]['isa'] == 'PBXSourcesBuildPhase')
            return [objects[key]['fileRef'] for key in phase['files']]
        self.assertEqual(sources(standby), sources(primary))
        self.assertEqual([objects[key]['productName'] for key in standby['packageProductDependencies']], ['MediaDecodeServer'])
        optimization = (ROOT / 'buildbox/swift-optimization.xcconfig').read_text()
        self.assertIn('TELEGRAM_SWIFT_OPTIMIZATION_MediaDecodeStandbyService = -O', optimization)
        self.assertIn('TELEGRAM_SWIFT_REFLECTION_MediaDecodeStandbyService = none', optimization)

    def test_signed_fault_recovery_uses_prewarmed_fault_capable_standby(self):
        runner = Path(__file__).with_name('signed-run.sh').read_text()
        self.assertIn('MediaDecodeStandbyService.xpc', runner)
        self.assertIn('MediaDecodeFaultStandbyService.xpc', runner)
        self.assertIn('"$lab_dir/test_warm_recovery.py"', runner)
        for variable, binary, plist in [('standby_service', 'binary_dir', 'standby-service-entitlements.plist'), ('fault_standby_service', 'fault_binary_dir', 'fault-standby-service-entitlements.plist')]:
            self.assertIn('cp "$' + binary + '/MediaDecodeServiceRunner" "$' + variable + '/Contents/MacOS/MediaDecodeService"', runner)
            sign = next(line for line in runner.splitlines() if line.startswith('codesign --force') and '"$' + variable + '"' in line)
            self.assertIn('"$IMAGE_LAB_SIGN_IDENTITY"', sign)
            self.assertIn('MediaDecodeStandbyService.entitlements', sign)
            self.assertIn('verify_entitlements.py" "$output_dir/' + plist + '"', runner)
        recovery = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab/Recovery.swift').read_text()
        self.assertIn('recoveryServiceName: "org.telegram.MediaDecodeLab.FaultStandbyService"', recovery)
        self.assertLess(recovery.index('client.prewarm'), recovery.index('report["stage"] = "open healthy video"'))


if __name__ == '__main__':
    unittest.main()

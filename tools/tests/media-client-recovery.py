from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[2]
CLIENT = (ROOT / "packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift").read_text()
PROTOCOL = (ROOT / "packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeProtocol.swift").read_text()


class MediaClientRecoveryTests(unittest.TestCase):
    def test_reopen_does_not_renew_decode_recovery_budget(self):
        reopen = CLIENT.split("private func reopen(", 1)[1].split("private func failRecovery(", 1)[0]
        self.assertNotIn("entry.recoveryDeadline = 0", reopen)
        self.assertNotIn("entry.recovery.progressed(", reopen)

    def test_terminal_disconnect_clears_recovery_before_closing(self):
        branch = CLIENT.split("if terminal || entry.info == nil || entry.lifecycle.isClosed || error == .rejected {", 1)[1].split("} else {", 1)[0]
        self.assertIn("entry.recovering = false", branch)
        self.assertLess(branch.index("entry.recovering = false"), branch.index("entry.lifecycle.close(failure)"))

    def test_recovery_rechecks_shared_input_poison_before_native_open(self):
        reopen = CLIENT.split("private func reopen(", 1)[1].split("private func failRecovery(", 1)[0]
        self.assertIn("guard !policy.contains(entry.key)", reopen)
        self.assertLess(reopen.index("guard !policy.contains(entry.key)"), reopen.index("sendOpen(entry"))
        refusal = reopen.split("guard !policy.contains(entry.key)", 1)[1].split("let expected = generation", 1)[0]
        self.assertIn("failRecovery(token, error: .poisoned)", refusal)
        self.assertNotIn("attribute(entry)", refusal)

    def test_disconnect_cancels_old_input_requests_before_recovery(self):
        disconnect = CLIENT.split("private func disconnect(", 1)[1].split("private func attribute(", 1)[0]
        self.assertIn("MediaDecodeInputRecovery.cancelPendingReads", disconnect)
        self.assertLess(disconnect.index("MediaDecodeInputRecovery.cancelPendingReads"), disconnect.index("for (token, entry) in entries"))

    def test_changed_frame_size_uses_bounded_surface_validation(self):
        read = CLIENT.split("private func sendRead(", 1)[1].split("private static func attachColor", 1)[0]
        self.assertNotRegex(read, r"surface\.(width|height) == info\.(width|height)")
        self.assertIn("MediaDecodeLimits.pixelBuffer(surface)", read)
        self.assertIn("surface.width <= maximumSide", PROTOCOL)
        self.assertIn("surface.width <= maximumPixels / surface.height", PROTOCOL)
        self.assertIn("validPlane(width: surface.width", PROTOCOL)

    def test_remote_operation_deadline_does_not_expire_network_wait(self):
        arm = CLIENT.split("private func armTimeout(", 1)[1].split("private func finish(", 1)[0]
        self.assertRegex(arm, r"if case \.remote = entries\[token\]\?\.input, entries\[token\]\?\.firstFrame != true \{ return \}")

    def test_remote_reopen_deadline_does_not_expire_network_wait(self):
        reopen = CLIENT.split("private func reopen(", 1)[1].split("private func failRecovery(", 1)[0]
        self.assertRegex(reopen, r"if case \.remote = entry\.input \{ return \}")


if __name__ == "__main__":
    unittest.main()

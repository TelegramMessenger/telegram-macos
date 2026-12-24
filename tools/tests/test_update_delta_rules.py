import re
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SELECTION = REPO / "Telegram-Mac/updater/UpdateSelection.swift"
SETTINGS = REPO / "buildbox/swift-optimization.xcconfig"
ARCHIVE = REPO / "buildbox/archive-release.sh"
NOT_PROVEN = "TelegramUpdateDelta is Swift and was never started on macOS 10.13. Before Intel Macs are offered deltas, apply a real delta there with the Swift runtime inside the app, then change this test."
TOO_SLOW = "Without -O the update helper needs about 100 seconds for a delta that takes 4."


def delta_problems(source):
    problems = []
    guarded = 'if architecture == "arm64", allowsDelta, let delta = delta(enclosure,'
    if source.count(guarded) != 1 or len(re.findall(r"(?<!func )\bdelta\(", source)) != 1:
        problems.append("a delta is chosen without the arm64 check")
    if len(re.findall(r'\["sparkle:deltas"\]\s*=(?!=)', source)) != 1:
        problems.append("deltas are put into an update in more than one place")
    if set(re.findall(r'"(\w*Delta)\\\(', source)) != {"arm64Delta"}:
        problems.append("the feed has delta attributes for another architecture")
    if "let keepsUniversal = isTranslated" not in source or "if !keepsUniversal, " not in source or "return strippingNativeDeltas(item)" not in source:
        problems.append("a translated app or an unchanged update can keep its deltas")
    return problems


def slow_modules(settings):
    lines = {line.strip() for line in settings.splitlines()}
    return [name for name in ("UpdateDelta", "BoundedInflate") if f"TELEGRAM_SWIFT_OPTIMIZATION_{name} = -O" not in lines]


class UpdateDeltaRulesTests(unittest.TestCase):
    def test_deltas_are_only_offered_on_arm64(self):
        self.assertEqual(delta_problems(SELECTION.read_text()), [], NOT_PROVEN)

    def test_offering_deltas_elsewhere_is_noticed(self):
        source = SELECTION.read_text()
        for old, new in (
            ('if architecture == "arm64", allowsDelta', "if allowsDelta"),
            ('"arm64Delta\\(index)"', '"x86_64Delta\\(index)"'),
            ("return strippingNativeDeltas(item)", "return item"),
            ("let keepsUniversal = isTranslated", "let keepsUniversal = false"),
        ):
            self.assertIn(old, source)
            self.assertNotEqual(delta_problems(source.replace(old, new)), [])

    def test_the_helper_is_optimized_for_speed(self):
        self.assertEqual(slow_modules(SETTINGS.read_text()), [], TOO_SLOW)
        self.assertIn("-xcconfig buildbox/swift-optimization.xcconfig", ARCHIVE.read_text(), TOO_SLOW)

    def test_a_missing_optimization_is_noticed(self):
        settings = SETTINGS.read_text()
        for name in ("UpdateDelta", "BoundedInflate"):
            line = f"TELEGRAM_SWIFT_OPTIMIZATION_{name} = -O"
            self.assertEqual(slow_modules(settings.replace(line + "\n", "")), [name])
            self.assertEqual(slow_modules(settings.replace(line + "\n", line + "size\n")), [name])


if __name__ == "__main__":
    unittest.main()

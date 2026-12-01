import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

HERE = Path(__file__).parent
SCRIPT = HERE / "ship-gate.py"
spec = importlib.util.spec_from_file_location("ship_gate", SCRIPT)
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)

PLIST = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
\t<key>CFBundleShortVersionString</key>
\t<string>%s</string>
\t<key>CFBundleVersion</key>
\t<string>%d</string>
</dict>
</plist>
"""


def run(directory, *arguments):
    return subprocess.run(["git", "-C", str(directory)] + list(arguments), check=True, capture_output=True, text=True).stdout.strip()


class Repository:
    def __init__(self, root):
        self.root = Path(root)
        self.root.mkdir(parents=True, exist_ok=True)
        run(self.root, "init", "-q")
        run(self.root, "config", "user.name", "test")
        run(self.root, "config", "user.email", "test@example.com")

    def write(self, path, text):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)

    def commit(self, message, files=None, gitlinks=None):
        for path, text in (files or {}).items():
            self.write(path, text)
            run(self.root, "add", "-f", path)
        for path, sha in (gitlinks or {}).items():
            run(self.root, "update-index", "--add", "--cacheinfo", "160000,%s,%s" % (sha, path))
        run(self.root, "commit", "-q", "--allow-empty", "-m", message)
        return run(self.root, "rev-parse", "HEAD")


def baseline(repository):
    return repository.commit("Bump the build number to 100", {
        "Telegram-Mac/Info.plist": PLIST % ("13.2", 100),
        "TelegramShare/Info.plist": PLIST % ("13.2", 100),
        "packages/ChatUI/Package.swift": 'let deps = [("TGUIKit", "../TGUIKit")]\n',
        "packages/ChatUI/Sources/Chat.swift": "a",
        "packages/TGUIKit/Package.swift": '.package(name: "Colors", path: "../Colors"),\n// .package(name: "Old", path: "../Old")\n',
        "packages/TGUIKit/Sources/View.swift": "a",
        "packages/TGUIKit/Tests/ViewTests.swift": "a",
        "packages/Colors/Package.swift": "",
        "packages/Colors/Sources/Colors.swift": "a",
        "packages/Old/Sources/Old.swift": "a",
        "tools/agent-harness/Package.swift": 'let deps = [("TGUIKit", "../../packages/TGUIKit")]\n',
        "tools/agent-harness/Sources/App.swift": "a",
        "tools/agent-harness/README.md": "a",
        "docs/guide.md": "a",
        "buildbox/build-mac.sh": "a",
        "buildbox/harness.sh": "a",
    })


def decide(repository, app, state, environment=None, head="HEAD"):
    return gate.decide(app, str(repository.root), head, state, environment or {})


class ChangeDetectionTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.repository = Repository(self.directory.name)
        self.base = baseline(self.repository)
        self.state = {"commit": self.base, "build": 100}

    def tearDown(self):
        self.directory.cleanup()

    def bump(self, number, message=None):
        return self.repository.commit(message or "Bump the build number to %d" % number, {
            "Telegram-Mac/Info.plist": PLIST % ("13.2", number),
            "TelegramShare/Info.plist": PLIST % ("13.2", number),
        })

    def decisions(self, environment=None):
        return (decide(self.repository, "telegram", self.state, environment)["decision"],
                decide(self.repository, "dictator", {"commit": self.base}, environment)["decision"])

    def test_a_telegram_only_change_builds_only_telegram(self):
        self.repository.commit("chat", {"packages/ChatUI/Sources/Chat.swift": "b"})
        self.bump(101)
        self.assertEqual(self.decisions(), ("build", "skip"))

    def test_a_shared_package_builds_both(self):
        self.repository.commit("colors", {"packages/Colors/Sources/Colors.swift": "b"})
        self.bump(101)
        self.assertEqual(self.decisions(), ("build", "build"))
        result = decide(self.repository, "dictator", {"commit": self.base})
        self.assertEqual(result["paths"], ["packages/Colors/Sources/Colors.swift"])

    def test_a_dictator_only_change_skips_telegram_even_with_a_bump(self):
        self.repository.commit("agent", {"tools/agent-harness/Sources/App.swift": "b", "buildbox/harness.sh": "b"})
        self.bump(101)
        self.assertEqual(self.decisions(), ("skip", "build"))

    def test_docs_tests_and_commented_out_packages_build_nothing(self):
        self.repository.commit("docs", {
            "docs/guide.md": "b",
            "tools/agent-harness/README.md": "b",
            "packages/TGUIKit/Tests/ViewTests.swift": "b",
            "packages/Old/Sources/Old.swift": "b",
            "AGENTS.md": "b",
        })
        self.bump(101)
        self.assertEqual(self.decisions(), ("build", "skip"))
        self.assertEqual(decide(self.repository, "telegram", self.state)["paths"], ["packages/Old/Sources/Old.swift"])
        self.repository.commit("revert old", {"packages/Old/Sources/Old.swift": "a"})
        self.assertEqual(self.decisions(), ("skip", "skip"))

    def test_info_plist_changes_other_than_the_build_number_count(self):
        self.repository.commit("version", {"Telegram-Mac/Info.plist": PLIST % ("13.3", 101)})
        self.assertEqual(decide(self.repository, "telegram", self.state)["paths"], ["Telegram-Mac/Info.plist"])

    def test_an_unbumped_telegram_change_is_refused(self):
        self.repository.commit("chat", {"packages/ChatUI/Sources/Chat.swift": "b"})
        result = decide(self.repository, "telegram", self.state)
        self.assertEqual(result["decision"], "refuse")
        self.assertIn("bump the build number", result["reason"])

    def test_shared_build_setting_preserves_refusal_and_historical_versions(self):
        head = self.repository.commit("shared versions", {
            "Telegram-Mac/Info.plist": (PLIST % ("13.3", 100)).replace("<string>100</string>", "<string>$(CURRENT_PROJECT_VERSION)</string>"),
            "Telegram-Mac/common.xcconfig": "MARKETING_VERSION = 13.3\nCURRENT_PROJECT_VERSION = 100\n",
        })
        state = {"commit": head, "build": 100}
        self.repository.commit("chat", {"packages/ChatUI/Sources/Chat.swift": "b"})
        self.assertEqual(decide(self.repository, "telegram", state)["decision"], "refuse")
        self.repository.commit("bump", {"Telegram-Mac/common.xcconfig": "MARKETING_VERSION = 13.3\nCURRENT_PROJECT_VERSION = 101\n"})
        self.assertEqual(gate.bundle_build(str(self.repository.root), head), 100)
        self.assertEqual(decide(self.repository, "telegram", state)["decision"], "build")
        self.repository.commit("revert chat", {"packages/ChatUI/Sources/Chat.swift": "a"})
        self.assertEqual(decide(self.repository, "telegram", state)["decision"], "skip")
        self.repository.commit("release", {"Telegram-Mac/common.xcconfig": "MARKETING_VERSION = 13.4\nCURRENT_PROJECT_VERSION = 101\n"})
        self.assertEqual(decide(self.repository, "telegram", state)["decision"], "build")

    def test_variables_override_trailers_and_changes(self):
        self.repository.commit("docs", {"docs/guide.md": "b"})
        self.bump(101, "Bump the build number to 101\n\nSkip-Deploy: telegram")
        self.assertEqual(self.decisions({"DEPLOY_APPS": "all"}), ("build", "build"))
        self.assertEqual(self.decisions({"DEPLOY_APPS": "telegram"}), ("build", "skip"))
        self.repository.commit("chat", {"packages/ChatUI/Sources/Chat.swift": "b"})
        self.bump(102)
        self.assertEqual(self.decisions({"SKIP_APPS": "telegram, dictator"}), ("skip", "skip"))
        with self.assertRaises(gate.GateError):
            decide(self.repository, "telegram", self.state, {"DEPLOY_APPS": "telegarm"})

    def test_deploy_trailers_stay_until_the_app_publishes(self):
        forced = self.repository.commit("Redo the feed\n\nDeploy: dictator")
        self.repository.commit("later")
        self.assertEqual(self.decisions()[1], "build")
        self.assertIn("Deploy trailer", decide(self.repository, "dictator", {"commit": self.base})["reason"])
        self.assertEqual(decide(self.repository, "dictator", {"commit": forced})["decision"], "skip")

    def test_skip_trailers_only_count_on_the_pushed_commit(self):
        self.repository.commit("agent\n\nSkip-Deploy: dictator", {"tools/agent-harness/Sources/App.swift": "b"})
        self.assertEqual(self.decisions()[1], "skip")
        self.repository.commit("next")
        self.assertEqual(self.decisions()[1], "build")

    def test_prose_that_starts_with_deploy_is_not_a_request(self):
        self.repository.commit("Explain\n\nDeploy: the script now waits for the lock")
        self.assertEqual(self.decisions(), ("skip", "skip"))

    def test_published_newer_or_same_commits_skip(self):
        older = self.repository.commit("chat", {"packages/ChatUI/Sources/Chat.swift": "b"})
        newer = self.bump(101)
        self.assertEqual(decide(self.repository, "telegram", {"commit": newer, "build": 101}, head=newer)["decision"], "skip")
        self.assertEqual(decide(self.repository, "telegram", {"commit": newer, "build": 101}, head=older)["decision"], "skip")

    def test_missing_state_or_commit_builds(self):
        self.assertEqual(decide(self.repository, "dictator", None)["decision"], "build")
        result = decide(self.repository, "dictator", {"commit": "1" * 40})
        self.assertEqual(result["decision"], "build")
        self.assertIn("not in this checkout", result["reason"])

    def test_a_force_push_compares_content_not_history(self):
        run(self.repository.root, "checkout", "-q", "-b", "rewritten")
        self.repository.commit("same content, new history")
        published = self.repository.commit("chat", {"packages/ChatUI/Sources/Chat.swift": "b"})
        run(self.repository.root, "checkout", "-q", "-")
        self.repository.commit("chat again", {"packages/ChatUI/Sources/Chat.swift": "b"})
        self.assertEqual(decide(self.repository, "telegram", {"commit": published})["decision"], "skip")


class SubmoduleTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.repository = Repository(self.directory.name)
        self.sandbox = Repository(Path(self.directory.name) / "third-party/widget-sandbox")
        self.desktop = Repository(Path(self.directory.name) / "third-party/agent-desktop")
        self.sandbox_first = self.sandbox.commit("one", {"docs/sdk.md": "a", "engine/main.rs": "a"})
        self.desktop_first = self.desktop.commit("one", {"src/main.rs": "a", ".github/ci.yml": "a"})
        self.base = baseline(self.repository)
        self.base = self.repository.commit("submodules", gitlinks={
            "third-party/widget-sandbox": self.sandbox_first,
            "third-party/agent-desktop": self.desktop_first,
        })

    def tearDown(self):
        self.directory.cleanup()

    def decisions(self):
        return (decide(self.repository, "telegram", {"commit": self.base})["decision"],
                decide(self.repository, "dictator", {"commit": self.base})["decision"])

    def test_widget_sandbox_engine_changes_only_reach_telegram(self):
        moved = self.sandbox.commit("engine", {"engine/main.rs": "b"})
        self.repository.commit("bump sandbox", gitlinks={"third-party/widget-sandbox": moved})
        self.assertEqual(self.decisions(), ("build", "skip"))

    def test_widget_sandbox_docs_reach_dictator(self):
        moved = self.sandbox.commit("docs", {"docs/sdk.md": "b"})
        self.repository.commit("bump sandbox", gitlinks={"third-party/widget-sandbox": moved})
        self.assertEqual(self.decisions(), ("build", "build"))

    def test_agent_desktop_only_reaches_dictator_and_ignores_github(self):
        moved = self.desktop.commit("ci", {".github/ci.yml": "b"})
        self.repository.commit("bump desktop", gitlinks={"third-party/agent-desktop": moved})
        self.assertEqual(self.decisions(), ("skip", "skip"))
        moved = self.desktop.commit("code", {"src/main.rs": "b"})
        self.repository.commit("bump desktop", gitlinks={"third-party/agent-desktop": moved})
        self.assertEqual(self.decisions(), ("skip", "build"))

    def test_an_unknown_submodule_commit_builds(self):
        self.repository.commit("bump desktop", gitlinks={"third-party/agent-desktop": "2" * 40})
        result = decide(self.repository, "dictator", {"commit": self.base})
        self.assertEqual(result["decision"], "build")
        self.assertIn("has no commit", result["paths"][0])


class CommandLineTests(unittest.TestCase):
    def test_decide_record_and_base_through_the_state_file(self):
        with tempfile.TemporaryDirectory() as directory:
            repository = Repository(Path(directory) / "repo")
            baseline(repository)
            state = Path(directory) / "state"
            environment = dict(os.environ, CI_PROJECT_ID="7", CI_COMMIT_REF_NAME="beta", CI_PIPELINE_IID="40", CI_BUILD_LOG_DIR=str(Path(directory) / "logs"))
            environment.pop("DEPLOY_APPS", None)
            environment.pop("SKIP_APPS", None)

            def call(*arguments):
                return subprocess.run([sys.executable, "-I", str(SCRIPT), "--repository", str(repository.root), "--state-dir", str(state)] + list(arguments), env=environment, capture_output=True, text=True)

            self.assertEqual(call("decide", "telegram").returncode, 0)
            self.assertEqual(call("base", "telegram").stdout, "")
            self.assertEqual(call("record", "telegram", "--build", "100").returncode, 0)
            recorded = json.loads((state / "7/beta/telegram.json").read_text())
            self.assertEqual(recorded["build"], 100)
            self.assertEqual(call("base", "telegram").stdout.strip(), recorded["commit"])
            self.assertEqual(call("decide", "telegram").returncode, 10)
            repository.commit("chat", {"packages/ChatUI/Sources/Chat.swift": "b"})
            refused = call("decide", "telegram")
            self.assertEqual(refused.returncode, 2, refused.stdout + refused.stderr)
            self.assertTrue((Path(directory) / "logs/ship-gate-telegram.json").exists())
            call("record", "telegram", "--build", "99")
            self.assertEqual(json.loads((state / "7/beta/telegram.json").read_text())["build"], 100)
            self.assertEqual(len((state / "7/beta/telegram.log").read_text().splitlines()), 1)

    def test_a_skipped_build_lets_the_symbols_job_pass(self):
        with tempfile.TemporaryDirectory() as directory:
            environment = dict(os.environ, HOME=directory, TELEGRAM_SYMBOLS_ROOT=str(Path(directory) / "symbols"), CI_PROJECT_ID="7", CI_PIPELINE_ID="9", CI_JOB_ID="11")
            subprocess.run(["bash", str(HERE / "preserve-symbols.sh"), "skipped", directory, directory, "Beta"], env=environment, check=True, capture_output=True)
            result = subprocess.run(["bash", str(HERE / "symbols.sh"), "beta"], env=environment, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("skipped", result.stdout)
            self.assertFalse((Path(directory) / "telegram-build.lock").exists())


class RealRepositoryTests(unittest.TestCase):
    def test_dictator_compiles_tguikit_and_signal_kit(self):
        root = HERE.parent
        if not (root / "tools/agent-harness/Package.swift").exists() or gate.resolve(str(root), "HEAD") is None:
            self.skipTest("not in the Telegram checkout")
        directories, inner = gate.package_closure(str(root), "HEAD", gate.DICTATOR_ROOT)
        self.assertIn("packages/TGUIKit/", directories)
        self.assertIn("tools/agent-harness/", directories)
        self.assertIn("submodules/SSignalKit/", inner.get("submodules/telegram-ios", set()))
        self.assertNotIn("packages/ChatUI/", directories)


if __name__ == "__main__":
    unittest.main()

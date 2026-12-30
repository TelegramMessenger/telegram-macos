import json
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import sys
import tempfile
import textwrap
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
TGDOCS = ROOT / "tools/tgdocs/tgdocs"
sys.path.insert(0, str(ROOT / "tools/tgdocs"))
import tgdocs_core
import tgdocs_modules
import lint_deps

EVALS = [
    ("search", "where is the chat list row drawn", ["module/ChatListUI", "library/chatList", "FINDING_CODE/common-destinations"]),
    ("search", "how do I add a toggle to Settings General", ["how/add-a-setting-or-a-toggle-to-a-settings-page"]),
    ("search", "which package owns stickers search", ["module/EntertainmentUI", "library/stickerPanel"]),
    ("search", "fix a crash in ChatLoomHistoryRowMotion", ["how/fix-a-crash-or-bug-in-swift-code", "module/ChatUI", "START_HERE/proving-a-history-fix"]),
    ("search", "how do plugins get permissions", ["loom/plugins/permissions", "how/add-a-plugin-permission-or-capability"]),
    ("search", "how to add a Telegram API read for Loom", ["how/add-a-telegram-api-read-for-loom-import-telegram", "loom/engine/telegram-api"]),
    ("search", "where is the wallet engine", ["packages/WalletEngine/README", "module/WalletEngine"]),
    ("search", "how do I run ChatUI tests", ["how/run-a-packages-tests", "module/ChatUI", "START_HERE/proving-a-history-fix"]),
    ("search", "add a new string to Localizable.strings", ["how/add-or-change-a-string", "swift/LocalizationArchitecture"]),
    ("search", "symbolicate a crash report with dSYMs", ["CRASH_REPORTS", "how/fix-a-crash-from-a-crash-report"]),
    ("search", "add an XPC service to parse untrusted files", ["how/parse-untrusted-bytes-or-add-an-xpc-service", "START_HERE/10-untrusted-data-and-xpc-services"]),
    ("search", "create a new Swift package for a feature", ["how/add-a-package", "AGENTS/adding-a-feature"]),
    ("search", "profile chat scroll performance", ["how/profile-scrolling-or-a-slow-screen", "START_HERE/measuring", "START_HERE/8-performance-rules"]),
    ("search", "find a memory leak", ["how/find-a-memory-leak-or-growth", "swift/MemoryAndLifetimes"]),
    ("search", "land a change and push it", ["how/land-a-change", "START_HERE/11-landing"]),
    ("search", "ship a beta build", ["how/ship-a-beta", "SHIPPING_BETA"]),
    ("search", "call AccountContext from a package", ["how/reach-app-only-code-from-a-package-hooks-and-app-actions", "ARCHITECTURE/where-code-goes"]),
    ("search", "open another feature's screen without importing it", ["how/open-another-features-screen", "loom/screens/registry"]),
    ("search", "keys for rows in a lazy list", ["START_HERE/6-lists", "lang/lists"]),
    ("search", "modal content top inset", ["START_HERE/layout-traps", "loom/screens"]),
    ("search", "check macOS 10.13 availability locally", ["how/check-macos-1013-availability", "START_HERE/app-builds"]),
    ("search", "aiTools library functions", ["library/aiTools"]),
    ("search", "what is SharedCore", ["module/SharedCore", "ARCHITECTURE/layers"]),
    ("search", "live reload a loom screen with an override", ["loom/tools/live-reload", "how/fix-a-ui-bug-in-a-loom-screen", "START_HERE/the-loop-edit-the-loom-see-it-live"]),
    ("search", "Dictator add a tool the agent can call", ["dictator/CONTRIBUTING", "how/change-dictator-the-agent-harness"]),
    ("search", "analytics event naming rules", ["analytics/RULES", "how/add-an-analytics-event-or-screen"]),
    ("search", "HLS adaptive video playback", ["packages/HLSPlayback/README", "module/HLSPlayback"]),
    ("search", "add a new message kind to the chat history", ["how/add-a-message-kind-to-the-chat-history", "START_HERE/adding-a-message-kind"]),
    ("search", "where do icons in Loom screens come from", ["how/add-an-icon-or-image-for-a-loom-screen"]),
    ("search", "click and take a screenshot in the running app", ["loom/tools/dev-inspector", "how/drive-the-running-debug-app"]),
    ("search", "key value storage for a loom document", ["loom/engine/storage"]),
    ("search", "write a flow test for a screen", ["how/write-a-flow-test-for-a-screen", "START_HERE/7-testing"]),
    ("search", "decode images off the main thread", ["START_HERE/core-animation", "module/ImageDecodeXPC", "packages/ImageDecodeXPC/README"]),
    ("search", "crash recovery window after launch crash", ["CRASH_REPORTS", "module/FeatureScreensUI"]),
    ("search", "hosted view sublayers missing", ["START_HERE/9-common-bugs-and-how-to-avoid-them"]),
    ("search", "InputDataUI screen hosts", ["module/InputDataUI"]),
    ("where", "ChatLoomHistoryRowMotion", ["packages/ChatUI/Sources/ChatUI/ChatLoomHistoryRowMotion.swift"]),
    ("where", "Your Account is Frozen", ["FreezeAccount.Title", "passkeys.frozenaccount.loom"]),
    ("where", "settings.general", ["packages/SettingsUI/Sources/SettingsUI/Loom/settings.general.loom"]),
    ("where", "aiTools.setEnabled", ["TelegramLibraries.json", "LoomUIInstall.swift"]),
    ("where", "PasscodeCredentialHooks", ["packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI/PasscodeCredentialHooks.swift"]),
    ("where", "chatsurface:", ["ChatSurfaceRow.swift"]),
    ("module", "ChatUI", ["packages/ChatUI/Tests/run-tests.sh"]),
    ("module", "WalletEngine", ["packages/WalletEngine"]),
    ("how", "add a screen", ["how/add-a-screen-modal-or-panel"]),
    ("how", "fix a crash from a crash report", ["how/fix-a-crash-from-a-crash-report"]),
    ("how", "add a Loom library function", ["how/add-a-loom-library-function"]),
    ("how", "port a feature from telegram-ios", ["how/port-a-feature-from-telegram-ios"]),
    ("search", "port a feature from iOS", ["how/port-a-feature-from-telegram-ios", "PORTING_FROM_IOS"]),
    ("search", "translate an iOS spring animation to Loom", ["PORTING_FROM_IOS/translation-table", "PORTING_FROM_IOS/what-spring-really-is", "PORTING_FROM_IOS/how-ios-expresses-motion"]),
    ("search", "iOS plural string keys", ["PORTING_FROM_IOS/strings"]),
    ("search", "known iOS bugs not to copy", ["PORTING_FROM_IOS/known-ios-quirks", "PORTING_FROM_IOS/dont-port-bugs"]),
    ("search", "ios killswitch app configuration", ["PORTING_FROM_IOS/server-flags-and-limits"]),
]

IOS_EVALS = [
    ("Conversation.Pin", ["ChatInterfaceStateContextMenus.swift"], ["Message.Context.Pin"]),
    ("presentationData.strings.Conversation_StatusMembers", ["ChatListSearchListPaneNode.swift", "ContactListNode.swift"], ["Peer.Status.Member_other", "Members_other"]),
    ("FreezeAccount.Title", ["AccountFreezeInfoScreen.swift", "ChatListNoticeItem.swift"], ["passkeys.frozenaccount.loom"]),
    ("ChatMessageGiftBubbleContentNode", ["Chat/ChatMessageGiftBubbleContentNode/Sources/ChatMessageGiftBubbleContentNode.swift"], ["chat.history.drawn.service.gifts.loom", "ChatCompactGiftCodeCard"]),
    ("PeerInfoScreen", ["PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift"], ["packages/PeerInfoUI", "peer.info.page.loom"]),
    ("DataAndStorageSettingsController", ["Data and Storage/DataAndStorageSettingsController.swift"], ["settings.data_storage.loom"]),
    ("PremiumBoostLevelsScreen", ["PremiumUI/Sources/PremiumBoostLevelsScreen.swift"], ["packages/FeatureScreensUI", "packages/PremiumUI"]),
    ("star gift upgrade", ["Gifts/GiftViewScreen/Sources/"], ["packages/StarsUI"]),
    ("pinned message", ["ChatPinnedMessageTitlePanelNode.swift"], ["chat.header.pinned.loom", "chat.header.part.panelcontent.loom"]),
    ("translate messages", ["TranslateUI/Sources/"], ["packages/FeatureScreensUI", "chat.header.translate.loom"]),
    ("boost channel", ["PremiumBoostLevelsScreen.swift"], ["packages/FeatureScreensUI"]),
    ("story privacy", ["ShareWithPeersScreen.swift"], ["stories.privacy.loom"]),
    ("chat folders", ["ChatListFilterPresetController.swift"], ["settings.folders", "chatlist.folders.loom"]),
    ("passcode lock", ["PasscodeOptionsController.swift", "PasscodeUI/"], ["packages/FeatureScreensUI"]),
]


def ios_lines(query):
    import tgdocs_ios
    result = tgdocs_ios.ios(str(ROOT), query, tgdocs_core.modules_data())
    lines = []
    for section in result["sections"]:
        lines.extend(section["lines"])
    return lines


def ios_available():
    import tgdocs_ios
    return tgdocs_ios.locate(str(ROOT))[0] is not None


def evaluate_ios():
    rows = []
    for query, ios_expected, mac_expected in IOS_EVALS:
        started = time.perf_counter()
        result = subprocess.run([sys.executable, "-X", "utf8", str(TGDOCS), "ios", query], cwd=str(ROOT), stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        latency = time.perf_counter() - started
        lines = result.stdout.decode("utf-8", "replace").split("\n")
        ios_rank = next((n for n, line in enumerate((l for l in lines if "telegram-ios/" in l), 1) if any(e in line for e in ios_expected)), None)
        mac_rank = next((n for n, line in enumerate((l for l in lines if "telegram-ios/" not in l), 1) if any(e in line for e in mac_expected)), None)
        rows.append({"query": query, "ios": ios_rank, "mac": mac_rank, "latency": latency, "bytes": len(result.stdout), "exit": result.returncode})
    return rows


def ios_summary(rows):
    count = len(rows)
    latencies = sorted(row["latency"] for row in rows)
    return {
        "questions": count,
        "ios_found": sum(1 for row in rows if row["ios"] is not None) / count,
        "mac_found": sum(1 for row in rows if row["mac"] is not None) / count,
        "both_found": sum(1 for row in rows if row["ios"] is not None and row["mac"] is not None) / count,
        "latency_median_ms": round(statistics.median(latencies) * 1000, 1),
        "latency_max_ms": round(latencies[-1] * 1000, 1),
        "bytes_max": max(row["bytes"] for row in rows),
    }


def ranked_targets(command, query):
    if command == "search":
        index = tgdocs_core.load_index()
        hits, _ = tgdocs_core.score_sections(index, query, limit=8)
        return [index.sections[doc][0] for _, doc in hits]
    if command == "how":
        index = tgdocs_core.load_index()
        hits, _ = tgdocs_core.score_sections(index, query, kinds=("recipe",), limit=4)
        return [index.sections[doc][0] for _, doc in hits]
    if command == "where":
        import tgdocs_where
        result = tgdocs_where.where(str(ROOT), query, tgdocs_core.modules_data())
        lines = []
        for section in result["sections"]:
            lines.extend(section["lines"])
        return lines
    if command == "module":
        import tgdocs_modules
        data = tgdocs_core.modules_data()
        resolved = tgdocs_modules.resolve_module(data, query)
        if resolved is None:
            return []
        return [tgdocs_modules.render_card(tgdocs_modules.module_card(str(ROOT), data, resolved))]
    raise ValueError(command)


def matches(target, expected):
    return any(target == e or target.startswith(e + "/") or target.startswith(e + "~") or (e in target and ("/" in e or "." in e)) for e in expected)


def run_cli(command, query):
    started = time.perf_counter()
    result = subprocess.run([sys.executable, "-X", "utf8", str(TGDOCS), command, query], cwd=str(ROOT / "packages"), stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return time.perf_counter() - started, len(result.stdout), result.returncode


def evaluate(cli=True):
    tgdocs_core.load_index()
    rows = []
    for command, query, expected in EVALS:
        targets = ranked_targets(command, query)
        rank = next((position for position, target in enumerate(targets, 1) if matches(target, expected)), None)
        latency, size, code = run_cli(command, query) if cli else (0.0, 0, 0)
        rows.append({"command": command, "query": query, "rank": rank, "latency": latency, "bytes": size, "exit": code,
                     "top": targets[0][:90] if targets else ""})
    return rows


def summary(rows):
    count = len(rows)
    latencies = sorted(row["latency"] for row in rows)
    return {
        "questions": count,
        "hit@1": sum(1 for row in rows if row["rank"] == 1) / count,
        "hit@3": sum(1 for row in rows if row["rank"] is not None and row["rank"] <= 3) / count,
        "latency_median_ms": round(statistics.median(latencies) * 1000, 1),
        "latency_p95_ms": round(latencies[int(0.95 * (count - 1))] * 1000, 1),
        "bytes_median": int(statistics.median(row["bytes"] for row in rows)),
        "bytes_max": max(row["bytes"] for row in rows),
    }


class TgdocsLibraryDeclarationTests(unittest.TestCase):
    def test_only_declaration_names_supply_catalog_lines(self):
        import tgdocs_modules as modules

        catalog = r"""[{
  "metadata": [{"name": "library", "functions": [{"name": "first"}]}],
  "functions": [
    {"name": "first", "kind": "source", "access": "user", "summary": "Café: \"name\" and ]",
     "rules": {"name": "second"}},
    {"kind": "action", "access": "user", "summary": "update",
     "name": "second"}
  ],
  "summary": "test",
  "name": "library"
}]"""
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / modules.LIBRARIES_PATH
            path.parent.mkdir(parents=True)
            path.write_text(catalog, encoding="utf-8")
            library = modules.library_declarations(root)["library"]
        self.assertEqual(library["line"], 10)
        self.assertEqual([(f[0], f[5]) for f in library["functions"]], [("first", 4), ("second", 7)])


    def test_a_broken_library_catalog_is_reported_without_a_traceback(self):
        import tgdocs_modules as modules

        function = '{"name": "read", "kind": "source", "access": "user", "summary": "reads"}'
        cases = {
            "{": "not valid JSON",
            "\ufffd": "not valid JSON",
            "null": "expected a list of libraries, each with a name, a summary and functions",
            "{}": "expected a list of libraries, each with a name, a summary and functions",
            "[1]": "expected a list of libraries, each with a name, a summary and functions",
            "[{}]": "expected a list of libraries, each with a name, a summary and functions",
            '[{"name": "library", "summary": "test"}]': "expected a list of libraries, each with a name, a summary and functions",
            '[{"name": "library", "summary": "test", "functions": [{"name": "read"}]}]': "expected a list of libraries, each with a name, a summary and functions",
            '[{"name": 1, "summary": "test", "functions": []}]': "expected a list of libraries, each with a name, a summary and functions",
            '[{"name": "library", "summary": "test", "functions": [%s]}]' % function.replace('"reads"', "5"): "expected a list of libraries, each with a name, a summary and functions",
            '[{"name": "library", "summary": "test", "functions": [%s]}]' % function.replace('"summary"', '"parameters": 5, "summary"'): "expected a list of libraries, each with a name, a summary and functions",
        }
        for catalog, reason in cases.items():
            with self.subTest(catalog=catalog), tempfile.TemporaryDirectory() as root:
                path = Path(root) / modules.LIBRARIES_PATH
                path.parent.mkdir(parents=True)
                path.write_text(catalog, encoding="utf-8")
                (Path(root) / "Telegram-Mac/packages-integration/hooks").mkdir(parents=True)
                (Path(root) / "AGENTS.md").write_text("# Agents\n", encoding="utf-8")
                for command in (["reindex"], ["where", "library.read"]):
                    result = subprocess.run([sys.executable, "-X", "utf8", str(TGDOCS), *command], cwd=root, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                    self.assertEqual(result.returncode, 2)
                    self.assertEqual(result.stdout, b"")
                    self.assertEqual(result.stderr.decode("utf-8"), "tgdocs: %s: %s\n" % (modules.LIBRARIES_PATH, reason))
                self.assertFalse((Path(root) / ".build/tgdocs/modules.marshal").exists())


class TgdocsManifestTests(unittest.TestCase):
    def targets(self, manifest):
        parsed = tgdocs_modules.parse_manifest(str(ROOT), str(ROOT / "packages/Example/Package.swift"), textwrap.dedent(manifest))
        self.assertEqual(len({target["name"] for target in parsed["targets"]}), len(parsed["targets"]))
        return {target["name"]: target for target in parsed["targets"]}

    def test_target_dependencies_follow_conditions_shared_lists_and_labels(self):
        targets = self.targets("""\
            #if os(macOS)
            let deps: [(String, String)] = [("Shared", "../Shared")]
            let common: [Target.Dependency] = ["Core", .product(name: "LoomUI", package: "Loom")]
            let package = Package(name: "Example", targets: [
                .target(name: "Core"),
                .testTarget(name: "CoreTests", dependencies: ["Core"]),
                .target(name: "Example", dependencies: common + [
                    .product(name: "Decoder", package: "Decoder", condition: .when(platforms: [.macOS])),
                    "Native",
                ] + deps.map { .product(name: $0.0, package: $0.0) }, path: "Sources/Main"),
            ])
            #else
            let package = Package(name: "Example", targets: [
                .target(name: "Example", path: "Sources/Portable"),
                .testTarget(name: "PortableTests", dependencies: ["Example"]),
            ])
            #endif
            """)
        self.assertEqual({name: target["deps"] for name, target in targets.items()}, {
            "Core": [], "CoreTests": ["Core"], "Example": ["Core", "LoomUI", "Decoder", "Native", "Shared"], "PortableTests": ["Example"]})
        self.assertEqual({name: target["path"] for name, target in targets.items()}, {
            "Core": "packages/Example/Sources/Core", "CoreTests": "packages/Example/Tests/CoreTests",
            "Example": "packages/Example/Sources/Main", "PortableTests": "packages/Example/Tests/PortableTests"})

    def test_a_manifest_with_a_function_keeps_its_targets(self):
        targets = self.targets("""\
            func flags() -> [String] { ["-O"] }
            let package = Package(name: "Example", targets: [
                .target(name: "Core"),
                .testTarget(name: "CoreTests", dependencies: ["Core"]),
            ])
            """)
        self.assertEqual(targets["CoreTests"]["deps"], ["Core"])
        self.assertEqual(targets["CoreTests"]["path"], "packages/Example/Tests/CoreTests")

    def test_every_package_matches_lint_deps(self):
        for package in lint_deps.Graph(str(ROOT)).packages.values():
            found = {target["name"]: target["deps"] for target in tgdocs_modules.parse_manifest(str(ROOT), package.manifest)["targets"]}
            for target in package.targets.values():
                if target.kind != "plugin":
                    with self.subTest(package=package.name, target=target.name):
                        self.assertEqual(found[target.name], list(dict.fromkeys(dep.name for dep in target.dependencies)))


class TgdocsRecipeRankingTests(unittest.TestCase):
    def test_matching_recipe_survives_the_general_candidate_limit(self):
        def section(doc_id, kind, title, text):
            return dict(id=doc_id, title=title, path=doc_id + ".md", line=1,
                        kind=kind, prior=1, text=text, keys="")

        sections = [section("guide/%d" % i, "guide", "Restart", "Restart the app.") for i in range(401)]
        sections.append(section("how/recover", "recipe", "Recover a session", "Restart the service."))
        sections.append(section("how/install", "recipe", "Install a package", "Build a package."))
        postings, lengths = tgdocs_core.build_postings(sections)
        index = tgdocs_core.Index({"sections": [tgdocs_core.pack_section(s) for s in sections],
                                   "postings": postings, "lengths": lengths})

        def hits(kinds):
            ranked, _ = tgdocs_core.score_sections(index, "restart", kinds=kinds, limit=4)
            return [index.sections[doc][0] for _, doc in ranked]

        self.assertEqual([doc.split("/")[0] for doc in hits(None)], ["guide"] * 4)
        self.assertEqual(hits(("recipe",)), ["how/recover"])
        self.assertEqual(hits(("library",)), [])


class TgdocsWordFormTests(unittest.TestCase):
    def test_forms_of_a_word_share_a_term(self):
        for forms in (("setting", "settings"), ("binding", "bindings", "bind"), ("crash", "crashes", "crashed", "crashing"),
                      ("switch", "switches", "switching"), ("class", "classes"), ("box", "boxes"), ("fix", "fixes"),
                      ("cache", "caches", "caching"), ("index", "indexes", "indexed"), ("query", "queries"), ("string", "strings")):
            with self.subTest(forms=forms):
                self.assertEqual(len({tgdocs_core.stem(form) for form in forms}), 1)
        for word in ("status", "this", "class", "speed", "address"):
            self.assertEqual(tgdocs_core.stem(word), word)

    def test_every_stop_word_is_dropped_and_every_synonym_is_reached(self):
        for word in tgdocs_core.STOP:
            self.assertEqual(tgdocs_core.query_terms(word)[0], [], word)
        for word, synonyms in tgdocs_core.SYNONYMS.items():
            terms, expanded = tgdocs_core.query_terms(word)
            found = {term for term, _ in terms + expanded}
            self.assertLessEqual({tgdocs_core.stem(synonym) for synonym in synonyms}, found, word)

    def test_plural_queries_find_the_same_sections(self):
        index = tgdocs_core.load_index()
        for one, many in (("crash", "crashes"), ("setting", "settings"), ("binding", "bindings")):
            first, second = ([doc for _, doc in tgdocs_core.score_sections(index, query, limit=5)[0]] for query in (one, many))
            self.assertGreaterEqual(len(set(first) & set(second)), 4, (one, many))


class TgdocsEvalTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        subprocess.run([sys.executable, "-X", "utf8", str(TGDOCS), "search", "warm"], cwd=str(ROOT), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        cls.rows = evaluate()
        cls.summary = summary(cls.rows)

    def test_hit_rates(self):
        misses = [(row["command"], row["query"], row["top"]) for row in self.rows if row["rank"] is None or row["rank"] > 3]
        self.assertGreaterEqual(self.summary["hit@3"], 0.9, misses)
        self.assertGreaterEqual(self.summary["hit@1"], 0.7, misses)

    def test_latency_and_size(self):
        self.assertLess(self.summary["latency_median_ms"], 400, self.summary)
        self.assertLessEqual(self.summary["bytes_max"], 16000, self.summary)

    def test_exit_codes(self):
        self.assertEqual([row for row in self.rows if row["exit"] != 0], [])


@unittest.skipUnless(ios_available(), "telegram-ios is not checked out")
class TgdocsIosEvalTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        subprocess.run([sys.executable, "-X", "utf8", str(TGDOCS), "ios", "warm"], cwd=str(ROOT), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        cls.rows = evaluate_ios()
        cls.summary = ios_summary(cls.rows)

    def test_porting_questions_find_both_sides(self):
        misses = [row for row in self.rows if row["ios"] is None or row["mac"] is None]
        self.assertGreaterEqual(self.summary["both_found"], 0.85, misses)
        self.assertEqual(self.summary["ios_found"], 1.0, misses)

    def test_bounded_and_fast(self):
        self.assertLess(self.summary["latency_median_ms"], 1500, self.summary)
        self.assertLessEqual(self.summary["bytes_max"], 9000, self.summary)

    def test_string_key_maps_plural_forms(self):
        lines = ios_lines("Conversation_StatusMembers")
        self.assertTrue(any("Conversation.StatusMembers_3_10" in line and "_one and _other" in line for line in lines), lines)

    def test_json_shape(self):
        result = subprocess.run([sys.executable, "-X", "utf8", str(TGDOCS), "ios", "Conversation.Pin", "--json"], cwd=str(ROOT), stdout=subprocess.PIPE, check=True)
        value = json.loads(result.stdout)
        self.assertEqual(value["kinds"], ["ios string"])
        self.assertTrue(value["ios_root"])


class TgdocsIosWithoutCheckoutTests(unittest.TestCase):
    def run_without_ios(self, query):
        environment = dict(os.environ, TGDOCS_IOS="none")
        return subprocess.run([sys.executable, "-X", "utf8", str(TGDOCS), "ios", query], cwd=str(ROOT), stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=environment)

    def test_degrades_to_the_macos_half(self):
        result = self.run_without_ios("FreezeAccount.Title")
        text = result.stdout.decode()
        self.assertIn("telegram-ios is not checked out", text)
        self.assertIn("passkeys.frozenaccount.loom", text)
        self.assertEqual(result.returncode, 0)

    def test_feature_words_still_find_macos_screens(self):
        text = self.run_without_ios("story privacy").stdout.decode()
        self.assertIn("stories.privacy.loom", text)


    def test_ios_lookup_keeps_unicode_paths_with_git_quoting_enabled(self):
        from unittest.mock import patch
        import tgdocs_ios
        with tempfile.TemporaryDirectory() as root, patch.object(os, "environ", dict(os.environ, TGDOCS_IOS=root)):
            def git(*args):
                subprocess.run(["git", "-C", root, *args], check=True)

            git("init", "-q")
            git("config", "core.quotePath", "true")
            git("config", "grep.column", "true")
            strings = Path(root, tgdocs_ios.IOS_STRINGS)
            strings.parent.mkdir(parents=True)
            strings.touch()
            folder = "submodules/Пример"
            Path(root, folder).mkdir(parents=True)
            file = folder + "/Panel.swift"
            guide = folder + "/AGENTS.md"
            screen = "Экран.loom"
            Path(root, file).write_text("class Panel { let text = strings.Panel_Title }")
            Path(root, guide).touch()
            Path(root, screen).write_text('Text(l10n("Panel.Title"))')
            git("add", ".")
            data = tgdocs_ios.load(root, cache=False)
            self.assertEqual(data["files"], [file])
            self.assertEqual(data["guides"], [guide])
            lines, _ = tgdocs_ios.declaration_lines(data, "Panel")
            self.assertTrue(lines[0].startswith("submodules/telegram-ios/" + file + ":1:class Panel"))
            self.assertEqual(tgdocs_ios.files_using_prefix(data, "Panel"), [(1, file)])
            self.assertTrue(tgdocs_ios.mac_users(root, ["Panel.Title"])[0].startswith(screen + "  "))


class TgdocsPipeTests(unittest.TestCase):
    def run_piped(self, script, *args, data=b""):
        return subprocess.run([sys.executable, "-B", str(script), *args], cwd=ROOT, input=data,
                              env=dict(os.environ, PYTHONIOENCODING="ascii:strict"),
                              stdout=subprocess.PIPE, check=True, timeout=120).stdout.decode("utf-8")

    def test_search_json_preserves_unicode_query(self):
        query = "flow test Привет 📋"
        result = self.run_piped(TGDOCS, "search", query, "--json")
        self.assertEqual(json.loads(result)["query"], query)

    def test_mcp_round_trips_unicode_id(self):
        request = {"jsonrpc": "2.0", "id": "Привет 📋", "method": "ping"}
        data = (json.dumps(request, ensure_ascii=False) + "\n").encode("utf-8")
        result = self.run_piped(TGDOCS.with_name("tgdocs_mcp.py"), data=data)
        self.assertEqual(json.loads(result), {"jsonrpc": "2.0", "id": request["id"], "result": {}})


class TgdocsMcpServerTests(unittest.TestCase):
    def session(self, *messages, env=None):
        config = json.loads((ROOT / ".mcp.json").read_text())["mcpServers"]["tgdocs"]
        data = "".join(json.dumps(message) + "\n" for message in messages).encode()
        result = subprocess.run([config["command"]] + config["args"], input=data, stdout=subprocess.PIPE, cwd=str(ROOT / "packages"), env=env, timeout=120)
        return {reply.get("id"): reply for reply in map(json.loads, result.stdout.decode().splitlines())}

    def test_config_skips_a_python3_that_cannot_run(self):
        with tempfile.TemporaryDirectory() as folder:
            for name, script in (("python3", "exit 49"), ("python", 'exec "%s" "$@"' % Path(sys.executable).as_posix())):
                launcher = Path(folder, name)
                launcher.write_bytes(("#!/bin/sh\n" + script + "\n").encode("utf-8"))
                launcher.chmod(0o755)
            env = dict(os.environ, PATH=folder + os.pathsep + os.environ["PATH"])
            replies = self.session({"jsonrpc": "2.0", "id": 1, "method": "ping"}, env=env)
        self.assertEqual(replies, {1: {"jsonrpc": "2.0", "id": 1, "result": {}}})

    def test_ping_requires_object_params_when_present(self):
        ping = {"jsonrpc": "2.0", "method": "ping"}
        invalid = [False, 0, "", [], None]
        replies = self.session(
            *(dict(ping, id=i, params=value) for i, value in enumerate(invalid)),
            dict(ping, id=10), dict(ping, id=11, params={}),
        )
        for i in range(len(invalid)):
            self.assertEqual(replies[i]["error"]["code"], -32602)
        self.assertEqual(replies[10]["result"], {})
        self.assertEqual(replies[11]["result"], {})

    def test_initialize_list_and_call(self):
        replies = self.session(
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "test", "version": "0"}}},
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {"jsonrpc": "2.0", "id": 2, "method": "tools/list"},
            {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "where", "arguments": {"query": "settings.general"}}},
            {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "how", "arguments": {"task": "add a screen"}}},
            {"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "search", "arguments": {}}},
            {"jsonrpc": "2.0", "id": 6, "method": "unknown/method"},
        )
        self.assertEqual(replies[1]["result"]["protocolVersion"], "2025-06-18")
        self.assertEqual({tool["name"] for tool in replies[2]["result"]["tools"]}, {"search", "show", "how", "module", "modules", "where", "ios"})
        self.assertIn("settings.general.loom", replies[3]["result"]["content"][0]["text"])
        self.assertFalse(replies[3]["result"]["isError"])
        self.assertIn("loom new screen", replies[4]["result"]["content"][0]["text"])
        self.assertTrue(replies[5]["result"]["isError"])
        self.assertEqual(replies[6]["error"]["code"], -32601)
        self.assertNotIn(None, replies)

    def test_positive_search_limit_and_show_page(self):
        for name, args, key in (("search", {"query": "linux"}, "limit"), ("show", {"id": "START_HERE"}, "page")):
            with self.subTest(tool=name):
                invalid = [0, -1, 1.5, True, False, None, "2", [], {}]
                cases = [{**args, key: value} for value in invalid] + [args, {**args, key: 1}, {**args, key: 1.0}]
                replies = self.session(*(
                    {"jsonrpc": "2.0", "id": i, "method": "tools/call", "params": {"name": name, "arguments": case}}
                    for i, case in enumerate(cases)
                ))
                for i in range(len(invalid)):
                    self.assertEqual(replies[i]["error"]["code"], -32602)
                    self.assertIn(key, replies[i]["error"]["message"])
                for i in range(len(invalid), len(cases)):
                    self.assertFalse(replies[i]["result"]["isError"])

    def test_invalid_params_and_flag_like_queries(self):
        replies = self.session(
            {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "nope", "arguments": {}}},
            {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": [1, 2]},
            {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "search", "arguments": {"query": "--json"}}},
        )
        self.assertEqual(replies[1]["error"]["code"], -32602)
        self.assertEqual(replies[2]["error"]["code"], -32602)
        self.assertNotIn('"hits"', replies[3]["result"]["content"][0]["text"])


class TgdocsPageTests(unittest.TestCase):
    def test_short_section_bodies_are_indexed_without_a_blank_line(self):
        for heading, value in [("## Status", "OK"), ("## Status", "Да"), ("### Status", "1")]:
            for gap in ("\n", "\n\n"):
                with self.subTest(heading=heading, value=value, gap=gap):
                    body = heading + gap + value
                    sections = tgdocs_core.markdown_sections(body, "doc", "test.md", "guide", 1)
                    self.assertEqual([(s["id"], s["text"]) for s in sections], [("doc/status", body)])

    def test_empty_sections_do_not_consume_a_heading_id(self):
        body = "## Status ########\n \t\n## Status\nReady"
        sections = tgdocs_core.markdown_sections(body, "doc", "test.md", "guide", 1)
        self.assertEqual([(s["id"], s["line"]) for s in sections], [("doc/status", 3)])

    def test_example_fences_do_not_create_sections_or_hide_the_next_heading(self):
        for opening, example, closing in [("````md", "```", "````"), ("~~~", "```", "~~~~"), ("```", "```swift", "```")]:
            with self.subTest(example=example):
                text = f"# Guide\n## First\n{opening}\n{example}\n## Sample\n{closing}\n## Last\nBody"
                sections = tgdocs_core.markdown_sections(text, "guide", "guide.md", "guide", 1)
                self.assertIn("guide/last", [section["id"] for section in sections])
                self.assertNotIn("guide/sample", [section["id"] for section in sections])

    def test_numeric_heading_suffixes_do_not_shadow_other_sections(self):
        for headings, expected in [
            (["Run", "Run-1", "Run", "Run"], ["run", "run-1", "run-2", "run-3"]),
            (["Run", "Run", "Run-1", "Run-1"], ["run", "run-1", "run-1-1", "run-1-2"]),
        ]:
            with self.subTest(headings=headings):
                body = "\n".join("## %s\nStep %d" % (title, i) for i, title in enumerate(headings))
                sections = tgdocs_core.markdown_sections(body, "doc", "test.md", "guide", 1)
                postings, lengths = tgdocs_core.build_postings(sections)
                index = tgdocs_core.Index({"sections": [tgdocs_core.pack_section(s) for s in sections],
                                           "postings": postings, "lengths": lengths})
                for i, slug in enumerate(expected):
                    self.assertEqual(tgdocs_core.resolve_show(index, "doc/" + slug), i)

    def test_long_lines_keep_their_tail_and_fit_the_byte_limit(self):
        limit = tgdocs_core.PAGE_BYTES
        for line in ("a" * (2 * limit) + "tail", "猫" * 4000, "x" * (limit - 1) + "🐈end", " " * limit + "end"):
            with self.subTest(length=len(line)):
                pages = tgdocs_core.page_split(line)
                self.assertEqual("".join(pages), line)
                self.assertTrue(all(len(page.encode("utf-8")) <= limit for page in pages))

    def test_long_line_between_short_lines(self):
        line = "x" * tgdocs_core.PAGE_BYTES
        self.assertEqual(tgdocs_core.page_split("before\n" + line + "\nafter"), ["before", line, "after"])

    def test_line_lookup_starts_at_the_first_fragment_of_a_long_line(self):
        line = "start" + "猫" * tgdocs_core.PAGE_BYTES + "end"
        sections = tgdocs_core.markdown_sections("before\n" + line + "\nafter", "doc", "test.md", "guide", 1)
        postings, lengths = tgdocs_core.build_postings(sections)
        index = tgdocs_core.Index({"sections": [tgdocs_core.pack_section(s) for s in sections],
                                   "postings": postings, "lengths": lengths})
        start = tgdocs_core.resolve_show(index, "test.md:2")
        after = tgdocs_core.resolve_show(index, "test.md:3")
        self.assertTrue(sections[start]["text"].startswith("start"))
        self.assertTrue(sections[after]["text"].endswith("end\nafter"))
        self.assertEqual(tgdocs_core.resolve_show(index, "doc~3"), 2)

    def test_blank_lines_at_a_page_boundary_count_once(self):
        for blanks in (1, 2, 3):
            with self.subTest(blanks=blanks):
                body = "a" * (tgdocs_core.PAGE_BYTES - 2) + "\n" * (blanks + 1) + "next"
                pages = tgdocs_core.markdown_sections(body, "doc", "test.md", "guide", 1)
                self.assertEqual([(p["line"], p["text"]) for p in pages[1:]], [(blanks + 2, "next")])

    def test_show_preserves_tildes_in_document_names(self):
        from unittest.mock import patch

        sections = tgdocs_core.markdown_sections("# Setup\n\n## Install\n\nExample", "setup~windows",
                                                 "docs/setup~windows.md", "guide", 1)
        for name in ("notes", "notes~2"):
            body = "x" * (tgdocs_core.PAGE_BYTES + 1) if name == "notes~2" else "short"
            sections.extend(tgdocs_core.markdown_sections(body, name, name + ".md", "guide", 1))
        postings, lengths = tgdocs_core.build_postings(sections)
        index = tgdocs_core.Index({"sections": [tgdocs_core.pack_section(s) for s in sections],
                                   "postings": postings, "lengths": lengths})
        with patch.object(tgdocs_core, "load_index", return_value=index), patch.object(tgdocs_core, "emit_json") as emit:
            for args, expected, following in [
                (["docs/setup~windows.md:3"], "setup~windows/install", None),
                (["notes"], "notes", None),
                (["notes~2"], "notes~2", "notes~2~2"),
                (["notes~2", "2"], "notes~2~2", None),
                (["notes~2~2"], "notes~2~2", None),
            ]:
                with self.subTest(args=args):
                    self.assertEqual(tgdocs_core.command_show(args, True), 0)
                    result = emit.call_args.args[0]
                    self.assertEqual((result["id"], result["next"]), (expected, following))

    def test_renamed_heading_pages_do_not_shadow_literal_document_ids(self):
        sections = tgdocs_core.markdown_sections("## Windows\n" + "x" * tgdocs_core.PAGE_BYTES,
                                                 "setup", "docs/setup.md", "guide", 1)
        for name in ("setup/windows", "setup/windows-1~2"):
            sections.extend(tgdocs_core.markdown_sections("Intro", name, "docs/" + name + ".md", "guide", 1))
        tgdocs_core.disambiguate_section_ids(sections)
        self.assertEqual([s["id"] for s in sections],
                         ["setup/windows-2", "setup/windows-2~2", "setup/windows", "setup/windows-1~2"])

    def test_page_start_lines_remember_consumed_positions(self):
        prefix = "a" * 80
        body = "## Demo\n" + prefix + "X" * 4000 + "\n" + prefix + "Y" * 4000
        sections = tgdocs_core.markdown_sections(body, "doc", "test.md", "guide", 1)
        self.assertEqual([(s["id"], s["line"]) for s in sections], [("doc/demo", 1), ("doc/demo~2", 3)])
        self.assertIn("X" * 10, sections[0]["text"])
        self.assertNotIn("Y" * 10, sections[0]["text"])
        self.assertIn("Y" * 10, sections[1]["text"])


class TgdocsNestedDocsCacheTests(unittest.TestCase):
    def setup_docs(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        for folder in ("packages", "tools", "Telegram-Mac/packages-integration/hooks", "docs/setup"):
            (root / folder).mkdir(parents=True)
        (root / "AGENTS.md").touch()

        def run(*args):
            return json.loads(subprocess.check_output([sys.executable, "-B", str(TGDOCS), *args, "--json"], cwd=root))

        return root, run

    def test_literal_page_filename_keeps_existing_page_links(self):
        root, run = self.setup_docs()
        guide = "docs/setup.md"
        nested = "docs/setup/windows~2.md"
        body = "## Windows\n" + "x" * (tgdocs_core.PAGE_BYTES * 2)
        (root / guide).write_text(body, encoding="utf-8")
        ids = ["setup/windows", "setup/windows~2", "setup/windows~3"]
        before = [run("show", key) for key in ids]
        self.assertEqual([page["next"] for page in before], ids[1:] + [None])
        (root / nested).write_text("# Literal\ncactusprobe", encoding="utf-8")
        hit = run("search", "cactusprobe")["hits"][0]
        self.assertEqual(hit["path"], nested)
        self.assertNotIn(hit["id"], ids)
        self.assertEqual(run("show", hit["id"])["path"], nested)
        self.assertEqual(run("show", nested)["id"], hit["id"])
        self.assertEqual([run("show", key) for key in ids], before)
        self.assertEqual(run("show", ids[0], "2"), before[1])

    def test_heading_and_nested_document_keep_distinct_page_ids(self):
        root, run = self.setup_docs()
        guide = "docs/setup.md"
        nested = "docs/setup/windows.md"
        filler = "\n\n" + "x" * (tgdocs_core.PAGE_BYTES - 10)
        (root / guide).write_text("# Setup\n## Windows\norchidprobe" + filler + "\n## Windows-1\nReserved", encoding="utf-8")
        (root / nested).write_text("# Windows\ncactusprobe" + filler, encoding="utf-8")
        for query, path in (("orchidprobe", guide), ("cactusprobe", nested)):
            with self.subTest(path=path):
                hit = run("search", query)["hits"][0]
                self.assertEqual(hit["path"], path)
                first = run("show", hit["id"])
                self.assertEqual(first["path"], path)
                self.assertIn(query, first["text"])
                self.assertEqual(run("show", f"{path}:{hit['line']}"), first)
                second = run("show", hit["id"], "2")
                self.assertEqual(second["path"], path)
                self.assertEqual(run("show", first["next"]), second)
                self.assertIsNone(second["next"])
        self.assertIn("Reserved", run("show", "setup/windows-1")["text"])

    def test_new_nested_documents_invalidate_cached_index(self):
        import shutil

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "packages").mkdir()
            (root / "Telegram-Mac" / "packages-integration" / "hooks").mkdir(parents=True)
            (root / "AGENTS.md").write_text("# Test repository\n", encoding="utf-8")
            tool = root / "tools" / "tgdocs"
            shutil.copytree(TGDOCS.parent, tool)
            shutil.copy(TGDOCS.parents[1] / "lint_deps_manifest.py", tool.parent)
            cases = (
                ("packages/Loom/docs/nested/guide.md", "loom-repo/nested/guide", "quartzvesper"),
                ("tools/agent-harness/docs/nested/guide.md", "dictator/nested/guide", "saffronpiper"),
                ("tools/example/nested/README.md", "tools/example/nested/README", "cobaltwren"),
            )
            for path, _, _ in cases:
                (root / path).parent.mkdir(parents=True, exist_ok=True)

            def search(query):
                result = subprocess.run([sys.executable, "-B", str(tool / "tgdocs"), "search", query, "--json"],
                                        cwd=root, capture_output=True, text=True)
                self.assertIn(result.returncode, (0, 1), result.stderr)
                return [hit["id"].replace(os.sep, "/") for hit in json.loads(result.stdout)["hits"]]

            for path, doc_id, query in cases:
                with self.subTest(path=path):
                    self.assertEqual(search(query), [])
                    document = root / path
                    document.write_text("# Guide\n\n" + query + "\n", encoding="utf-8")
                    self.assertIn(doc_id, search(query))
                    document.unlink()
                    self.assertEqual(search(query), [])


class TgdocsGrepTests(unittest.TestCase):
    def test_limit_stops_a_live_writer(self):
        import tgdocs_where
        code = "import time; print('first'); print('second', flush=True); time.sleep(10)"
        with subprocess.Popen([sys.executable, "-c", code], stdout=subprocess.PIPE) as process:
            started = time.monotonic()
            self.assertEqual(tgdocs_where.collect([(process, 1, "")]), [(["first"], True)])
            self.assertLess(time.monotonic() - started, 5)

    def test_timeout_stops_a_silent_writer(self):
        import tgdocs_where
        from unittest.mock import patch
        with subprocess.Popen([sys.executable, "-c", "import time; time.sleep(10)"], stdout=subprocess.PIPE) as process:
            with patch.object(tgdocs_where, "GREP_TIMEOUT_SECONDS", 0.2):
                started = time.monotonic()
                self.assertEqual(tgdocs_where.collect([(process, 1, "")]), [([], False)])
                self.assertLess(time.monotonic() - started, 5)


class TgdocsImplementationTests(unittest.TestCase):
    def implementations(self, function):
        import tgdocs_modules as modules
        import tgdocs_where

        catalog = [{"name": "library", "summary": "test", "functions": [
            {"name": "read", "kind": "source", "access": "app", "summary": "shared", "appData": "libraryRead"},
            {"name": "openRow", "kind": "action", "access": "app", "summary": "screen", "appData": "libraryRow", "host": "library.screen"},
            {"name": "colors", "kind": "source", "access": "app", "summary": "unhandled", "appData": "colors"},
        ]}]
        files = {
            modules.LIBRARIES_PATH: json.dumps(catalog, indent=1),
            "packages/TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataAccountBackend.swift": "\n".join([
                "case .other(let id, title: let title), .libraryRead(let peer): read(peer)",
                "case .libraryReader: break",
                "case .openColors: hooks.profile?.perform(call, .colors)",
            ]),
            "packages/LibraryUI/Sources/LibraryUI/LibrarySession.swift": "case .libraryRow(let id): open(id)\ncase .colors: break\n",
            "packages/LibraryUI/Tests/LibraryUITests/LibraryTests.swift": 'libraries.implementSource("library.read") { nil }\n',
        }
        with tempfile.TemporaryDirectory() as root:
            for name, text in files.items():
                path = Path(root) / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text, encoding="utf-8")
            subprocess.run(["git", "init", "-q", root], check=True)
            subprocess.run(["git", "-C", root, "add", "."], check=True)
            data = {"libraries": modules.library_declarations(root)}
            sections = tgdocs_where.library_result(root, data, "library." + function)
        return [":".join(line.split(":", 2)[:2]).rsplit("/", 1)[1]
                for section in sections if section["title"] == "Implementation (Swift)" for line in section["lines"]]

    def test_shared_function_shows_its_backend_case_before_test_doubles(self):
        self.assertEqual(self.implementations("read"), ["LoomAppDataAccountBackend.swift:1", "LibraryTests.swift:1"])

    def test_screen_function_shows_the_case_in_its_screen_package(self):
        self.assertEqual(self.implementations("openRow"), ["LibrarySession.swift:1"])

    def test_name_used_outside_the_case_pattern_is_not_an_implementation(self):
        self.assertEqual(self.implementations("colors"), [])


class TgdocsCommandTests(unittest.TestCase):
    def test_typed_action_keys(self):
        swift = 'static var open: Self { .init("old.open") }\nstatic var get: AppAction<(Bool) -> Void, Signal<Int64?, NoError>> { .init("new.get") }'
        self.assertEqual(tgdocs_modules.APP_ACTION.findall(swift), [("open", "old.open"), ("get", "new.get")])

    def run_json(self, *args):
        result = subprocess.run([sys.executable, "-X", "utf8", str(TGDOCS), *args, "--json"], cwd=str(ROOT / "docs"), stdout=subprocess.PIPE, check=True)
        return json.loads(result.stdout)

    def test_recipe_and_nested_guide_paths(self):
        recipe = self.run_json("how", "add a screen")["recipe"]
        self.assertEqual(recipe["id"], "how/add-a-screen-modal-or-panel")
        path = "docs/loom/design/guidelines.md"
        for spelling in {path, str(Path(path))}:
            with self.subTest(path=spelling):
                guide = self.run_json("show", spelling + ":1")
                self.assertEqual(guide["id"], "loom/design/guidelines")
                self.assertEqual(guide["path"], path)

    def test_where_finds_typed_library_implementation(self):
        result = self.run_json("where", "shareExtension.accounts")
        implementations = next(section["lines"] for section in result["sections"]
                               if section["title"] == "Implementation (Swift)")
        self.assertTrue(any("TelegramShare/ShareExtensionLoomLibrary.swift:" in line
                            and ".bind.shareExtension.accounts" in line
                            for line in implementations), implementations)

    def test_where_and_module_identify_declared_bound_classes(self):
        path = "packages/SettingsUI/Sources/SettingsUI/DeveloperPreferences.swift"
        binding = "SettingsUI.DeveloperPreferences"
        card = self.run_json("module", "SettingsUI")
        self.assertIn({"name": "developer", "binding": binding, "path": path}, card["bound_libraries"])
        lines = [line for section in self.run_json("where", "developer")["sections"] for line in section["lines"]]
        self.assertIn(f"Bound class: {binding} ({path})", lines)
        method = self.run_json("where", "developer.set")
        self.assertFalse(any("Bound class:" in line for section in method["sections"] for line in section["lines"]))

    def test_binding_paths_are_target_qualified_and_unambiguous(self):
        import tgdocs_modules
        def module(name, paths):
            return {"name": name, "targets": [{"name": name, "path": name}],
                    "types": [("Page", "class", "internal", path, 1) for path in paths]}

        modules = {"First": module("First", ["First/A.swift"]), "Second": module("Second", ["Second/A.swift", "Second/B.swift"])}
        libraries = {"one": {"binding": "First.Page"}, "two": {"binding": "Second.Page"},
                     "missing": {"binding": "First.Other"}, "legacy": {}}
        self.assertEqual(tgdocs_modules.bound_classes({"modules": modules}, libraries), {"one": ("First", "First/A.swift")})

    def test_bound_class_lookup_refreshes_after_source_edits(self):
        import tgdocs_modules
        import tgdocs_where
        with tempfile.TemporaryDirectory() as root:
            package = Path(root, "packages/SettingsUI")
            target = package / "Sources/SettingsUI"
            target.mkdir(parents=True)
            files = ("Package.swift", "Sources/SettingsUI/DeveloperPreferences.swift", "Sources/SettingsUI/DeveloperAppReset.swift")
            for name in files:
                (package / name).write_bytes((ROOT / "packages/SettingsUI" / name).read_bytes())
            source = target / "DeveloperAppReset.swift"
            text = source.read_text()
            path = "packages/SettingsUI/Sources/SettingsUI/DeveloperPreferences.swift"
            data = {"modules": {"SettingsUI": tgdocs_modules.scan_package(root, str(package))},
                    "libraries": {"developer": {"binding": "SettingsUI.DeveloperPreferences", "line": 1,
                                                "symbol": "developer", "summary": "", "functions": []}}}
            for body, expected in [(text, True), (text + "\n// Unrelated edit\n", True),
                                   (text + "\nclass DeveloperPreferences {}\n", False), (text, True)]:
                source.write_text(body)
                previous = data["modules"]["SettingsUI"]["stamp"]
                os.utime(source, ns=(previous + 1_000_000_000, previous + 1_000_000_000))
                where = tgdocs_where.library_result(root, data, "developer")
                self.assertEqual(any(path in line for section in where for line in section["lines"]), expected)
                card = tgdocs_modules.module_card(root, data, ("SettingsUI", None))
                self.assertEqual([lib["path"] for lib in card["bound_libraries"]], [path] if expected else [])

    def test_where_typed_bindings_use_exact_names_and_keep_legacy_bindings(self):
        import tgdocs_where
        with tempfile.TemporaryDirectory() as root:
            subprocess.run(["git", "init", "-q", root], check=True)
            source = Path(root, "Bindings.swift")
            source.write_text(
                'libraries.bind.example.accounts { _ in }\n'
                'libraries.bind.example.accountsExtra { _ in }\n'
                'libraries.bind.example.accounts_old { _ in }\n'
                'libraries.implementSource("example.accounts") { _, _, _ in }\n',
                encoding="utf-8",
            )
            subprocess.run(["git", "-C", root, "add", "--", source.name], check=True)
            data = {"libraries": {"example": {"functions": [
                ("accounts", "", "source", "app", "", 1, "", "")
            ]}}}
            sections = tgdocs_where.library_result(root, data, "example.accounts")
            implementations = next(section["lines"] for section in sections
                                   if section["title"] == "Implementation (Swift)")
            self.assertEqual(implementations, [
                "Bindings.swift:1:libraries.bind.example.accounts { _ in }",
                'Bindings.swift:4:libraries.implementSource("example.accounts") { _, _, _ in }',
            ])

    def test_where_resolves_module_from_equivalent_paths(self):
        import tgdocs_where
        with tempfile.TemporaryDirectory() as root:
            data = {"modules": {name: {"path": "packages/" + name} for name in ("One", "Two")}}
            for name in data["modules"]:
                Path(root, "packages", name).mkdir(parents=True)
            relative = "packages/Two/Example.swift"
            source = Path(root, relative)
            source.write_text("struct Example {}\n", encoding="utf-8")
            for path in (relative, "./" + relative, str(source), "packages/One/../Two/Example.swift"):
                with self.subTest(path=path):
                    result = tgdocs_where.where(root, path + ":1", data)
                    lines = result["sections"][0]["lines"]
                    self.assertEqual(lines[0], path + ":1  (module Two; tgdocs module Two)")
                    self.assertIn("1> struct Example {}", lines[1])

    def test_where_names_the_module_of_a_linked_package(self) -> None:
        import tgdocs_where
        with tempfile.TemporaryDirectory() as root, tempfile.TemporaryDirectory() as checkout:
            Path(checkout, "Example.swift").write_text("struct Example {}\n", encoding="utf-8")
            Path(root, "packages").mkdir()
            try:
                Path(root, "packages/Loom").symlink_to(checkout, target_is_directory=True)
            except (OSError, NotImplementedError) as error:
                self.skipTest(str(error))
            data = {"modules": {"Loom": {"path": "packages/Loom"}}}
            for path in ("packages/Loom/Example.swift", os.path.join("packages", "Loom", "Example.swift"), str(Path(root, "packages/Loom/Example.swift"))):
                with self.subTest(path=path):
                    lines = tgdocs_where.where(root, path, data)["sections"][0]["lines"]
                    self.assertEqual(lines, [path + "  (module Loom; tgdocs module Loom)"])

    def test_where_keeps_unicode_paths_for_module_and_accessor_lookups(self):
        import tgdocs_where
        with tempfile.TemporaryDirectory() as root:
            subprocess.run(["git", "init", "-q", root], check=True)
            subprocess.run(["git", "-C", root, "config", "core.quotePath", "true"], check=True)
            subprocess.run(["git", "-C", root, "config", "grep.column", "true"], check=True)
            package = "packages/Пример"
            path = package + "/Sources/Example/Strings+Example.swift"
            source = Path(root, path)
            source.parent.mkdir(parents=True)
            source.write_text('enum LocalText {\n    static var title: String { lookup(key: "Page.Title") }\n}\n', encoding="utf-8")
            subprocess.run(["git", "-C", root, "add", "--", path], check=True)
            data = {"modules": {"Example": {"path": package}}}
            result = tgdocs_where.identifier_result(root, data, "LocalText")
            self.assertEqual(result[0]["lines"], [path + ":1:enum LocalText {"])
            self.assertIn("module Example", result[1]["lines"][0])
            self.assertEqual(tgdocs_where.accessor_usages(root, "Page.Title"), [(path, "LocalText.title")])

    def test_where_finds_localization_accessors_in_share_and_checked_out_harness(self):
        import tgdocs_where
        with tempfile.TemporaryDirectory() as tmp:
            root, harness = Path(tmp, "main"), Path(tmp, "harness")
            for repo in (root, harness):
                subprocess.run(["git", "init", "-q", str(repo)], check=True)
            package = Path("Packages/Example/Sources/Example")
            for directory, target in ((root / "TelegramShare", "TelegramShare"), (harness / package, "Example")):
                directory.mkdir(parents=True)
                (directory / ("Strings+" + target + ".swift")).write_text(
                    'enum L {\n    enum page {\n        static var title: String { lookup(key: "Page.Title") }\n    }\n}\n',
                    encoding="utf-8")
                (directory / "View.swift").write_text("print(L.page.title)\n", encoding="utf-8")
            subprocess.run(["git", "-C", str(harness), "add", "."], check=True)
            subprocess.run(["git", "-C", str(harness), "-c", "user.name=Fixture", "-c", "user.email=fixture@example.test",
                            "commit", "-qm", "fixture"], check=True)
            subprocess.run(["git", "-C", str(root), "add", "TelegramShare"], check=True)
            subprocess.run(["git", "-C", str(root), "-c", "protocol.file.allow=always", "submodule", "add", "-q",
                            str(harness), "tools/agent-harness"], check=True)
            sections = {s["title"]: s["lines"] for s in tgdocs_where.key_result(str(root), "Page.Title", "Title")}
            lines = sections.get("Swift accessors and usages", [])
            for path, target in (("TelegramShare", "TelegramShare"), ("tools/agent-harness/" + package.as_posix(), "Example")):
                with self.subTest(path=path):
                    self.assertIn(f"L.page.title  (generated in {path}/Strings+{target}.swift)", lines)
                    self.assertIn(f"    {path}/View.swift:1:print(L.page.title)", lines)

    def test_where_matches_whole_swift_accessors_before_limiting_usages(self):
        import tgdocs_where
        with tempfile.TemporaryDirectory() as root:
            subprocess.run(["git", "init", "-q", root], check=True)
            directory = Path(root, "Telegram-Mac")
            directory.mkdir()
            (directory / "Strings+Telegram.swift").write_text(
                'enum L {\n    enum modal {\n'
                '        static func send() -> String { lookup(key: "Modal.Send") }\n'
                '        static var `set`: String { lookup(key: "Modal.Set") }\n'
                '    }\n}\n', encoding="utf-8")
            (directory / "View.swift").write_bytes(
                b"print(L.modal.sendLater())\r\n" * 5 + b"print(XL.modal.send())\r\n"
                b"print(L.modal.send())\r\nprint(L.modal.`set`)\r\n")
            subprocess.run(["git", "-C", root, "add", "Telegram-Mac"], check=True)

            for key, name, usage in [("Modal.Send", "send", "7:print(L.modal.send())"),
                                     ("Modal.Set", "`set`", "8:print(L.modal.`set`)")]:
                with self.subTest(key=key):
                    sections = {s["title"]: s["lines"] for s in tgdocs_where.key_result(root, key, "")}
                    self.assertEqual(sections.get("Swift accessors and usages"), [
                        "L.modal.%s  (generated in Telegram-Mac/Strings+Telegram.swift)" % name,
                        "    Telegram-Mac/View.swift:" + usage,
                    ])

    def test_utf8_bom_in_heading_and_preview(self):
        import tgdocs_where
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "demo.md"
            path.write_bytes("# Title\nBody\ufefftext".encode("utf-8-sig"))
            text = tgdocs_core.read_text(path)
            sections = list(tgdocs_core.markdown_sections(text, "demo", path.name, "guide", 1))
            preview = tgdocs_where.path_result(root, {"modules": {}}, "demo.md:1")
            with self.subTest("index"):
                self.assertEqual(sections[0]["title"], "Title")
            with self.subTest("preview"):
                self.assertEqual(preview[0]["lines"][1:], ["    1> # Title", "    2  Body\ufefftext"])

    def test_where_utf16_previews(self):
        import tempfile
        import tgdocs_where
        cases = [
            ("utf8.txt", "first\r\nsecond\r\nthird\r\n".encode("utf-8"), "second"),
            ("le.txt", "first\r\nsecond\r\nthird\r\n".encode("utf-16"), "second"),
            ("be.txt", b"\xfe\xff" + "first\r\nsecond\r\n".encode("utf-16-be"), "second"),
            ("blank.txt", "first\nsecond\n".encode("utf-16-le"), ""),
            ("blankbe.txt", b"\xfe\xff" + "first\nsecond\n".encode("utf-16-be"), ""),
        ]
        with tempfile.TemporaryDirectory() as root:
            for name, data, text in cases:
                path = Path(root) / name
                if name.startswith("blank"):
                    raw = data
                    if name == "blank.txt":
                        raw = b"\xff\xfe" + raw
                    path.write_bytes(raw)
                    result = tgdocs_where.path_result(root, {"modules": {}}, "%s:3" % name)
                    self.assertEqual(result[0]["lines"][3].strip(), "3>")
                    continue
                path.write_bytes(data)
                result = tgdocs_where.path_result(root, {"modules": {}}, "%s:2" % name)
                lines = result[0]["lines"]
                self.assertEqual(lines[2], "    2> " + text)
                self.assertNotIn("\r", "\n".join(lines))
                self.assertNotIn("\x00", "\n".join(lines))
                if "utf8" not in name:
                    self.assertTrue(any("first" in line for line in lines), lines)

    def test_where_escaped_swift_declaration(self):
        import tgdocs_where
        with tempfile.TemporaryDirectory() as root:
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            Path(root, "Example.swift").write_text(
                "enum Mode {\n    case `default`\n    case defaultValue\n}\nlet mode = Mode.default\n"
            )
            subprocess.run(["git", "add", "Example.swift"], cwd=root, check=True)
            result = tgdocs_where.identifier_result(root, {"modules": {}}, "default")
            self.assertEqual(result[0]["title"], "Declarations of default")
            self.assertEqual(result[0]["lines"], ["Example.swift:2:    case `default`"])

    def test_where_objective_c_declarations(self):
        import tgdocs_where
        with tempfile.TemporaryDirectory() as root:
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            for name in ("App", "Kit"):
                Path(root, name).mkdir()
            Path(root, "App/Host.m").write_text("@class Missing;\n@class Sample;\n", encoding="utf-8")
            Path(root, "Kit/Sample.h").write_text(
                "@interface Sample : NSObject\n@end\ntypedef NS_ENUM(NSInteger, SampleKind) {\n"
                "typedef NS_OPTIONS(NSUInteger, SampleFlags) {\n", encoding="utf-8"
            )
            subprocess.run(["git", "add", "App", "Kit"], cwd=root, check=True)
            data = {"modules": {name: {"path": name} for name in ("App", "Kit")}}
            for name, line in (
                ("Sample", "Kit/Sample.h:1:@interface Sample : NSObject"),
                ("SampleKind", "Kit/Sample.h:3:typedef NS_ENUM(NSInteger, SampleKind) {"),
                ("SampleFlags", "Kit/Sample.h:4:typedef NS_OPTIONS(NSUInteger, SampleFlags) {"),
            ):
                with self.subTest(name):
                    result = tgdocs_where.identifier_result(root, data, name)
                    self.assertEqual(result[0]["title"], "Declarations of " + name)
                    self.assertEqual(result[0]["lines"], [line])
                    self.assertEqual(result[1]["lines"][0], "module Kit (tgdocs module Kit)")
            with self.subTest("Missing"):
                result = tgdocs_where.identifier_result(root, data, "Missing")
                self.assertEqual(result[0]["title"], "No declaration found; mentions")

    def test_where_literal_flags(self):
        for query, expected in [("--changed", "tgcheck"), ("-skipPackagePluginValidation", "run-tests.sh")]:
            result = self.run_json("where", query)
            self.assertTrue(result["found"], query)
            self.assertIn("text", result["kinds"], query)
            text = "\n".join(line for section in result["sections"] for line in section["lines"])
            self.assertIn(expected, text, query)
            self.assertIn(query, text, query)

    def test_where_finds_visible_text_with_quotes_and_line_breaks(self):
        visible = 'Are you sure you want to delete all message history and leave "%@"?\n\nThis action cannot be undone.'
        escaped = visible.replace('"', '\\"').replace("\n", "\\n")
        for query in (visible, visible.split("\n")[0], escaped, escaped.split("?")[0]):
            with self.subTest(query):
                result = self.run_json("where", query)
                self.assertEqual(result["kinds"], ["ui text"])
                self.assertEqual(result["sections"][0]["title"], "String key PeerInfo.Confirm.DeleteChat")

    def test_where_root_file_line(self):
        result = self.run_json("where", "CONTRIBUTING.md:1")
        self.assertEqual(result["kinds"], ["path"])
        lines = result["sections"][0]["lines"]
        self.assertEqual(lines[0], "CONTRIBUTING.md:1")
        self.assertEqual(lines[1].strip(), "1> " + (ROOT / "CONTRIBUTING.md").read_text(encoding="utf-8").splitlines()[0])

    def test_where_file_line_with_spaces(self):
        import tgdocs_where
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "Sources" / "Test File.swift"
            path.parent.mkdir()
            path.write_text("first\nsecond\n", encoding="utf-8")
            result = tgdocs_where.where(root, "Sources/Test File.swift:2", {"modules": {}})
            self.assertEqual(result["kinds"], ["path"])
            self.assertEqual(result["sections"][0]["lines"][2].strip(), "2> second")

    def test_plural_keys_are_found_in_loom_documents(self):
        import tgdocs_ios
        import tgdocs_where
        with tempfile.TemporaryDirectory() as root:
            subprocess.run(["git", "init", "-q", root], check=True)
            path = "packages/Example/Sources/Example/Loom/example.loom"
            source = Path(root, path)
            source.parent.mkdir(parents=True)
            source.write_text('Text(l10nPlural("Example.Comments", count))\nText(l10nPlural("Example.CommentsHidden", count))\n', encoding="utf-8")
            subprocess.run(["git", "-C", root, "add", "--", path], check=True)
            for key in ("Example.Comments_ZeroValueHolder", "Example.Comments_one", "Example.Comments_other"):
                with self.subTest(key):
                    section = tgdocs_where.key_result(root, key, "%d Comments")[1]
                    self.assertEqual(section, {"title": "Used in .loom", "lines": [path + ':1:Text(l10nPlural("Example.Comments", count))']})
                    self.assertEqual(tgdocs_ios.mac_users(root, [key]), [path + "  (1 of the keys; screen)"])

    def test_search_invalid_options(self):
        invalid = [[], ["abc"], ["-1"], ["--limit", "2"]]
        for option, cases in (("--limit", invalid + [["0"]]), ("--budget", invalid)):
            for args in cases:
                with self.subTest(option=option, args=args):
                    command = [sys.executable, str(TGDOCS), "search", "flow", "--json", option, *args]
                    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
                    self.assertEqual(result.returncode, 2)
                    self.assertEqual(result.stdout, "")
                    self.assertIn(option, result.stderr)
                    self.assertNotIn("Traceback", result.stderr)

    def test_search_options(self):
        value = self.run_json("search", "--limit", "1", "flow test", "--budget", "8")
        self.assertEqual(len(value["hits"]), 1)
        self.assertIn("clipped", value["top"]["text"])
        value = self.run_json("flow test", "--budget", "0")
        self.assertTrue(value["top"]["text"].startswith("\n… (clipped"))

    def test_search_json_shape(self):
        value = self.run_json("search", "flow test")
        self.assertTrue(value["hits"])
        for key in ("id", "title", "path", "line", "excerpt"):
            self.assertIn(key, value["hits"][0])
        self.assertLessEqual(len(value["top"]["text"].encode()), tgdocs_core.DEFAULT_BUDGET + 200)

    def test_show_pages(self):
        value = self.run_json("show", "STATE_MACHINES")
        self.assertLessEqual(len(value["text"].encode()), tgdocs_core.PAGE_BYTES + 200)
        guide = ROOT / "docs/START_HERE.md"
        heading = "## 9. Common bugs and how to avoid them"
        line = guide.read_text(encoding="utf-8").splitlines().index(heading) + 1
        value = self.run_json("show", "docs/START_HERE.md:%s" % line)
        self.assertEqual(value["id"], "START_HERE/9-common-bugs-and-how-to-avoid-them")

    def test_swift_testing_targets_without_xctest_classes(self):
        for package, target in [("TelegramMediaImages", "VideoThumbnailTimingTests"), ("ChatModeTypes", "PreviewRangesTests")]:
            with self.subTest(package=package):
                tests = {test["target"]: test for test in self.run_json("module", package)["tests"]}
                self.assertIn(target, tests)
                self.assertEqual(tests[target]["classes"], [])
                self.assertIn("--filter " + target, tests[target]["run"])

    def test_module_card_fields(self):
        card = self.run_json("module", "PeerInfoUI")
        self.assertIn("profile.groupsincommon", [screen["id"] for screen in card["screens"]])
        self.assertTrue(card["tests"])
        card = self.run_json("module", "TelegramMedia")
        self.assertIn("videoTrim", [library["name"] for library in card["libraries"]])
        card = self.run_json("module", "FeatureScreensUI")
        self.assertTrue(any(hook["name"] == "PasscodeCredentialHooks" and hook["installed_at"] for hook in card["hooks"]))

    def test_named_hook_installers_are_indexed(self):
        with tempfile.TemporaryDirectory() as root:
            hooks_dir = Path(root, "Telegram-Mac/packages-integration/hooks")
            hooks_dir.mkdir(parents=True)
            Path(root, "Telegram-Mac/app").mkdir(parents=True)
            (hooks_dir / "AppActionsInstall.swift").write_text(
                "func installAll() {\n"
                "    StarsHooks.installPurchaseAppActions()\n"
                "    BoostHooks.installFeatureInfoAction()\n"
                "}\n",
                encoding="utf-8",
            )
            installers = tgdocs_modules.scan_app(root)["installers"]
            self.assertEqual(installers["StarsHooks"], ["Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift", 2])
            self.assertEqual(installers["BoostHooks"], ["Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift", 3])

    def test_new_package_readme_invalidates_cached_module_and_search_index(self):
        from unittest.mock import patch
        with tempfile.TemporaryDirectory() as root:
            package = Path(root, "packages/Example")
            package.mkdir(parents=True)
            (package / "Package.swift").write_text('let package = Package(name: "Example")')
            Path(root, "Telegram-Mac/packages-integration/hooks").mkdir(parents=True)
            Path(root, "tools").mkdir()
            with patch.multiple(tgdocs_core, ROOT=root, CACHE_DIR=os.path.join(root, ".cache"), _modules_cache=None, _index=None):
                index = tgdocs_core.build_index()
                modules = tgdocs_core.modules_data()
                self.assertTrue(tgdocs_core.signature_fresh(index["signature"]))
                (package / "README.md").write_text("# Example\n\nPortable sample.\n")
                self.assertFalse(tgdocs_core.signature_fresh(modules["signature"]))
                self.assertFalse(tgdocs_core.signature_fresh(index["signature"]))
                tgdocs_core._modules_cache = None
                refreshed = tgdocs_core.load_index()
                self.assertIsNotNone(refreshed.section("packages/Example/README"))
                self.assertEqual(tgdocs_core.modules_data()["modules"]["Example"]["readme"], "packages/Example/README.md")

    def test_loom_readmes_have_distinct_show_ids(self):
        from unittest.mock import patch
        with tempfile.TemporaryDirectory() as root, patch.object(tgdocs_core, "ROOT", root):
            loom = Path(root, "packages/Loom")
            (loom / "docs").mkdir(parents=True)
            (loom / "README.md").write_text("# Loom")
            (loom / "docs/README.md").write_text("# Loom documentation")
            (loom / "docs/layout.md").touch()
            ids = {Path(path).as_posix(): key for path, key, _, _ in tgdocs_core.doc_sources()}
            self.assertEqual(ids["packages/Loom/README.md"], "loom-repo/README")
            self.assertEqual(ids["packages/Loom/docs/README.md"], "loom-repo/docs/README")
            self.assertEqual(ids["packages/Loom/docs/layout.md"], "loom-repo/layout")

    def test_every_recipe_path_exists(self):
        import tgdocs_lint
        problems = tgdocs_lint.lint(str(ROOT), ["docs/HOW_TO.md", "docs/ARCHITECTURE.md", "docs/FINDING_CODE.md", "docs/CRASH_REPORTS.md", "AGENTS.md", "docs/START_HERE.md", "docs/PORTING_FROM_IOS.md"])
        self.assertEqual(problems, [])


class TgdocsShowPathTests(unittest.TestCase):
    def show(self, target: str, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run([sys.executable, "-X", "utf8", "-X", "int_max_str_digits=4300", "-B",
                               str(TGDOCS), "show", target, *args, "--json"],
                              cwd=ROOT / "docs", capture_output=True, encoding="utf-8")

    def test_show_rejects_invalid_page_numbers(self) -> None:
        for label, page in (("word", "banana"), ("zero", "0"), ("negative", "-1"),
                            ("superscript", "²"), ("too many digits", "9" * 5000)):
            with self.subTest(page=label):
                result = self.show("docs/START_HERE.md", page)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertEqual(result.stdout, "")
                self.assertEqual(result.stderr, "tgdocs show: page requires a positive decimal integer\n")

    def test_show_keeps_default_and_explicit_pages(self) -> None:
        target = "loom/engine/performance"
        for suffix, args in (("", ()), ("", ("1",)), ("~2", ("02",)), ("~2", ("٢",))):
            with self.subTest(args=args):
                result = self.show(target, *args)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(result.stdout)["id"], target + suffix)
        direct = self.show(target + "~2")
        self.assertEqual(direct.returncode, 0, direct.stderr)
        self.assertEqual(json.loads(direct.stdout)["id"], target + "~2")

    def test_show_reports_missing_page(self) -> None:
        result = self.show("docs/START_HERE.md", "999")
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertEqual(result.stderr, "START_HERE has no page 999\n")

    def test_show_editor_paths(self):
        path = Path("docs/START_HERE.md")
        heading = "## 9. Common bugs and how to avoid them"
        line = (ROOT / path).read_text(encoding="utf-8").splitlines().index(heading) + 1
        sections = (
            ("", "START_HERE", 1),
            (f":{line}", "START_HERE/9-common-bugs-and-how-to-avoid-them", line),
        )
        spellings = [str(ROOT / path), "./" + path.as_posix(), "docs/../" + path.as_posix()]
        alternate = ROOT / "DOCS/START_HERE.MD"
        if os.name == "nt" and alternate.exists() and alternate.samefile(ROOT / path):
            spellings.extend([str(alternate), "./DOCS/START_HERE.MD"])
        for spelling in spellings:
            for suffix, section_id, expected_line in sections:
                target = spelling + suffix
                with self.subTest(target=target):
                    result = self.show(target)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    value = json.loads(result.stdout)
                    self.assertEqual(value["id"], section_id)
                    self.assertEqual(value["path"], path.as_posix())
                    self.assertEqual(value["line"], expected_line)

    def test_show_unknown_path_keeps_original_spelling(self):
        target = "./docs/../docs/NOT_INDEXED.md:5"
        result = self.show(target)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(f"Unknown id {target!r}.", result.stderr)

    @unittest.skipUnless(ROOT.drive, "requires Windows drive paths")
    def test_show_path_on_another_drive(self):
        drive = "D:" if ROOT.drive.upper() == "C:" else "C:"
        path = Path(drive + "\\") / ROOT.relative_to(ROOT.anchor) / "docs/START_HERE.md"
        target = f"{path}:5"
        result = self.show(target)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(f"Unknown id {target!r}.", result.stderr)


class TgdocsLintTests(unittest.TestCase):
    def test_lint_respects_nested_markdown_fence_markers(self):
        sys.path.insert(0, str(ROOT / "tools/tgdocs"))
        import tgdocs_lint
        doc = "~~~~\n```\n[in](missing1.md)\n~~~~\n[out](missing2.md)\n"
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "sample.md"
            path.write_text(doc, encoding="utf-8")
            problems = tgdocs_lint.lint(folder, ["sample.md"])
        self.assertEqual([(p["line"], p["message"]) for p in problems], [(5, "broken link: missing2.md")])

    def test_ignored_uses_nul_delimited_git_check_ignore_for_unicode(self):
        sys.path.insert(0, str(ROOT / "tools/tgdocs"))
        import tgdocs_lint
        from unittest.mock import patch
        unicode_path = "docs/тест/.DS_Store"
        fake = subprocess.CompletedProcess(["git"], 0, stdout=unicode_path.encode("utf-8") + b"\0")
        with patch("subprocess.run", return_value=fake) as run:
            found = tgdocs_lint.ignored(str(ROOT), [unicode_path])
        self.assertIn("-z", run.call_args.args[0])
        self.assertEqual(run.call_args.kwargs["input"], unicode_path.encode("utf-8") + b"\0")
        self.assertEqual(found, {unicode_path})


class TgdocsShowTests(unittest.TestCase):
    def test_show_honors_explicit_first_page_and_rejects_huge_line_number(self):
        sys.path.insert(0, str(ROOT / "tools/tgdocs"))
        import io
        import tgdocs_core
        from unittest.mock import patch
        sections = tgdocs_core.markdown_sections("a" * 8001, "notes", "docs/notes.md", "guide", 1)
        rows = [(s["id"], s["title"], s["path"], s["line"], s.get("kind", "guide"), "", s["text"]) for s in sections]
        index = tgdocs_core.Index({
            "sections": rows,
            "postings": {"terms": "", "offsets": b"\0" * 8, "ids": b"", "weights": b""},
            "lengths": b"\0" * (4 * len(rows)),
        })
        out = io.StringIO()
        with patch.object(tgdocs_core, "load_index", return_value=index), patch.object(sys, "stdout", out):
            code = tgdocs_core.command_show(["notes~2", "1"], True)
        self.assertEqual(code, 0)
        payload = json.loads(out.getvalue())
        self.assertEqual((payload["id"], payload["next"]), ("notes", "notes~2"))

        err = io.StringIO()
        with patch.object(sys, "stderr", err):
            code = tgdocs_core.command_show(["docs/notes.md:" + "9" * 5000], True)
        self.assertEqual(code, 2)
        self.assertIn("line requires", err.getvalue())


class TgdocsCacheWriteTests(unittest.TestCase):
    def checkout(self, root):
        catalog = Path(root) / tgdocs_modules.LIBRARIES_PATH
        catalog.parent.mkdir(parents=True)
        catalog.write_text("[]", encoding="utf-8")
        (Path(root) / "Telegram-Mac/packages-integration/hooks").mkdir(parents=True)
        (Path(root) / "docs").mkdir()
        (Path(root) / "docs/HOW_TO.md").write_text("# How\n\n## Paint a fence\n\nUse the green paint.\n", encoding="utf-8")
        (Path(root) / "AGENTS.md").write_text("# Agents\n", encoding="utf-8")

    def run_tgdocs(self, root, *command):
        return subprocess.run([sys.executable, "-X", "utf8", str(TGDOCS), *command], cwd=root, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def test_a_cache_that_cannot_be_written_is_named_without_a_traceback(self):
        def build_is_a_file(root):
            (Path(root) / ".build").write_text("", encoding="utf-8")
            return ".build/tgdocs/modules.marshal"

        def index_is_a_folder(root):
            (Path(root) / ".build/tgdocs/index.marshal").mkdir(parents=True)
            return ".build/tgdocs/index.marshal"

        for prepare in (build_is_a_file, index_is_a_folder):
            for command in (["search", "fence"], ["reindex"]):
                with self.subTest(case=prepare.__name__, command=command), tempfile.TemporaryDirectory() as root:
                    self.checkout(root)
                    self.assertEqual(self.run_tgdocs(root, "search", "fence").returncode, 0)
                    shutil.rmtree(Path(root) / ".build")
                    name = prepare(root)
                    result = self.run_tgdocs(root, *command)
                    error = result.stderr.decode("utf-8")
                    self.assertEqual(result.returncode, 2)
                    self.assertEqual(result.stdout, b"")
                    self.assertEqual(len(error.splitlines()), 1, error)
                    self.assertTrue(error.startswith("tgdocs: %s: cannot write the cache (" % name), error)
                    if prepare is index_is_a_folder:
                        self.assertEqual(sorted(os.listdir(Path(root) / ".build/tgdocs")), ["index.marshal", "modules.marshal"])


if __name__ == "__main__":
    if "--report" in sys.argv:
        rows = evaluate()
        for row in rows:
            print("%-6s %-55s rank=%-4s %6.0f ms %6d B  %s" % (row["command"], row["query"][:55], row["rank"], row["latency"] * 1000, row["bytes"], row["top"][:70]))
        print(json.dumps(summary(rows), indent=1))
        if ios_available():
            ios_rows = evaluate_ios()
            for row in ios_rows:
                print("ios    %-55s ios=%-4s mac=%-4s %6.0f ms %6d B" % (row["query"][:55], row["ios"], row["mac"], row["latency"] * 1000, row["bytes"]))
            print(json.dumps(ios_summary(ios_rows), indent=1))
    else:
        unittest.main()

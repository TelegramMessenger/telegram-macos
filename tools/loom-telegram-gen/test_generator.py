import contextlib
import io
import json
import pathlib
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import generate
import write_gen
from classification import classify
from generate import declarations, endpoint, host, manifest, model_projections
from surface import api
from write_gen import bind_writes, write_bindings, write_declarations, write_host, write_manifest_functions
from writes import Write, excluded_reasons


HERE = pathlib.Path(__file__).resolve().parent


class GeneratorGoldenTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        inventory = HERE.parent.parent / ".build/loom-telegram-gen/inventory"
        cls.methods = json.loads(subprocess.check_output([inventory, HERE / "fixtures"]))

    def test_parser_golden(self):
        self.assertEqual([(method["owner"], method["signature"]) for method in self.methods], [
            ("TelegramEngine", "identity() -> Int"),
            ("TelegramEngine.Messages", "search(_ peerId: EnginePeer.Id, query: String? = nil) -> Signal< (items: [EngineMessage], isFinal: Bool), NoError >"),
            ("TelegramEngine.Messages", "search(limit: Int = max(1, 2)) -> Signal<[String], NoError>"),
            ("TelegramEngine.Messages", "message<T>(id: T, adapter: @escaping (T, [String: Int]) -> String) -> Signal<T?, NoError> where T: Hashable"),
            ("TelegramEngineUnauthorized", "state() -> String"),
        ])
        self.assertEqual(self.methods[1]["signalValue"], "(items: [EngineMessage], isFinal: Bool)")
        self.assertEqual(self.methods[2]["arguments"][0]["defaultValue"], "max(1, 2)")

    def test_declaration_and_host_golden(self):
        binding = api("messages.search", "messages", "live",
                      output='.record(["items": projectList(value.items, project), "isFinal": .bool(value.isFinal)])')
        read = endpoint(binding, self.methods[1])
        declaration = declarations([read])
        self.assertIn('case messagesSearch = "telegram.messages.search"', declaration)
        self.assertIn('return [.init("peerId", .peerId), .init("query", .string, omittable: true, nullable: true)]', declaration)
        self.assertIn('return .init(rawValue: "messages.read")', declaration)
        self.assertIn("return .live", declaration)
        generated_host = host([read])
        self.assertIn("visibility: LoomTelegramReadVisibility", generated_host)
        self.assertIn("engine.messages.search((arguments.peerId(0).map(peerID))!, query: arguments.string(1))", generated_host)
        data = json.loads(manifest([read]))["functions"][0]
        self.assertEqual(data["optional"], 1)
        self.assertEqual(data["delivery"], "live")
        self.assertTrue(data["live"])
        self.assertFalse(data["asyncEligible"])

    def test_progressive_and_once_delivery_modes(self):
        prog = endpoint(api("messages.searchProg", "messages", "progressive"), self.methods[1])
        once = endpoint(api("messages.searchOnce", "messages", "once"), self.methods[1])
        declaration = declarations([prog, once])
        self.assertIn("return .progressive", declaration)
        self.assertIn("return .once", declaration)
        generated_host = host([prog, once])
        self.assertIn("once: source.delivery == .once", generated_host)
        self.assertIn("case .messagesSearchProg: return bind(", generated_host)
        self.assertIn("case .messagesSearchOnce: return bind(", generated_host)
        data = json.loads(manifest([prog, once]))["functions"]
        self.assertEqual(data[0]["delivery"], "progressive")
        self.assertFalse(data[0]["live"])
        self.assertTrue(data[0]["asyncEligible"])
        self.assertEqual(data[1]["delivery"], "once")
        self.assertTrue(data[1]["asyncEligible"])

    def test_story_and_theme_model_golden(self):
        projections = model_projections()
        story = projections.split("func project(_ value: EngineStoryItem) -> Value {", 1)[1].split("\n}", 1)[0]
        self.assertIn('"expiresAt": project(value.expirationTimestamp)', story)
        self.assertIn('"media": projectOptional(value.media) { project($0) }', story)
        self.assertIn('"myReaction": projectOptional(value.myReaction) { project($0) }', story)
        theme = projections.split("func project(_ value: TelegramTheme) -> Value {", 1)[1].split("\n}", 1)[0]
        self.assertIn('"settings": projectOptional(value.settings) { projectList($0, project) }', theme)
        self.assertNotIn("accessHash", theme)

    def test_stale_overrides_fail_generation(self):
        binding = api("messages.search", "messages", arguments={"changed": "=nil"})
        with self.assertRaisesRegex(ValueError, "stale argument overrides"):
            endpoint(binding, self.methods[1])

    def test_invalid_mode_fails_generation(self):
        binding = api("messages.search", "messages", mode="stream")
        with self.assertRaisesRegex(ValueError, "invalid mode"):
            endpoint(binding, self.methods[1])


class WriteGeneratorTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        methods = HERE.parent.parent / ".build/loom-telegram-gen/methods.json"
        cls.methods = json.loads(methods.read_text())
        cls.bound = bind_writes(cls.methods)

    def test_every_write_binds_a_live_engine_method_or_app_code(self):
        names = {m["owner"].split(".")[-1] + "." + m["name"] for m in self.methods}
        for item in self.bound:
            if item.write.engine:
                self.assertIn(item.write.engine, names, item.write.case)
            else:
                self.assertTrue(item.write.hand, item.write.case)
        self.assertEqual(len([item for item in self.bound if not item.write.hand]), 17)

    def test_classification_marks_bound_and_excluded_writes(self):
        bindings = write_bindings(self.bound)
        excluded = excluded_reasons()

        def method(section, name):
            return next(m for m in self.methods if m["owner"] == f"TelegramEngine.{section}" and m["name"] == name)

        kind, permission, status = classify(method("Peers", "updatePeersGroupIdInteractively"), None, bindings, excluded)
        self.assertEqual((kind, permission), ("Write", "chats.write"))
        self.assertIn("`telegram.write.archiveChat`", status)
        self.assertIn("`telegram.write.unarchiveChat`", status)
        kind, permission, status = classify(method("Peers", "deleteChannel"), None, bindings, excluded)
        self.assertEqual((kind, permission), ("Excluded", "write.chats.delete"))
        self.assertIn("cannot", classify(method("Messages", "clearHistoryInteractively"), None, bindings, excluded)[2])
        for section, name in [("Privacy", "terminateAnotherSession"), ("Auth", "auth"), ("Wallet", "wallet")]:
            candidates = [m for m in self.methods if m["owner"] == f"TelegramEngine.{section}"]
            for candidate in candidates:
                self.assertNotEqual(classify(candidate, None, bindings, excluded)[0], "Write")

    def test_destructive_writes_never_promise_undo(self):
        for item in self.bound:
            if item.write.destructive and not item.write.hand:
                self.assertFalse(item.write.is_undoable, item.write.case)

    def test_declarations_and_host_golden(self):
        declaration = write_declarations(self.bound)
        self.assertIn('case archiveChat = "telegram.write.archiveChat"', declaration)
        self.assertIn('return .init(rawValue: "contacts.write")', declaration)
        self.assertIn('"Move {chat} to the archive"', declaration)
        generated_host = write_host(self.bound)
        self.assertNotIn("import LoomTelegramEngineReads", generated_host)
        archive = generated_host.split("case .archiveChat:", 1)[1].split("case .", 1)[0]
        self.assertIn("guard let peerId = arguments.peerId(0).map(peerID) else {", archive)
        self.assertIn("engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .archive)", archive)
        delete = generated_host.split("case .deleteMessages:", 1)[1].split("case .", 1)[0]
        self.assertNotIn("peerId", delete)
        edit = generated_host.split("case .editMessage:", 1)[1].split("case .", 1)[0]
        self.assertIn("capture(currentMessageText(messageId))", edit)
        undo = generated_host.split("func executeGeneratedUndo", 1)[1]
        self.assertNotIn("case .deleteMessages:", undo)
        self.assertIn("groupId: .root", undo.split("case .archiveChat:", 1)[1].split("case .", 1)[0])

    def test_manifest_lists_every_write(self):
        functions = write_manifest_functions(self.bound)
        self.assertEqual(len(functions), len(self.bound))
        archive = next(f for f in functions if f["name"] == "telegram.write.archiveChat")
        self.assertTrue(archive["requiresConfirmation"])
        self.assertEqual(archive["permission"], "chats.write")
        undo = next(f for f in functions if f["name"] == "telegram.write.undo")
        self.assertIsNone(undo["permission"])

    def test_invalid_write_tables_fail_generation(self):
        stale = Write("ghost", "Ghost", "chats.write", "peerId:peerId", "Ghost.", "let r = 1", engine="Peers.noSuchMethod",
                      call="engine.peers.ghost()", preview="Ghost {chat}")
        with self.assertRaisesRegex(ValueError, "missing engine method"):
            bind_writes(self.methods, [stale])
        unknown = Write("ghost", "Ghost", "wallet.write", "peerId:peerId", "Ghost.", "let r = 1",
                        call="engine.peers.ghost()", preview="Ghost {chat}")
        with self.assertRaisesRegex(ValueError, "unknown permission"):
            bind_writes(self.methods, [unknown])
        unpreviewed = Write("ghost", "Ghost", "chats.write", "peerId:peerId", "Ghost.", "let r = 1", call="engine.peers.ghost()")
        with self.assertRaisesRegex(ValueError, "no exact preview"):
            bind_writes(self.methods, [unpreviewed])
        excluded = Write("ghost", "Ghost", "chats.write", "peerId:peerId", "Ghost.", "let r = 1", engine="Peers.deleteChannel",
                         call="engine.peers.deleteChannel(peerId: peerId)", preview="Ghost {chat}")
        with self.assertRaisesRegex(ValueError, "both excluded and bound"):
            bind_writes(self.methods, [excluded])


class ReadClassificationTests(unittest.TestCase):
    def test_every_read_only_name_is_bound_or_held_with_a_reason(self):
        from classification import HELD_READS, READ, RESTRICTED
        from surface import BINDINGS
        bound = {f"{section}.{name}" for section, items in BINDINGS.items() for name in items}
        not_authorized_engine_methods = {"Localization.currentlySuggestedLocalization", "Messages.searchStickers"}
        open_reads = []
        for section, names in READ.items():
            for name in names.split():
                key = f"{section}.{name}"
                if key in bound or key in HELD_READS or section in RESTRICTED or key in not_authorized_engine_methods:
                    continue
                open_reads.append(key)
        self.assertEqual(open_reads, [])
        for key, reason in HELD_READS.items():
            self.assertTrue(reason.startswith("Held — ") and len(reason) > 20, key)

    def test_held_reads_are_never_bound(self):
        from classification import HELD_READS
        from surface import BINDINGS
        bound = {f"{section}.{name}" for section, items in BINDINGS.items() for name in items}
        overloads = {"Messages.getAIComposeToneExample", "Stickers.searchStickers", "Stickers.searchEmoji"}
        self.assertEqual(sorted((set(HELD_READS) & bound) - overloads), [])

class GeneratorEncodingTests(unittest.TestCase):
    def test_writes_and_checks_the_outputs_under_a_windows_code_page(self):
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            for path in ("tools/loom-telegram-gen", "packages/LoomTelegramAPI/Sources/LoomTelegramAPI",
                         "packages/TelegramCoreBackend/Sources/TelegramEngineBackend", "docs/loom/engine"):
                (root / path).mkdir(parents=True)
            introduction = "read \u2192 write \u041d"
            (root / "tools/loom-telegram-gen/api-intro.md").write_text(introduction, encoding="utf-8")
            (root / "methods.json").write_text("[]", encoding="utf-8")
            replaced = {name: lambda *_: "" for name in ("declarations", "write_declarations", "host", "write_host", "model_projections")}
            replaced |= {"scan_bindings": lambda _: ({}, []), "bind_writes": lambda _: [], "inventory": lambda *arguments: arguments[3]}
            with patch.multiple(generate, **replaced), patch("io.text_encoding", lambda encoding, stacklevel=2: encoding or "cp1252"):
                for check in ([], ["--check"]):
                    with patch("sys.argv", ["generate.py", str(root / "methods.json"), folder, *check]):
                        generate.main()
            self.assertEqual((root / "docs/loom/engine/telegram-api.md").read_text(encoding="utf-8"), introduction)


class GeneratorInputTests(unittest.TestCase):
    def run_main(self, methods, root):
        errors = io.StringIO()
        with patch("sys.argv", ["generate.py", str(methods), str(root)]), contextlib.redirect_stderr(errors), \
                self.assertRaises(SystemExit) as stop:
            generate.main()
        self.assertEqual(stop.exception.code, 2)
        return errors.getvalue()

    def test_an_unusable_methods_file_is_named_in_one_line(self):
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            cases = (
                (b"[1,2", "is not valid JSON"),
                (b"\xff\xfe", "is not UTF-8"),
                (b"{}", "must hold a list of methods"),
                (b"[1]", "must hold a list of methods"),
            )
            for data, reason in cases:
                with self.subTest(data=data):
                    methods = root / "methods.json"
                    methods.write_bytes(data)
                    self.assertEqual(self.run_main(methods, root), f"generate.py: {methods} {reason}\n")
            missing = root / "missing.json"
            self.assertRegex(self.run_main(missing, root), f"^generate.py: {missing}: ")

    def test_a_missing_introduction_is_named_in_one_line(self):
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            methods = root / "methods.json"
            methods.write_text("[]", encoding="utf-8")
            with patch.multiple(generate, scan_bindings=lambda _: ({}, []), bind_writes=lambda _: []):
                self.assertRegex(self.run_main(methods, root), "^generate.py: tools/loom-telegram-gen/api-intro.md: ")


class WriteEmissionTests(unittest.TestCase):
    def test_ternary_branch_keeps_argument_binding(self):
        from write_gen import bindings, referenced
        self.assertTrue(referenced('send(enabled ? name : "")', "name"))
        self.assertFalse(referenced('send(name: other)', "name"))
        self.assertTrue(referenced('send(name: name)', "name"))
        self.assertTrue(referenced('send(enabled ? name : fallback)', "name"))

        params = generate.parse_parameters("enabled:bool name:string") if hasattr(generate, "parse_parameters") else None
        if params is None:
            from write_gen import parse_parameters
            params = parse_parameters("enabled:bool name:string")
        from types import SimpleNamespace
        item = SimpleNamespace(parameters=params)
        emitted = "\n".join(bindings(item, 'send(enabled ? name : "")'))
        self.assertIn("arguments.string(1)", emitted)

    def test_unicode_preview_fields_emit_swift_literals(self):
        from types import SimpleNamespace
        from write_gen import write_declarations
        write = SimpleNamespace(
            case="sample", name="sample", permission="edit", accepted="",
            fields=(("Имя", "name"),), extra={"Статус": "Готово ✅"},
            is_undoable=False, destructive=False, hand=False,
            admin=None, own=None, text=None, target=None, preview="sample",
            title="Заголовок", full_summary="Описание", example="Пример",
        )
        item = SimpleNamespace(write=write, parameters=[], index=lambda _: 0)
        text = write_declarations([item])
        self.assertIn('.init(label: "Имя", parameter: 0)', text)
        self.assertIn('.init(label: "Статус", value: "Готово ✅")', text)
        self.assertNotIn(r"\u0418", text)

    def test_message_id_example_uses_parameter_kind(self):
        endpoint = next(generate.endpoint(b) for b in generate.views() if b.name == "messages.get")
        self.assertEqual(endpoint.parameters[0].kind, "messageId")
        self.assertEqual(
            generate.example_for(endpoint),
            'state data = nil from telegram.messages.get(id: "message:2:42:0:7")',
        )

    def test_undo_inventory_uses_original_write_permission(self):
        undo = next(item for item in write_gen.WRITES if item.case == "undo")
        bound = write_gen.BoundWrite(undo, write_gen.parse_parameters(undo.parameters), {})
        table = write_gen.write_inventory([bound])
        self.assertIn(undo.permission_note, table)
        self.assertNotIn("| `telegram.write.undo` | `undoToken` | `messages.write` |", table)

    def test_duplicate_write_parameter_names_fail_generation(self):
        with self.assertRaisesRegex(ValueError, "duplicate write parameter name"):
            write_gen.parse_parameters("name:string name:string")


if __name__ == "__main__":
    unittest.main()

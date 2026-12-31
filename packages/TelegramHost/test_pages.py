import contextlib
import io
import json
import queue
import threading
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch
from types import SimpleNamespace
from pathlib import Path, PurePosixPath, PureWindowsPath

sys.path.insert(0, str(Path(__file__).resolve().parent))
import pages


class Pipe(queue.Queue):
    def __init__(self, *lines, ends=True):
        super().__init__()
        for line in lines:
            self.put(line + "\n")
        if ends:
            self.put(None)


class Code:
    def place(self, function, candidates=None):
        return ("caller", "ChatUI") if function == "app.row" else ("mac", "Install.swift")

    def natives(self, header, source):
        return ["gift"] if "gift" in source else []

    def unset(self):
        return ["AHooks"], ["BHooks"], ["openA"], {"a.set", "a.unset"}


def shown(name, count=2, silent=(), missing=(), text="A", answered=()):
    return "page-shown " + json.dumps({"id": name, "count": count, "kinds": {"text": count} if count else {"vstack": 1}, "texts": [text] * count, "silent": list(silent), "answered": list(answered), "missing": list(missing)})


class PagesTests(unittest.TestCase):
    def test_swift_scan_prunes_package_build_and_test_directories(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            package = root / "Example"
            mac = root / "Telegram-Mac"
            for folder in (package, mac):
                for relative in ("Sources/Z.swift", "Package.swift", ".build/debug/Generated.swift", "Sources/Tests/Fake.swift"):
                    file = folder / relative
                    file.parent.mkdir(parents=True, exist_ok=True)
                    file.write_text(relative, encoding="utf-8")
            with patch("os.scandir", wraps=pages.os.scandir) as scan:
                self.assertEqual(list(pages.swift(package).values()), ["Package.swift", "Sources/Z.swift"])
            visited = {Path(call.args[0]) for call in scan.call_args_list}
            self.assertNotIn(package / ".build", visited)
            self.assertNotIn(package / "Sources/Tests", visited)
            self.assertIn("Sources/Tests/Fake.swift", pages.swift(mac).values())

    def test_typed_action_keys(self):
        code = pages.Code.__new__(pages.Code)
        code.linked = {"Actions.swift": 'static var open: Self { .init("old.open") }\nstatic var get: AppAction<(Bool) -> Void, Signal<Int64?, NoError>> { .init("new.get") }'}
        code.mac = {}
        self.assertEqual(code.unset()[3], {"old.open", "new.get"})

    def test_account_hook_summary_keeps_only_unassigned_defaults(self):
        code = pages.Code.__new__(pages.Code)
        code.linked = {
            "Account.swift": 'var open = { Self.unset("open", $0) }\nvar share = { Self.unset("share", $0) }',
            "Wiring.swift": "account.open = show",
        }
        code.mac = {}
        self.assertEqual(code.unset()[2], ["share"])

    def test_hook_summary_keeps_mac_only_members_of_partially_wired_types(self):
        code = pages.Code.__new__(pages.Code)
        code.linked = {
            "Hooks.swift": "enum ChatHooks {}\nenum GalleryHooks {}\nenum PluginHooks {}",
            "Wiring.swift": "ChatHooks.call = shared\nGalleryHooks.install()\nif ChatHooks.wallet == nil {}",
        }
        code.mac = {"Mac.swift": """ChatHooks.call = native
ChatHooks.wallet = allowed
ChatHooks.wallet = other
GalleryHooks.preview = open
PluginHooks.start = start
PluginHooks.stop = stop
OtherHooks.run = run"""}
        report = pages.table({}, {}, {"day": {}}, {}, code)
        self.assertIn("| `ChatHooks.wallet`, `GalleryHooks.preview`, `PluginHooks` |", report)

    def test_clicks_on_the_same_page_are_separate_and_ignore_errors_before_the_press(self):
        requests = [{"id": "a", "click": path} for path in (["More"], ["More", "Copy"])]
        program = pages.Program("Telegram", "day", requests, 1)
        program.follow(None, Pipe("page-opens a", "page-action setup", "error loading", "page-press",
                                  'page-shown {"answer":"menu","controls":["Copy"]}', "page-closed a",
                                  "page-opens a", "page-press", "page-action copy", "error copying", "page-end"), requests)
        self.assertEqual(pages.answer(program.results["a", "More"]), "menu")
        self.assertEqual(pages.answer(program.results["a", "More", "Copy"]), "unanswered copy")

    def test_click_failure_precedence(self):
        result = {"end": "opened", "actions": set(), "log": pages.PageLog(["Error reading"]), "answer": "changed"}
        self.assertEqual(pages.answer(result), "error Error reading")
        self.assertEqual(pages.answer(result | {"end": "hangs", "actions": {"copy"}}), "hangs")

    def test_clicks_retry_unavailable_controls_once_per_theme(self):
        attempts = {}

        def run(program):
            for page in program.pages:
                path = page["click"]
                result = {"end": "opened", "actions": set(), "log": pages.PageLog()}
                if not path:
                    result.update(answer="no controls", controls=["Save"])
                else:
                    attempts[program.theme] = attempts.get(program.theme, 0) + 1
                    result["answer"] = "changed" if program.theme == "day" and attempts[program.theme] == 2 else "unavailable"
                program.results[(page["id"], *path)] = result
            return program

        with patch.object(pages.Program, "run", run):
            text = pages.clicks("Telegram", [{"id": "sample"}], 1, 1)
        self.assertEqual(attempts, {"day": 2, "night": 2})
        self.assertEqual(text, "Page\tControl\tAnswer\nsample (day)\tSave\tchanged\nsample (night)\tSave\tunavailable\n")

    def test_clicks_retry_empty_discovery_without_reporting_a_stale_result(self):
        attempts = {}

        def run(program):
            for page in program.pages:
                path = page["click"]
                result = {"end": "opened", "actions": set(), "log": pages.PageLog()}
                if path:
                    result["answer"] = "changed"
                else:
                    attempts[program.theme] = attempts.get(program.theme, 0) + 1
                    result.update(answer="no controls", controls=[] if attempts[program.theme] == 1 else ["Save"])
                program.results[(page["id"], *path)] = result
            return program

        with patch.object(pages.Program, "run", run):
            text = pages.clicks("Telegram", [{"id": "sample"}], 1, 1)
        self.assertEqual(attempts, {"day": 2, "night": 2})
        self.assertEqual(text, "Page\tControl\tAnswer\nsample\tSave\tchanged\n")

    def follow(self, *lines, ends=True, limit=30):
        program = pages.Program("Telegram", "day", [], limit)
        return program, program.follow(None, Pipe(*lines, ends=ends), [])

    def test_clicks_reopen_each_page_and_follow_only_one_menu_level(self):
        def run(program):
            for page in program.pages:
                path = page["click"]
                result = {"end": "opened", "actions": set(), "log": pages.PageLog(), "answer": "nothing"}
                if not path:
                    result["controls"] = ["More", "Copy"]
                elif path[0] == "More":
                    result.update(answer="menu", controls=["Nested"])
                program.results[(page["id"], *path)] = result
            return program

        with patch.object(pages.Program, "run", run):
            text = pages.clicks("Telegram", [{"id": "b"}, {"id": "a"}], 2, 1)
        self.assertEqual(text, "Page\tControl\tAnswer\n" + "".join(
            f"{name}\tCopy\tnothing\n{name}\tMore\tmenu\n{name}\tMore > Nested\tmenu\n" for name in "ab"))

    def test_clicks_only_follow_controls_and_menu_items_found_in_each_theme(self):
        def run(program):
            night = program.theme == "night"
            for page in program.pages:
                path = page["click"]
                result = {"end": "opened", "actions": set(), "log": pages.PageLog(), "answer": "changed"}
                if not path:
                    result["controls"] = ["Save", "More"] + (["Extra"] if night else [])
                elif path == ["More"]:
                    result.update(answer="menu", controls=["Paste"] if night else ["Copy"])
                elif night and path == ["Save"]:
                    result["actions"].add("settings.save")
                program.results[(page["id"], *path)] = result
            return program

        with patch.object(pages.Program, "run", run):
            for jobs in (1, 4):
                with self.subTest(jobs=jobs):
                    self.assertEqual(pages.clicks("Telegram", [{"id": "a"}], jobs, 1),
                                     "Page\tControl\tAnswer\n"
                                     "a (night)\tExtra\tchanged\n"
                                     "a\tMore\tmenu\n"
                                     "a (day)\tMore > Copy\tchanged\n"
                                     "a (night)\tMore > Paste\tchanged\n"
                                     "a (day)\tSave\tchanged\n"
                                     "a (night)\tSave\tunanswered settings.save\n")

    def test_a_night_enumeration_crash_does_not_hide_day_clicks(self):
        def start(program, requests):
            lines = ["page-opens sample"]
            if program.theme == "day":
                result = {"answer": "changed"} if requests[0]["click"] else {"controls": ["Open"]}
                lines += ["page-shown " + json.dumps(result), "page-closed sample", "page-end"]
            return program.follow(None, Pipe(*lines), requests)

        with patch.object(pages.Program, "start", start):
            text = pages.clicks("Telegram", [{"id": "sample"}], 1, 30)
        self.assertEqual(text, "Page\tControl\tAnswer\nsample (night)\t-\tcrashes\nsample (day)\tOpen\tchanged\n")

    def test_clicks_keep_a_failed_enumeration_without_skipping_its_controls(self):
        for end in ("opened", "crashes", "hangs"):
            with self.subTest(end=end):
                def start(program, requests):
                    path = requests[0]["click"]
                    if path:
                        self.assertEqual(path, ["Copy"])
                        return program.follow(None, Pipe("page-opens sample", "page-press",
                                                         'page-shown {"answer":"changed"}',
                                                         "page-closed sample", "page-end"), requests)
                    events = ["page-opens sample", 'page-shown {"answer":"no controls","controls":["Copy"]}']
                    if end == "opened":
                        events += ["page-closed sample", "page-end"]
                    pipe = Pipe(*events, ends=end != "hangs")
                    with patch.object(pipe, "get", side_effect=lambda timeout: queue.Queue.get(pipe, block=False)):
                        return program.follow(None, pipe, requests)

                with patch.object(pages.Program, "start", new=start):
                    text = pages.clicks("Telegram", [{"id": "sample"}], 1, 30)
                root = "" if end == "opened" else f"sample\t-\t{end}\n"
                self.assertEqual(text, f"Page\tControl\tAnswer\n{root}sample\tCopy\tchanged\n")

    def test_clicks_report_setup_failures_on_the_page_and_still_press_its_controls(self):
        def start(program, requests):
            problem = "page-action settings.load" if program.theme == "day" else "read failed"
            events = ["page-opens sample", problem]
            if requests[0]["click"]:
                events += ["page-press", 'page-shown {"answer":"changed"}']
            else:
                events += ['page-shown {"answer":"no controls","controls":["Copy"]}']
            return program.follow(None, Pipe(*events, "page-closed sample", "page-end"), requests)

        with patch.object(pages.Program, "start", start):
            text = pages.clicks("Telegram", [{"id": "sample"}], 2, 30)
        self.assertEqual(text, "Page\tControl\tAnswer\n"
                               "sample (day)\t-\tunanswered settings.load\n"
                               "sample (night)\t-\terror read failed\n"
                               "sample\tCopy\tchanged\n")

    def test_a_program_presses_only_as_much_as_its_time_allows(self):
        started = []
        for page in ({"id": "a", "click": []}, {"id": "a"}):
            program = pages.Program("Telegram", "day", [page] * (pages.PRESSES + 1), 1)
            with patch.object(program, "start", lambda part: started.append(len(part)) or len(part)):
                program.run()
        self.assertEqual(started, [pages.PRESSES, 1, pages.PRESSES + 1])
        seen = []
        program = pages.Program("Telegram", "day", [{"id": f"p{i}", "click": []} for i in range(pages.PRESSES * 3 + 1)], 1)
        with patch.object(program, "start", lambda part: seen.append(len(part)) or len(part)):
            program.run()
        self.assertEqual(seen, [pages.PRESSES, pages.PRESSES, pages.PRESSES, 1])

    def test_a_focused_field_and_page_effects(self):
        for effect in ("already focused", "asks its caller: open"):
            events = [] if effect == "already focused" else ["page-effect " + effect]
            program, _ = self.follow("page-opens a", "page-press", *events,
                                     'page-shown {"answer":"already focused"}', "page-closed a", "page-end")
            self.assertEqual(pages.answer(program.results["a"]), effect)

    def test_a_link_does_not_count_as_nothing(self):
        program, _ = self.follow("page-opens a", "page-press", "page-effect external link",
                                 'page-shown {"answer":"nothing"}', "page-closed a", "page-end")
        self.assertEqual(pages.answer(program.results["a"]), "external link")

    def test_a_crash_is_written_down_and_the_next_page_is_the_first_of_the_next_program(self):
        program, opened = self.follow('page-ready {"actions": []}', "page-opens a", shown("a"), "page-closed a", "page-opens b", "/x/y/B.swift:7: Fatal error: Hooks.install must be called")
        self.assertEqual(opened, 2)
        self.assertEqual(pages.reason(program.results["a"], {}, "", Code()), "yes")
        self.assertEqual(pages.reason(program.results["b"], {}, "", Code()), "crashes: Fatal error: Hooks.install must be called")

    def test_unterminated_diagnostics_survive_but_screen_text_is_not_a_crash_message(self):
        for tail, message in (("Fatal error: loading", "Fatal error: loading"),
                              ('page-shown {"texts":["Fatal error: loading', "no message")):
            with self.subTest(tail=tail):
                pipe = Pipe("page-opens a", ends=False)
                pipe.put(tail)
                pipe.put(None)
                program = pages.Program("Telegram", "day", [], 1)
                self.assertEqual(program.follow(None, pipe, []), 1)
                self.assertEqual(pages.reason(program.results["a"], {}, "", Code()), "crashes: " + message)

    def test_a_batch_resumes_only_unvisited_requests_after_an_interruption_between_pages(self):
        requests = [{"id": "a", "click": path} for path in (["More"], ["More", "Copy"])]
        for exits in (True, False):
            with self.subTest(exits=exits):
                first = Pipe('page-ready {"actions": []}', "page-opens a", 'page-shown {"answer":"menu"}',
                             "page-closed a", "between pages", ends=exits)
                second = Pipe("page-opens a", 'page-shown {"answer":"copied"}', "page-closed a", "page-end")
                pipes = iter((first, second))
                process = SimpleNamespace(wait=lambda timeout=None: 1)
                program = pages.Program("Telegram", "day", requests, 30)
                with patch.object(first, "get", side_effect=lambda timeout: queue.Queue.get(first, block=False)), \
                        patch.object(program, "start", side_effect=lambda batch: program.follow(process, next(pipes), batch)) as start, \
                        contextlib.redirect_stderr(io.StringIO()) as said:
                    program.run()
                self.assertRegex(said.getvalue(), r"after a had closed, the next one goes on from there:\nbetween pages")
                self.assertEqual([call.args[0] for call in start.call_args_list], [requests, requests[1:]])
                self.assertEqual(pages.answer(program.results["a", "More"]), "menu")
                self.assertEqual(pages.answer(program.results["a", "More", "Copy"]), "copied")
                self.assertEqual(program.facts, {"actions": [], "start": []})
                self.assertTrue(program.interrupted.is_set())

    def test_a_batch_stops_if_page_end_arrives_without_progress(self):
        requests = [{"id": "a"}, {"id": "b"}]
        program = pages.Program("Telegram", "day", requests, 30)
        pipes = iter((Pipe("page-end"),))
        with patch.object(program, "start", side_effect=lambda batch: program.follow(None, next(pipes), batch)) as start:
            with self.assertRaisesRegex(SystemExit, "made no page progress"):
                program.run()
        start.assert_called_once_with(requests)
        self.assertEqual(program.results, {})

    def test_a_worker_cannot_attribute_an_unexpected_page_to_a_request(self):
        requests = [{"id": "a", "click": ["Save"]}, {"id": "b", "click": []}]
        program = pages.Program("Telegram", "day", requests, 30)
        with self.assertRaisesRegex(SystemExit, "expected page a, got b"):
            program.follow(None, Pipe("page-opens b"), requests)
        self.assertEqual(program.results, {})

    def test_a_worker_cannot_open_more_pages_than_requested(self):
        requests = [{"id": "a"}]
        program = pages.Program("Telegram", "day", requests, 30)
        with self.assertRaisesRegex(SystemExit, "unexpected page b after the last request"):
            program.follow(None, Pipe("page-opens a", "page-closed a", "page-opens b"), requests)

    def test_a_retry_that_cannot_open_its_first_page_fails_the_survey(self):
        requests = [{"id": "a"}, {"id": "b"}]
        program = pages.Program("Telegram", "day", requests, 30)
        pipes = iter((Pipe("page-opens a", shown("a"), "page-closed a"), Pipe("retry startup failed")))
        process = SimpleNamespace(wait=lambda timeout=None: 1)
        with patch.object(program, "start", side_effect=lambda batch: program.follow(process, next(pipes), batch)) as start:
            with self.assertRaisesRegex(SystemExit, r"ended with 1 between two pages:\nretry startup failed"):
                program.run()
        self.assertEqual([call.args[0] for call in start.call_args_list], [requests, requests[1:]])
        self.assertEqual(list(program.results), ["a"])

    def test_a_page_exit_refreshes_the_deadline_for_the_next_marker(self):
        for events in (("page-opens a", shown("a"), "page-closed a"), ("page-opens a", "page-refused a")):
            with self.subTest(exit=events[-1]):
                now = 0
                pipe = Pipe(*events, "page-end")

                def receive(timeout):
                    nonlocal now
                    line = queue.Queue.get(pipe, block=False)
                    if line.strip() == events[-1]:
                        now += 29
                    if line.strip() == "page-end":
                        self.assertEqual(timeout, 30)
                    return line

                requests = [{"id": "a"}]
                program = pages.Program("Telegram", "day", requests, 30)
                with patch.object(pages.time, "monotonic", side_effect=lambda: now), patch.object(pipe, "get", side_effect=receive):
                    self.assertEqual(program.follow(None, pipe, requests), 1)

    def test_an_exit_before_the_first_page_or_after_the_last_page_is_reported(self):
        requests = [{"id": "a"}]
        process = SimpleNamespace(wait=lambda timeout=None: 1)
        for events in ((), ("page-opens a", shown("a"), "page-closed a")):
            with self.subTest(events=events):
                program = pages.Program("Telegram", "day", requests, 30)
                with self.assertRaisesRegex(SystemExit, r"ended with 1 between two pages:\ninterrupted"):
                    program.follow(process, Pipe(*events, "interrupted"), requests)

    def test_stderr_closed_without_a_process_exit_stops_at_the_deadline(self):
        process = SimpleNamespace(wait=lambda: 0)
        with patch.object(process, "wait", side_effect=pages.subprocess.TimeoutExpired("Telegram", 90)) as wait:
            with self.assertRaisesRegex(SystemExit, "closed its output without exiting"):
                pages.Program("Telegram", "day", [{"id": "a"}], 30).follow(process, Pipe("startup output"), [{"id": "a"}])
        self.assertGreater(wait.call_args.kwargs["timeout"], 0)

    def test_a_worker_that_closes_stderr_between_pages_gets_only_the_remaining_time(self):
        requests = [{"id": "a"}, {"id": "b"}]
        program = pages.Program("Telegram", "day", requests, 30)
        process = SimpleNamespace(wait=lambda: 0)
        pipe = Pipe("page-opens a", "page-closed a")
        with patch.object(pages.time, "monotonic", side_effect=lambda: 29 if pipe.empty() else 0), \
                patch.object(process, "wait", side_effect=pages.subprocess.TimeoutExpired("Telegram", 1)) as wait, \
                contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(program.follow(process, pipe, requests), 1)
        self.assertTrue(program.interrupted.is_set())
        wait.assert_called_once_with(timeout=1)
        self.assertEqual(program.results["a"]["end"], "opened")

    def test_a_page_without_an_answer_hangs(self):
        program, opened = self.follow("page-opens a", ends=False, limit=0.01)
        self.assertEqual((opened, pages.reason(program.results["a"], {}, "", Code())), (1, "hangs"))

    def test_a_refused_page_says_what_it_lacks(self):
        program, _ = self.follow("page-opens a", "a is bound to Feature.Host, which is not a LoomBoundLibrary", "page-refused a", "page-opens b", "page-refused b", "page-end")
        self.assertEqual(pages.reason(program.results["a"], {}, "", Code()), "no: `Feature.Host` is not in the program")
        self.assertEqual(pages.reason(program.results["b"], {"requires": ["gift"]}, "", Code()), "no: needs `gift` from its caller")

    def test_refused_pages_need_only_arguments_guarded_by_the_host(self):
        code = pages.Code.__new__(pages.Code)
        code.bindings = {"preview": "Media.Host"}
        code.linked = {"Page.swift": """
public final class Host {
    private final class Other {}
    private final class Nested {
        init?(_ args: LoomScreenArguments) {
            guard let item = args.native("nested") else { return nil }
        }
    }

    public init?(_ args: LoomScreenArguments) {
        guard let chat: ChatInteraction = args.native("interaction"),
              let value = args.peer("author"), let author = args.peer("peerId"),
              let optional = args.native("caption") ?? fallback,
              let outside = arguments.native("outside") else { return nil }
        let title: String? = args.native("title")
    }
}
class Empty {}
final class Other {
    init?(_ arguments: LoomScreenArguments) {
        guard let item = arguments.native("other") else { return nil }
    }
}
"""}
        page = {"end": "refused", "log": pages.PageLog(), "actions": set()}
        self.assertEqual(pages.row(page, {"libraries": ["preview"]}, "", code)[0], "no: needs `author`, `interaction` from its caller")
        self.assertEqual(pages.row(page, {}, 'meta host = "Media.Empty"', code)[0], "no: its library refuses the sample account")
        self.assertEqual(pages.row(page, {}, 'meta host = "Media.Other"', code)[0], "no: needs `other` from its caller")

    def test_refused_page_distinguishes_native_inputs_from_peer_ids_in_state(self):
        code = pages.Code.__new__(pages.Code)
        code.linked = {"Host.swift": """
final class Host {
    init?(_ args: LoomScreenArguments) {
        guard let id = args.native("peerId", as: PeerId.self),
              let peer: Peer = args.native("peer"),
              let user = args.peer("userId") else { return nil }
    }
}
"""}
        page = {"end": "refused", "log": pages.PageLog(), "actions": set()}
        source = 'meta host = "Media.Host"'
        self.assertEqual(pages.row(page, {"id": "example"}, source, code)[0], "no: needs `peer`, `peerId`, `userId` from its caller")
        source += "\nstate peer = nil\nstate userId = 0"
        self.assertEqual(pages.row(page, {"id": "example"}, source, code)[0], "no: needs `peerId` from its caller")

    def test_refused_page_names_missing_state_guarded_by_its_host(self):
        code = pages.Code.__new__(pages.Code)
        code.linked = {"Host.swift": """
final class Host {
    init?(_ args: LoomScreenArguments) {
        guard let text = args.state["text"]?.asString, let language = args.state["toLang"]?.asString else { return nil }
        guard let peer = args.state["peerId"].flatMap(PeerId.init(loomArgument:)),
              let id = args.state["messageId"]?.asInt.flatMap(Int32.init(exactly:)) else { return nil }
    }
}
"""}
        source = 'meta host = "Media.Host"\nstate peerId = ""\nstate messageId = 0'
        page = {"end": "refused", "log": pages.PageLog(), "actions": set()}
        self.assertEqual(pages.row(page, {"id": "sample"}, source, code)[0], "no: needs `messageId`, `text`, `toLang` from its caller")

    def test_refusal_ignores_optional_state_and_defaults(self):
        code = pages.Code.__new__(pages.Code)
        code.linked = {"Host.swift": """
final class Host {
    init?(_ arguments: LoomScreenArguments) {
        guard let title = arguments.state["title"]?.asString ?? fallback else { return nil }
        let caption = arguments.state["caption"]?.asString
        guard let id = arguments.state["communityId"].flatMap(PeerId.init(loomArgument:)) else { return nil }
    }
}
"""}
        self.assertEqual(code.natives({}, 'meta host = "Media.Host"'), ["communityId"])

    def test_alternative_state_lookups_do_not_make_either_key_required(self):
        code = pages.Code.__new__(pages.Code)
        code.linked = {"Host.swift": """
final class Host {
    init?(_ args: LoomScreenArguments) {
        guard let a = args.state["a"]?.asString ?? args.state["b"]?.asString,
              let id = args.state["id"],
              let title = args.state["title"]?.asString.flatMap { lookup($0, id) } ?? fallback else { return nil }
    }
}
"""}
        self.assertEqual(code.natives({}, 'meta host = "Media.Host"'), ["id"])

    def test_refusals_scan_linked_sources_once_for_different_hosts(self):
        code = pages.Code.__new__(pages.Code)
        code.linked = Mock(wraps={"Other.swift": "class Other {}", "Host.swift": """
final class Host {
    init?(_ args: LoomScreenArguments) {
        guard let item = args.native("item") else { return nil }
    }
}
"""})
        self.assertEqual(code.natives({}, ""), [])
        code.linked.values.assert_not_called()
        self.assertEqual(code.natives({}, 'meta host = "Media.Other"'), [])
        self.assertEqual(code.natives({}, 'meta host = "Media.Host"'), ["item"])
        code.linked.values.assert_called_once_with()

    def test_only_unexplained_refusals_search_host_sources(self):
        code = Code()
        with patch.object(code, "natives", wraps=code.natives) as natives:
            for end in ("opened", "crashes", "hangs"):
                pages.row({"end": end, "log": pages.PageLog(), "actions": set()}, {}, "gift", code)
            page = {"end": "refused", "log": pages.PageLog(), "actions": set()}
            header = {"requires": ["account", "peer"]}
            bound = page | {"log": pages.PageLog(["a is bound to Feature.Host, which is not a LoomBoundLibrary"])}
            self.assertEqual(pages.row(bound, {}, "gift", code)[0], "no: `Feature.Host` is not in the program")
            self.assertEqual(pages.row(page, header, "gift", code)[0], "no: needs `peer` from its caller")
            natives.assert_not_called()
            self.assertEqual(pages.row(page, {}, "gift", code)[0], "no: needs `gift` from its caller")
            natives.assert_called_once_with({}, "gift")

    def test_program_summary_keeps_startup_findings_across_restarts_themes_and_retries(self):
        def start(program, batch):
            if len(batch) == 3:
                lines = ["first warning", 'page-ready {"actions":["a.set"],"unavailable":["share"]}', "page-opens a"]
            else:
                warning = program.theme + " warning" if len(batch) == 2 else "retry warning"
                lines = [warning, 'page-ready {"actions":[],"unavailable":["open"]}']
                for page in batch:
                    name = page["id"]
                    count = 1 if name == "b" and program.theme == "night" else 2
                    lines.extend(["page-opens " + name, shown(name, count), "page-closed " + name])
                lines.append("page-end")
            return program.follow(None, Pipe(*lines), batch)

        report = self.page_report("abc", start)
        self.assertIn("| Said at the start | day warning; first warning; night warning; retry warning |", report)
        self.assertIn("| Actions of `navigate.*` that only show a message | `open`, `share` |", report)
        self.assertIn("| App actions that nobody registers | `a.unset` |", report)

    def page_report(self, names, start, *flags, status=0):
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder) / "pages.md"
            arguments = ["pages.py", "--program", "Telegram", "--jobs", "1", "--output", str(output), *flags]
            with patch.object(sys, "argv", arguments), patch.object(pages, "Code", Code), \
                    patch.object(pages, "registry", return_value=({name: {"id": name} for name in names}, {})), \
                    patch.object(pages, "documents", return_value={}), patch.object(pages.Program, "start", start):
                if status:
                    with self.assertRaises(SystemExit) as stopped:
                        pages.main()
                    self.assertEqual(stopped.exception.code, status)
                else:
                    pages.main()
            return output.read_text(encoding="utf-8")

    def test_exit_status_after_a_crash_or_hang_keeps_the_whole_report(self):
        for end, theme in (("crashes", "night"), ("hangs", "day")):
            with self.subTest(end=end):
                def start(program, batch):
                    if program.theme == theme and batch[0]["id"] == "a":
                        pipe = Pipe("page-opens a", ends=end == "crashes")
                        with patch.object(pipe, "get", side_effect=lambda timeout: queue.Queue.get(pipe, block=False)):
                            return program.follow(None, pipe, batch)
                    lines = [line for page in batch for line in ("page-opens " + page["id"], shown(page["id"]), "page-closed " + page["id"])]
                    return program.follow(None, Pipe(*lines, "page-end"), batch)

                report = self.page_report("ab", start)
                self.assertIn(f"`a` ({theme}) | {end}", report)
                self.assertIn("`b` | yes", report)
                self.assertEqual(self.page_report("ab", start, "--fail-on-crash-or-hang", status=1), report)

    def test_an_open_attempt_without_a_summary_is_not_a_verified_page(self):
        def start(program, batch):
            lines = []
            for page in batch:
                name = page["id"]
                lines.append("page-opens " + name)
                if name == "a" and program.theme == "day":
                    lines.append("reading preferences failed")
                else:
                    lines.append(shown(name, 0 if name == "a" else 1))
                lines.append("page-closed " + name)
            return program.follow(None, Pipe(*lines, "page-end"), batch)

        report = self.page_report("ab", start)
        self.assertIn("2 pages, by day: 1 opened, 0 not opened, 0 crashed, 0 hung, 1 incomplete.", report)
        self.assertIn("2 pages, by night: 2 opened, 0 not opened, 0 crashed, 0 hung.", report)
        self.assertIn("| `a` (day) | incomplete: missing page-shown |  |  |  |  | reading preferences failed |", report)
        self.assertIn("| `a` (night) | yes | empty without its caller |", report)
        self.assertIn("| `b` | yes | one text:", report)

    def test_a_repeated_control_cannot_erase_a_crash_from_the_exit_status(self):
        def start(program, batch):
            lines = ["page-opens a"]
            if not batch[0]["click"]:
                lines.append('page-shown {"controls":["Save","Save"]}')
            elif len(batch) == 2 and program.theme == "night":
                return program.follow(None, Pipe(*lines), batch)
            else:
                lines.append('page-shown {"answer":"changed"}')
            return program.follow(None, Pipe(*lines, "page-closed a", "page-end"), batch)

        report = self.page_report("a", start, "--click", "--fail-on-crash-or-hang", status=1)
        self.assertEqual(report, "Page\tControl\tAnswer\na (day)\tSave\tchanged\na (night)\tSave\tcrashes\n")

    def test_repeated_click_paths_keep_failures_across_workers(self):
        for failed_attempt in (1, 2):
            for end in ("crashes", "hangs"):
                with self.subTest(failed_attempt=failed_attempt, end=end):
                    counts = {"day": 0, "night": 0}
                    lock = threading.Lock()

                    def start(program, batch):
                        lines = ["page-opens a"]
                        if not batch[0]["click"]:
                            lines.append('page-shown {"controls":["Save","Save"]}')
                        else:
                            with lock:
                                counts[program.theme] += 1
                                attempt = counts[program.theme]
                            if program.theme == "night" and attempt == failed_attempt:
                                pipe = Pipe(*lines, ends=end == "crashes")
                                with patch.object(pipe, "get", side_effect=lambda timeout: queue.Queue.get(pipe, block=False)):
                                    return program.follow(None, pipe, batch)
                            lines.append('page-shown {"answer":"changed"}')
                        return program.follow(None, Pipe(*lines, "page-closed a", "page-end"), batch)

                    report = self.page_report("a", start, "--jobs", "2", "--click", "--fail-on-crash-or-hang", status=1)
                    self.assertEqual(counts, {"day": 2, "night": 2})
                    self.assertEqual(report, f"Page\tControl\tAnswer\na (day)\tSave\tchanged\na (night)\tSave\t{end}\n")

    def test_repeated_click_after_crash_still_discovers_menu_controls(self):
        def start(program, batch):
            lines = ["page-opens a"]
            path = batch[0]["click"]
            if not path:
                lines.append('page-shown {"controls":["Save","Save"]}')
            elif path == ["Save"]:
                if len(batch) == 2 and program.theme == "night":
                    return program.follow(None, Pipe(*lines), batch)
                lines.append('page-shown {"answer":"changed","controls":["Confirm"]}')
            else:
                self.assertEqual(path, ["Save","Confirm"])
                lines.append('page-shown {"answer":"changed"}')
            return program.follow(None, Pipe(*lines, "page-closed a", "page-end"), batch)

        report = self.page_report("a", start, "--click", "--fail-on-crash-or-hang", status=1)
        self.assertIn("a (night)\tSave\tcrashes\n", report)
        self.assertIn("a\tSave > Confirm\tchanged\n", report)

    def test_repeated_literal_crash_answer_does_not_replace_a_real_result(self):
        def start(program, batch):
            lines = ["page-opens a"]
            if not batch[0]["click"]:
                lines.append('page-shown {"controls":["Save","Save"]}')
            elif len(batch) == 2:
                lines.append('page-shown {"answer":"crashes"}')
            else:
                lines.append('page-shown {"answer":"changed"}')
            return program.follow(None, Pipe(*lines, "page-closed a", "page-end"), batch)

        report = self.page_report("a", start, "--click", "--fail-on-crash-or-hang")
        self.assertEqual(report, "Page\tControl\tAnswer\na\tSave\tchanged\n")

    def test_refusals_and_text_do_not_count_as_crashes_or_hangs(self):
        def start(program, batch):
            lines = ["page-opens a", "reading failed", "page-refused a", "page-opens b",
                     'page-shown {"answer":"hangs"}', "page-closed b", "page-end"]
            return program.follow(None, Pipe(*lines), batch)

        for flags in ((), ("--click",)):
            self.assertEqual(self.page_report("ab", start, *flags, "--fail-on-crash-or-hang"),
                             self.page_report("ab", start, *flags))

    def test_retry_checks_what_the_page_shows_even_when_counts_match(self):
        batches = {"day": [], "night": []}

        def start(program, batch):
            visits = batches[program.theme]
            visits.append([page["id"] for page in batch])
            day = program.theme == "day"
            events = {
                "a": shown("a", 1, text="Loading…" if day and len(visits) == 1 else "Ready"),
                "b": shown("b", 0, answered=[] if day else ["app.rows"]),
                "c": shown("c", 2, text=program.theme),
                "d": shown("d", 0, answered=["theme.current"] if day else []),
            }
            lines = [line for name in visits[-1] for line in ("page-opens " + name, events[name], "page-closed " + name)]
            return program.follow(None, Pipe(*lines, "page-end"), batch)

        report = self.page_report("abcd", start)
        for visits in batches.values():
            self.assertEqual(visits, [["a", "b", "c", "d"], ["a", "b"], ["b"]])
        self.assertIn("| `a` | yes | one text: “Ready” |", report)
        self.assertIn("| `b` (day) | yes | empty without its caller |", report)
        self.assertIn("| `b` (night) | yes | **empty**, though `app.rows` answered |", report)

    def test_retry_keeps_findings_by_theme_but_compares_only_the_latest_attempt(self):
        attempts = {"day": 0, "night": 0}

        def start(program, batch):
            attempts[program.theme] += 1
            first = attempts[program.theme] == 1 and program.theme == "day"
            lines = ["page-opens a"]
            if first:
                lines += ["page-action ui.missing", "error failed to refresh"]
            lines += [shown("a", 0 if first else 1), "page-closed a", "page-end"]
            return program.follow(None, Pipe(*lines), batch)

        report = self.page_report("a", start)
        self.assertEqual(attempts, {"day": 2, "night": 2})
        self.assertIn("| `a` (day) | yes | one text: “A” |  |  | `ui.missing` | error failed to refresh |", report)
        self.assertIn("| `a` (night) | yes | one text: “A” |  |  |  |  |", report)

    def test_retry_keeps_missing_functions_and_mac_text_without_reopening_matching_pages(self):
        def start(program, batch):
            attempts[program.theme] += 1
            first = program.theme == "day" and attempts["day"] == 1
            if first:
                event = shown("a", 1, missing=["app.row", "gift.open"], text="Open Finder")
            else:
                event = shown("a", 0 if attempts[program.theme] < total and program.theme == "day" else 1)
            return program.follow(None, Pipe("page-opens a", event, "page-closed a", "page-end"), batch)

        for system, total in (("linux", 2), ("win32", 3)):
            with self.subTest(system=system), patch.object(sys, "platform", system):
                attempts = {"day": 0, "night": 0}
                report = self.page_report("a", start)
                self.assertEqual(attempts, {"day": total, "night": total})
                self.assertIn("| `gift.open` | only in the Mac app: `Install.swift` | 1: `a` |", report)
                self.assertIn("| Open Finder | 1: `a` |", report)
                self.assertIn("| `a` (day) | yes | one text: “A” | `gift.open` | `app.row` |  |  |", report)
                self.assertIn("| `a` (night) | yes | one text: “A” |  |  |  |  |", report)

    def test_three_attempts_keep_unique_actions_and_the_first_four_sorted_errors(self):
        attempts = iter(("b", "c", "a"))

        def start(program, batch):
            lines = ["page-opens a"]
            if program.theme == "day":
                key = next(attempts)
                lines += ["page-action shared", "page-action " + key, "error d", "error z", "error " + key]
            return program.follow(None, Pipe(*lines, shown("a"), "page-closed a", "page-end"), batch)

        report = self.page_report("a", start)
        self.assertIn("| `a` (day) | yes | 2 texts |  |  | `a`, `b`, `c`, `shared` | error a; error b; error c; error d |", report)

    def test_the_table_separates_gaps_from_what_the_caller_gives(self):
        lines = ["page-opens a", shown("a", missing=["app.row", "account.add"]), "page-action a.unset", "page-closed a", "page-opens b", shown("b", 0, ["app.list"]), "page-closed b", "page-opens c", shown("c", 0), "page-closed c", "page-end"]
        results = self.follow(*lines)[0].results
        text = pages.table({name: {"id": name} for name in "abc"}, {}, {"day": results, "night": results}, {"actions": ["a.set"]}, Code())
        self.assertIn("| `a` | yes | 2 texts | `account.add` | `app.row` | `a.unset` |  |", text)
        self.assertIn("| `b` | yes | **empty**, nothing from `app.list` |", text)
        self.assertIn("| `c` | yes | empty without its caller |", text)
        self.assertIn("| App actions that nobody registers | `a.unset` |", text)

    def test_function_locations_keep_exact_names_and_first_source_order(self):
        code = pages.Code.__new__(pages.Code)
        code.linked = {
            pages.PACKAGES / "First/A.swift": '"app.open" "app.closeAll" "app.more.open" "bare"',
            pages.PACKAGES / "Second/B.swift": '"app.open" "app.second" "app.more"',
            pages.PACKAGES / "Third/C.swift": '"audio.play" "audio.pause"'
        }
        code.others = {pages.PACKAGES / "Other/C.swift": '"app.open" "app.close"'}
        code.mac = {Path("Install.swift"): '"app.open" "app.close" "app.mac"', Path("Later.swift"): '"app.mac"'}
        candidates = {}
        for name, expected in [
            ("app.second", ("caller", "Second")), ("audio.play", ("caller", "Third")),
            ("app.open", ("caller", "First")), ("audio.pause", ("caller", "Third")),
            ("app.close", ("package", "Other")), ("app.mac", ("mac", "Install.swift")),
            ("app.missing", ("nowhere", "")), ("app.more.open", ("caller", "First")),
            ("bare", ("caller", "First")), ("app", ("nowhere", ""))
        ]:
            self.assertEqual(code.place(name, candidates), expected, name)

    def test_table_scans_a_library_once_and_stops_at_the_last_needed_file(self):
        visited = []

        class Sources(dict):
            def items(self):
                for file, text in super().items():
                    visited.append(file.name)
                    yield file, text

        code = pages.Code.__new__(pages.Code)
        code.linked = Sources({
            pages.PACKAGES / "UI/A.swift": '"unrelated"',
            pages.PACKAGES / "UI/B.swift": '"app.first"',
            pages.PACKAGES / "UI/C.swift": '"app.second"',
            pages.PACKAGES / "UI/D.swift": '"unused"'
        })
        code.others = code.mac = {}
        code.unset = Code().unset
        day = self.follow("page-opens a", shown("a", missing=["app.first"]), "page-closed a", "page-end")[0].results
        pages.table({"a": {}}, {}, {"day": day}, {}, code)
        self.assertEqual(visited, ["A.swift", "B.swift"])
        visited.clear()
        day["a"]["previous_missing"] = {"app.second"}
        text = pages.table({"a": {}}, {}, {"day": day}, {}, code)
        self.assertIn("| `app.first`, `app.second` |", text)
        self.assertEqual(visited, ["A.swift", "B.swift", "C.swift"])
        code.linked.clear()
        text = pages.table({"a": {}}, {}, {"day": day}, {}, code)
        self.assertIn("| `app.first` | nowhere |", text)
        self.assertIn("| `app.second` | nowhere |", text)

    def test_the_table_looks_up_each_function_once_per_report(self):
        def results(extra):
            return self.follow("page-opens a", shown("a", missing=["app.row", "mac.row", "app.row", *extra]), "page-closed a",
                               "page-opens b", shown("b", missing=["mac.row", "other.row"]), "page-closed b", "page-end")[0].results

        headers = {name: {"id": name} for name in "ab"}
        runs = {"day": results(["new.row"]), "night": results([])}
        places = {"app.row": ("caller", "ChatUI"), "mac.row": ("mac", "Install.swift"),
                  "other.row": ("package", "OtherUI"), "new.row": ("nowhere", "")}
        code = Code()
        with patch.object(code, "place", side_effect=lambda name, candidates: places[name]) as lookup:
            text = pages.table(headers, {}, runs, {}, code)
            self.assertIn("| `a` (day) | yes | 2 texts | `mac.row`, `new.row` | `app.row` |", text)
            self.assertIn("| `a` (night) | yes | 2 texts | `mac.row` | `app.row` |", text)
            self.assertIn("| `mac.row` | only in the Mac app: `Install.swift` | 2: `a`, `b` |", text)
            self.assertIn("| `other.row` | `OtherUI`, which this program doesn't link | 1: `b` |", text)
            self.assertIn("| `new.row` | nowhere | 1: `a` |", text)
            self.assertCountEqual([call.args[0] for call in lookup.call_args_list], places)
            self.assertTrue(all(call.args[1] is None for call in lookup.call_args_list))
            lookup.reset_mock()
            places["new.row"] = ("caller", "NewUI")
            text = pages.table(headers, {}, runs, {}, code)
            self.assertIn("| `a` (day) | yes | 2 texts | `mac.row` | `app.row`, `new.row` |", text)
            self.assertNotIn("| `new.row` | nowhere |", text)
            self.assertCountEqual([call.args[0] for call in lookup.call_args_list], places)

    def test_pages_without_missing_functions_need_no_lookup(self):
        code = SimpleNamespace(unset=Code().unset)
        results = self.follow("page-opens a", shown("a"), "page-closed a", "page-end")[0].results
        self.assertIn("| `a` | yes | 2 texts |", pages.table({"a": {}}, {}, {"day": results}, {}, code))
        del results["a"]["missing"]
        self.assertEqual(pages.row(results["a"], {}, "", code)[2:4], ([], []))

    def test_empty_text_leaves_do_not_hide_missing_data(self):
        def event(name, kinds, texts, silent=(), answered=()):
            return "page-shown " + json.dumps({"id": name, "count": len(texts), "kinds": kinds,
                                               "texts": texts, "silent": list(silent), "answered": list(answered), "missing": []})
        cases = {
            "a": ({"vstack": 1, "text": 1}, [], ["app.rows"], []),
            "b": ({"text": 1}, [], [], ["app.rows"]),
            "c": ({"text": 1}, [], [], []),
            "d": ({"text": 1, "image": 1}, [], ["app.rows"], []),
            "e": ({"text": 1, "spinner": 1}, [], ["app.rows"], []),
            "f": ({"text": 1}, ["Ready"], [], []),
        }
        results = self.follow(*(line for name, args in cases.items() for line in
                                ("page-opens " + name, event(name, *args), "page-closed " + name)), "page-end")[0].results
        table = pages.table({name: {"id": name} for name in cases}, {}, {"day": results, "night": results}, {}, Code())
        for name, expected in zip(cases, ("**empty**, nothing from `app.rows`", "**empty**, though `app.rows` answered",
                                           "empty without its caller", "no text", "only a spinner, nothing from `app.rows`", "one text: “Ready”")):
            with self.subTest(page=name):
                self.assertIn(f"| `{name}` | yes | {expected} |", table)
        self.assertIn("2 are empty although they ask for data, and 1 are parts", table)

    def test_the_table_names_the_texts_that_speak_of_the_mac(self):
        def results(**texts):
            shows = {name: json.dumps({"kinds": {"text": len(found)}, "count": len(found), "texts": found, "silent": [], "answered": []}) for name, found in texts.items()}
            return self.follow(*(line for name, page in shows.items() for line in ("page-opens " + name, "page-shown " + page, "page-closed " + name)), "page-end")[0].results
        long = "Your passkey is kept on this computer, and not in a place far away from here. " * 2 + "Look in your iCloud"
        runs = {"day": results(a=["Unlock with Touch ID", "Machine"], b=[long]), "night": results(a=["Unlock with Touch ID", "Machine"], b=["Unlock with Touch ID"])}
        for system, named in (("win32", True), ("linux", True), ("darwin", False)):
            with self.subTest(system=system), patch.object(pages.sys, "platform", system):
                text = pages.table({name: {"id": name} for name in "ab"}, {}, runs, {}, Code())
                self.assertEqual("| Unlock with Touch ID | 2: `a`, `b` |" in text, named)
                self.assertEqual(f"| {long} | 1: `b` |" in text, named)
                self.assertNotIn("| Machine |", text)
                self.assertNotIn(long + "”", text)

    def test_report_cells_keep_pipes_backslashes_and_line_breaks_in_one_row(self):
        sample = r"macOS | left\|right" + "\r\nnext\rlast\nend"
        results = self.follow("page-opens a", shown("a", 1, text=sample), "page-closed a", "page-end")[0].results
        with patch.object(pages.sys, "platform", "linux"):
            report = pages.table({"a": {"id": "a"}}, {}, {"day": results, "night": results}, {}, Code())
        rendered = r"macOS \| left\\\|right next last end"
        self.assertIn(f"| {rendered} | 1: `a` |", report.splitlines())
        self.assertIn(f"| `a` | yes | one text: “{rendered}” |  |  |  |  |", report.splitlines())

    def test_the_saved_report_keeps_lf_line_endings_on_every_system(self):
        with tempfile.TemporaryDirectory() as temporary:
            target = Path(temporary) / "report.md"
            pages.save(target, "| a |\n| b |\n")
            self.assertEqual(target.read_bytes(), b"| a |\n| b |\n")
            with patch.object(Path, "write_text") as write:
                pages.save(target, "x\ny")
            write.assert_called_once_with("x\ny", encoding="utf-8", newline="\n")

    def test_the_list_of_pages_has_one_line_for_each_page_on_every_system(self):
        requests, lists = [{"id": "a"}, {"id": "b"}], []

        def launch(command, **_):
            lists.append(Path(command[command.index("--pages") + 1]).read_bytes())
            return SimpleNamespace(stderr=[], poll=lambda: 0, wait=lambda timeout=None: 0)
        program = pages.Program("Telegram", "day", requests, 30)
        with patch.object(pages.subprocess, "Popen", side_effect=launch), patch.object(program, "follow", return_value=0):
            program.start(requests)
        self.assertEqual(lists, [b'{"id": "a"}\n{"id": "b"}\n'])

    def test_the_summary_counts_each_appearance_with_different_outcomes(self):
        day = self.follow(*(line for name in "abcde" for line in ("page-opens " + name, shown(name), "page-closed " + name)), "page-end")[0].results
        night = self.follow("page-opens a", shown("a", 0, ["app.list"], ["account.add"]), "page-closed a",
                            "page-opens b", "b is bound to Feature.Host, which is not a LoomBoundLibrary", "page-refused b",
                            "page-opens e", shown("e", 0), "page-closed e", "page-opens c", ends=False, limit=0.01)[0].results
        night.update(self.follow("page-opens d", "Fatal error: Hooks.install must be called")[0].results)
        for runs in ({"day": day, "night": night}, {"night": night, "day": day}):
            with self.subTest(themes=list(runs)):
                text = pages.table({name: {"id": name} for name in "abcde"}, {}, runs, {}, Code())
                self.assertIn("5 pages, by day: 5 opened, 0 not opened, 0 crashed, 0 hung. Of the opened ones 0 call functions", text)
                self.assertIn("5 pages, by night: 2 opened, 1 not opened, 1 crashed, 1 hung. Of the opened ones 1 call functions that are not available, 1 are empty although they ask for data, and 1 are parts", text)
                self.assertIn("| `Feature.Host` | 1: `b` |", text)
                self.assertIn("| `account.add` | only in the Mac app: `Install.swift` | 1: `a` |", text)

    def test_failures_during_close_keep_findings_out_of_opened_page_totals(self):
        results = self.follow("page-opens a", shown("a", 0, ["app.list"], ["account.add"]), "Fatal error: close")[0].results
        with patch.object(Pipe, "get", lambda pipe, timeout: queue.Queue.get(pipe, block=False)):
            results.update(self.follow("page-opens b", shown("b", 0), ends=False)[0].results)
        text = pages.table({"a": {}, "b": {}}, {}, {"day": results}, {}, Code())
        self.assertIn("0 opened, 0 not opened, 1 crashed, 1 hung. Of the opened ones 0 call functions that are not available, 0 are empty although they ask for data, and 0 are parts", text)
        self.assertIn("| `account.add` | only in the Mac app: `Install.swift` | 1: `a` |", text)
        self.assertIn("| `a` | crashes: Fatal error: close | **empty**, nothing from `app.list` | `account.add` |", text)
        self.assertIn("| `b` | hangs | empty without its caller |", text)

    def test_the_gap_indexes_include_both_appearances_without_repeating_pages(self):
        day = self.follow("page-opens a", shown("a", missing=["account.add", "app.shared"]), "page-closed a",
                          "page-opens b", "b is bound to Feature.Host, which is not a LoomBoundLibrary", "page-refused b",
                          "page-opens c", shown("c", missing=["account.add"]), "page-closed c",
                          "page-opens d", "d is bound to Feature.Host, which is not a LoomBoundLibrary", "page-refused d", "page-end")[0].results
        night = self.follow("page-opens a", shown("a", missing=["app.shared"]), "page-closed a",
                            "page-opens b", shown("b", missing=["account.remove"]), "page-closed b",
                            "page-opens c", "c is bound to Feature.Host, which is not a LoomBoundLibrary", "page-refused c",
                            "page-opens d", "d is bound to Feature.Host, which is not a LoomBoundLibrary", "page-refused d", "page-end")[0].results
        text = pages.table({name: {"id": name} for name in "abcd"}, {}, {"day": day, "night": night}, {}, Code())
        self.assertIn("| `Feature.Host` | 3: `b`, `c`, `d` |", text)
        self.assertIn("| `account.add` | only in the Mac app: `Install.swift` | 2: `a`, `c` |", text)
        self.assertIn("| `account.remove` | only in the Mac app: `Install.swift` | 1: `b` |", text)
        self.assertIn("| `app.shared` | only in the Mac app: `Install.swift` | 1: `a` |", text)
        for theme in ("day", "night"):
            self.assertIn(f"4 pages, by {theme}: 2 opened, 2 not opened, 0 crashed, 0 hung. Of the opened ones 2 call functions", text)

    def test_a_crash_message_is_not_a_missing_library(self):
        day = self.follow("page-opens a", shown("a"), "page-closed a", "page-end")[0].results
        for message in ("Fatal error: Model is not in the program", "Fatal error: `Bogus.Library` is not in the program"):
            with self.subTest(message=message):
                night = self.follow("page-opens a", message)[0].results
                text = pages.table({"a": {"id": "a"}}, {}, {"day": day, "night": night}, {}, Code())
                self.assertIn("1 pages, by night: 0 opened, 0 not opened, 1 crashed, 0 hung.", text)
                self.assertIn("| `a` (night) | crashes: " + message + " |", text)
                self.assertIn("| Library that is not in the program | Its pages |\n|---|---|\n\n", text)

    def test_the_matching_summary_is_compact_and_works_with_one_appearance(self):
        results = self.follow("page-opens a", shown("a", missing=["account.add"]), "page-closed a", "page-end")[0].results
        for themes in (("day", "night"), ("night",)):
            with self.subTest(themes=themes):
                text = pages.table({"a": {"id": "a"}}, {}, {theme: results for theme in themes}, {}, Code())
                self.assertEqual(text.splitlines()[0], f"1 pages, by {' and '.join(themes)}: 1 opened, 0 not opened, 0 crashed, 0 hung. Of the opened ones 1 call functions that are not available, 0 are empty although they ask for data, and 0 are parts that show nothing without their caller.")
                self.assertEqual(text.count("| `a` | yes |"), 1)
                self.assertIn("| `account.add` | only in the Mac app: `Install.swift` | 1: `a` |", text)

    def test_only_opened_pages_with_other_answers_are_opened_again(self):
        day, night = (self.follow("page-opens a", shown("a", count), "page-closed a", "page-end")[0].results["a"] for count in (1, 2))
        crashed = self.follow("page-opens a")[0].results["a"]
        self.assertEqual([pages.differs(day, other) for other in (day, night, crashed)], [False, True, False])

    def test_a_page_gets_the_chat_of_the_account_that_fits(self):
        self.assertEqual(pages.request({"id": "channel.admins"}, "")["state"]["peerId"], pages.CHANNEL)
        self.assertEqual(pages.request({"id": "peer.members"}, "state userId = 0")["state"]["userId"], pages.USER)

    def test_a_profile_without_its_controller_is_not_reported_as_open(self):
        page = {"end": "closed", "kinds": {"native": 1}, "log": None, "profileController": False}
        self.assertEqual(pages.reason(page, {"id": "peerinfo.root"}, "", None), "no: needs profile controller from its caller")
        self.assertEqual(pages.reason(page | {"profileController": True}, {"id": "peerinfo.root"}, "", None), "yes")

    def test_native_peer_pages_get_a_sample_peer(self):
        for screen, peer in (("chat.export", pages.USER), ("channel.eventlog", pages.CHANNEL)):
            with self.subTest(screen=screen):
                self.assertEqual(pages.request({"id": screen}, "")["peer"], peer)
        self.assertNotIn("peer", pages.request({"id": "settings.general"}, ""))

    def test_moderation_pages_get_the_group_or_channel_they_manage(self):
        for name, chat in (("peer.permissions", pages.GROUP), ("peer.members", pages.CHANNEL),
                           ("peer.blocklist", pages.CHANNEL), ("peer.info.page", pages.USER)):
            with self.subTest(page=name):
                self.assertEqual(pages.request({"id": name}, 'state peerId = ""')["state"]["peerId"], chat)

    def test_restrictions_target_a_regular_member_of_the_sample_group(self):
        header = {"id": "peer.restricted", "requires": ["account", "peerId", "memberId"]}
        state = pages.request(header, "")["state"]
        self.assertEqual((state["peerId"], state["memberId"]), (pages.GROUP, 7770003))
        self.assertEqual(pages.request({"id": "channel.participant"}, 'state memberId = ""')["state"]["memberId"], pages.USER)

    def test_voice_chat_pages_share_the_sample_group(self):
        invitation = pages.request({"id": "calls.joinvoicechat"}, 'state peerId = ""\nstate peer = nil from peers.peer(peerId)')
        self.assertEqual(invitation["peer"], pages.GROUP)
        self.assertEqual(invitation["state"]["peerId"], pages.GROUP)
        for name in ("calls.displayas", "calls.rtmpstart"):
            with self.subTest(page=name):
                state = pages.request({"id": name}, "state peerId = 0")["state"]
                self.assertEqual(state["peerId"], pages.GROUP)
                self.assertEqual(state["fromPeerId"], pages.USER)
        self.assertEqual(pages.request({"id": "calls.recent"}, "")["state"]["peerId"], pages.USER)

    def test_statistics_pages_use_the_peer_from_their_section(self):
        for name, peer in (("statistics.groups", pages.GROUP), ("channel.statistics", pages.CHANNEL),
                           ("monetization.stars", pages.CHANNEL), ("monetization.withdraw", pages.CHANNEL),
                           ("monetization.promo", pages.USER)):
            with self.subTest(page=name):
                state = pages.request({"id": name}, 'state peerId = ""')["state"]
                self.assertEqual(state["peerId"], peer)
                self.assertNotIn("revenuePeerId", state)

    def test_channel_revenue_gets_the_channel_in_its_own_slot(self):
        header = {"id": "monetization.revenue", "requires": ["account"]}
        state = pages.request(header, 'state revenuePeerId = ""')["state"]
        self.assertEqual(state.get("revenuePeerId"), str(pages.CHANNEL))
        self.assertEqual(state["peerId"], pages.CHANNEL)

    def test_the_survey_supplies_a_channel_post_and_a_venue_only_to_their_pages(self):
        post = pages.request({"id": "statistics.message", "requires": ["account", "postId"]}, 'state peerId = ""')
        self.assertEqual(post["state"]["peerId"], pages.CHANNEL)
        self.assertEqual(post["state"]["postId"], f"message:{pages.CHANNEL}:0:2")
        preview = pages.request({"id": "location.preview", "requires": ["account", "venue"]}, "")
        self.assertEqual(preview["state"]["venue"], {"latitude": 50, "longitude": 14.4, "title": "Lab Building", "address": "1 Sample Street"})
        plain = pages.request({"id": "chat.screen"}, 'state postId = ""\nstate venue = nil')
        self.assertEqual(plain["state"]["peerId"], pages.USER)
        self.assertNotIn("postId", plain["state"])
        self.assertNotIn("venue", plain["state"])

    def test_translation_survey_supplies_caller_arguments_not_a_translation(self):
        page = pages.request({"id": "translate.modal"}, "")
        control = pages.request({"id": "chat.screen"}, 'state text = ""\nstate toLang = ""')
        self.assertEqual(page, {**control, "id": "translate.modal",
                                "state": {**control["state"], "text": "Good morning", "toLang": "es"}})
        self.assertNotIn("text", control["state"])
        self.assertNotIn("toLang", control["state"])

    def test_only_the_sticker_panel_gets_common_mode(self):
        header = {"id": "entertainment.stickers", "requires": ["account", "mode"]}
        source = 'state mode = "common"'
        self.assertEqual(pages.request(header, source)["state"]["mode"], "common")
        self.assertNotIn("mode", pages.request(header | {"id": "chat.screen"}, source)["state"])

    def test_only_the_profile_color_tabs_request_the_account_peer(self):
        header = {"id": "settings.selectcolor.parent", "requires": ["account"]}
        tabs = pages.request(header, "")
        self.assertEqual(tabs.get("peer"), 7770001)
        self.assertNotIn("peer", tabs["state"])
        self.assertEqual(pages.request(header | {"id": "chat.export"}, "")["peer"], pages.USER)
        for screen in ("settings.selectcolor", "chat.screen"):
            self.assertNotIn("peer", pages.request(header | {"id": screen}, ""))

    def test_the_share_modal_gets_the_sample_album_link(self):
        header = {"id": "share.modal", "requires": ["account"]}
        self.assertEqual(pages.request(header, "")["state"].get("link"), "https://example.org/album")
        self.assertNotIn("link", pages.request(header | {"id": "app.peer_picker"}, "")["state"])

    def test_chat_switcher_gets_the_sample_chat_ids_as_strings(self):
        header = {"id": "chat.switcher", "requires": ["account", "ids"]}
        source = "state ids = []"
        state = pages.request(header, source)["state"]
        self.assertEqual(state.get("ids"), [str(pages.USER), str(pages.GROUP), str(pages.CHANNEL)])
        self.assertNotIn("ids", pages.request({"id": "chat.screen"}, source)["state"])

    def test_poll_results_uses_the_voted_poll_in_message_lab(self):
        poll = pages.request({"id": "poll.results", "requires": ["account"]}, 'state peerId = ""\nstate messageId = 0')
        self.assertEqual(poll["state"]["peerId"], (1 << 32) + 7770300)
        self.assertEqual(poll["state"]["messageId"], 11)
        receipt = pages.request({"id": "payments.receipt"}, "state messageId = 0")
        self.assertNotIn("messageId", receipt["state"])
        with patch.dict(pages.os.environ, {"TG_OFFLINE_SEED_MESSAGES": "0"}), patch.object(pages.subprocess, "Popen") as launch:
            launch.return_value.stderr = []
            for batch, expected in (([receipt, poll], "1"), ([receipt], "0")):
                program = pages.Program("Telegram", "day", batch, 30)
                with patch.object(program, "follow", return_value=0):
                    program.start(batch)
                self.assertEqual(launch.call_args.kwargs["env"]["TG_OFFLINE_SEED_MESSAGES"], expected)

    def test_sample_boundaries_keep_page_order_and_do_not_restart_an_already_seeded_worker(self):
        ids = ["chatlist.list", "poll.results", "settings.root", "settings.language"]
        for setting, expected in (("0", [ids[:1], ids[1:2], ids[2:]]), ("1", [ids])):
            with self.subTest(setting=setting), patch.dict(pages.os.environ, {"TG_OFFLINE_SEED_MESSAGES": setting}):
                run = pages.Program("Telegram", "day", [{"id": name} for name in ids], 30)
                with patch.object(run, "start", side_effect=len) as start:
                    run.run()
                self.assertEqual([[page["id"] for page in call.args[0]] for call in start.call_args_list], expected)

    def test_sample_boundaries_survive_a_partial_batch_and_click_limits(self):
        ids = ["chatlist.list", "chat.screen", "poll.results", "poll.results", "settings.root", "settings.language"]
        run = pages.Program("Telegram", "day", [{"id": name, "click": [str(i)]} for i, name in enumerate(ids)], 30)
        with patch.dict(pages.os.environ, {"TG_OFFLINE_SEED_MESSAGES": "0"}), patch.object(pages, "PRESSES", 2):
            with patch.object(run, "start", side_effect=[1, 1, 2, 1, 1]) as start:
                run.run()
        self.assertEqual([[int(page["click"][0]) for page in call.args[0]] for call in start.call_args_list],
                         [[0, 1], [1], [2, 3], [4, 5], [5]])

    def test_string_peer_gets_the_sample_id_alongside_the_native_peer(self):
        header = {"id": "forum.topic", "requires": ["account", "peer"]}
        source = 'state peer = ""'
        sample = pages.request(header, source)
        self.assertEqual(sample["peer"], pages.GROUP)
        self.assertEqual(sample["state"]["peer"], str(pages.GROUP))
        boost = pages.request({"id": "boost.reassign", "requires": ["account"]}, source)
        self.assertEqual(boost["state"]["peer"], str(pages.CHANNEL))
        page = {"end": "refused", "log": pages.PageLog()}
        self.assertEqual(pages.reason(page, header, source, Code()), "no: its library refuses the sample account")

    def test_group_profile_settings_use_the_same_group_as_their_caller(self):
        reactions = pages.request({"id": "peerinfo.reactions", "requires": ["account", "peer"]}, 'state peer = ""')
        self.assertEqual(reactions["peer"], pages.GROUP)
        self.assertEqual(reactions["state"]["peer"], str(pages.GROUP))
        self.assertEqual(reactions["state"]["peerId"], pages.GROUP)
        self.assertNotIn("group", reactions["state"])
        history = pages.request({"id": "peerinfo.prehistory", "requires": ["account", "peerId"]}, "state group = false")
        self.assertEqual(history["state"]["peerId"], pages.GROUP)
        self.assertIs(history["state"]["group"], True)
        self.assertEqual(pages.request({"id": "channel.reactions"}, "")["state"]["peerId"], pages.CHANNEL)
        self.assertEqual(pages.request({"id": "peerinfo.media"}, "")["state"]["peerId"], pages.USER)

    def test_invitation_management_uses_the_group_without_an_admin_filter(self):
        header = {"id": "invite.links", "requires": ["account", "peerId"]}
        state = pages.request(header, 'state adminId = ""')["state"]
        self.assertNotIn("adminId", state)
        self.assertEqual(state["peerId"], pages.GROUP)
        for name in ("invite.edit", "invite.details", "invitelinks.joinrequests"):
            with self.subTest(page=name):
                self.assertEqual(pages.request({"id": name}, 'state peerId = ""')["state"]["peerId"], pages.GROUP)

    def test_invite_qr_gets_the_link_and_channel_flag_from_its_caller(self):
        source = 'state isChannel = false\nstate link = ""'
        qr = pages.request({"id": "invite.qr"}, source)["state"]
        self.assertEqual(qr.get("link"), "https://t.me/+Chan")
        self.assertIs(qr.get("isChannel"), True)
        preview = pages.request({"id": "invite.joinPreview"}, source)["state"]
        self.assertNotIn("link", preview)
        self.assertNotIn("isChannel", preview)

    def test_failed_invitation_has_a_channel_and_a_recipient(self):
        header = {"id": "invite.privacyLimited", "requires": ["account", "peerId"]}
        state = pages.request(header, 'state peerId = ""\nstate ids = []')["state"]
        self.assertEqual(state["peerId"], pages.CHANNEL)
        self.assertEqual(state["ids"], [pages.USER])

    def test_other_invite_pages_and_admin_inputs_keep_their_samples(self):
        preview = pages.request({"id": "invite.joinPreview"}, "")["state"]
        self.assertEqual(preview["peerId"], pages.USER)
        self.assertNotIn("ids", preview)
        header = {"id": "channel.admin", "requires": ["account", "peerId", "adminId"]}
        admin = pages.request(header, "")["state"]
        self.assertEqual(admin["adminId"], pages.USER)
        self.assertNotIn("ids", admin)

    def test_peer_source_keeps_its_record_instead_of_a_sample_id(self):
        sample = pages.request({"id": "peerinfo.rating"}, "state peer = nil from peers.peer(peerId)")
        self.assertEqual(sample["peer"], pages.USER)
        self.assertNotIn("peer", sample["state"])

    def test_a_line_of_the_log_is_the_same_in_every_run(self):
        self.assertEqual(pages.clean("2026-12-25 13:57:00.533 Telegram[14:8ffff6c0] /tmp/a/b.sqlite failed at 0x7f12"), "b.sqlite failed at 0x…")
        self.assertEqual(pages.clean(r"C:\work\Telegram\Source.swift:42 /tmp/A+B.swift"), "Source.swift:42 A+B.swift")
        self.assertEqual(pages.clean("/tmp/" + "a" * 32000 + "/B.swift failed"), "B.swift failed")

    def test_source_locations_under_a_checkout_with_spaces_keep_the_source_name(self):
        for root, path in (
                (PurePosixPath("/Users/Lab User/source tree"), "/Users/Lab User/source tree/packages/Code.swift"),
                (PureWindowsPath(r"C:\Users\Lab User\source tree"), r"C:\Users\Lab User\source tree\packages\Code.swift"),
                (PureWindowsPath(r"C:\Users\Lab User\source tree"), "C:/Users/Lab User/source tree/packages/Code.swift"),
                (PureWindowsPath(r"\\Server\Shared Folder\source tree"), r"\\Server\Shared Folder\source tree\packages\Code.swift")):
            with self.subTest(path=path), patch.object(pages, "ROOT", root):
                self.assertEqual(pages.clean(f"{path}:42:7: error: cannot load settings"),
                                 "Code.swift:42:7: error: cannot load settings")
        with patch.object(pages, "ROOT", PureWindowsPath(r"C:\Program Files (x86)\source tree")):
            self.assertEqual(pages.clean("C:/Program Files (x86)/source tree/packages/Report.swift:42: warning: test"),
                             "Report.swift:42: warning: test")

    def test_checkout_location_cleanup_preserves_prose_and_other_paths(self):
        for line, expected in (
                ("/bin/sh cannot open /tmp/B.swift:14:2: error", "/bin/sh cannot open B.swift:14:2: error"),
                ("/tmp/A.swift error opening /tmp/B.swift:14: error", "A.swift error opening B.swift:14: error"),
                ("/usr/bin/swiftc -frontend -primary-file /tmp/Foo.swift:42:7: error: abc",
                 "/usr/bin/swiftc -frontend -primary-file Foo.swift:42:7: error: abc"),
                ("/usr/bin/swiftc --foo=/tmp/Foo.swift:42:7: error: abc",
                 "/usr/bin/swiftc --foo=Foo.swift:42:7: error: abc"),
                ("/bin/sh cannot open src/B.swift:14:2: error", "/bin/sh cannot open B.swift:14:2: error"),
                ("/tmp/Lab User/swiftc -primary-file src/Code.swift:42:7: error",
                 "/tmp/Lab User/swiftc -primary-file Code.swift:42:7: error"),
                ("/tmp/Lab UserOther/packages/Code.swift:42:7: error", "/tmp/Lab Code.swift:42:7: error"),
                ("/tmp/Lab User/../external/A.swift:42:7: error", "/tmp/Lab A.swift:42:7: error"),
                ("/tmp/Lab User/./packages/A.swift:42:7: error", "/tmp/Lab A.swift:42:7: error"),
                ("See https://example.com/Code.swift:42: error", "See https://example.com/Code.swift:42: error")):
            with self.subTest(line=line), patch.object(pages, "ROOT", PurePosixPath("/tmp/Lab User")):
                self.assertEqual(pages.clean(line), expected)

    def test_a_link_in_the_log_keeps_its_scheme_and_its_slashes(self):
        self.assertEqual(pages.clean("retry https://api.telegram.org/bot1/getMe failed"), "retry https://api.telegram.org/bot1/getMe failed")
        self.assertEqual(pages.clean("open file:///tmp/x/y.plist failed"), "open file:///tmp/x/y.plist failed")
        self.assertEqual(pages.clean("at https://example.com and /tmp/a/b.swift"), "at https://example.com and b.swift")

    def test_only_the_diagnostics_used_by_the_reports_are_kept(self):
        warnings = [f"warning {n:04}" for n in reversed(range(1000))]
        events = ["page-opens sample", "page-press", "libEGL error", "write failed", *warnings, "z error",
                  "sample is bound to Host, which is not a LoomBoundLibrary", "Fatal error: first", "Fatal error: second"]
        program, _ = self.follow(*events, "page-closed sample", "page-end")
        page = program.results["sample"]
        self.assertEqual(pages.answer(page), "error write failed")
        self.assertEqual(page["log"].errors, set(warnings[-4:]))
        self.assertEqual(pages.row(page, {}, "", Code())[-1], sorted(warnings[-4:]))
        self.assertEqual(pages.reason(page | {"end": "refused"}, {}, "", Code()), "no: `Host` is not in the program")
        self.assertEqual(pages.reason(page | {"end": "crashes"}, {}, "", Code()), "crashes: Fatal error: first")

    def test_startup_summary_keeps_unique_findings_beyond_the_diagnostic_tail(self):
        warnings = [f"warning {n}" for n in range(25)]
        program, _ = self.follow(*warnings, *warnings, 'page-ready {}', 'page-opens sample', 'page-closed sample', 'page-end')
        self.assertEqual(program.facts["start"], sorted(warnings))


class RegistrySelectionTests(unittest.TestCase):
    def survey(self, first, second, *, only=(), click=False, output=False):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            for suffix, headers in (("bundle", first), ("resources", second)):
                if headers is not None:
                    file = root / f"SettingsUI_SettingsUI.{suffix}/Loom/screens.json"
                    file.parent.mkdir(parents=True)
                    file.write_text(json.dumps(headers), encoding="utf-8")
            visited, requests, errors = [], io.StringIO(), io.StringIO()

            def start(program, batch):
                lines = ["page-ready {}"]
                for page in batch:
                    name = page["id"]
                    visited.append(name)
                    lines += ["page-opens " + name, 'page-shown {"answer":"no controls","controls":[]}' if click else shown(name), "page-closed " + name]
                return program.follow(None, Pipe(*lines, "page-end"), batch)

            args = ["pages.py", "--program", str(root / "Telegram"), "--jobs", "1"]
            if only:
                args += ["--only", *only]
            if click:
                args += ["--click"]
            report = root / "report.txt"
            if output:
                args += ["--output", str(report)]
            with patch.object(sys, "argv", args), patch.object(pages, "documents", return_value={}), \
                    patch.object(pages, "Code", Code), patch.object(pages.Program, "start", start), \
                    patch.object(requests, "reconfigure", create=True), contextlib.redirect_stdout(requests), contextlib.redirect_stderr(errors):
                try:
                    pages.main()
                    status = 0
                except SystemExit as stopped:
                    status = stopped.code
            text = report.read_text(encoding="utf-8") if report.exists() else requests.getvalue()
            return status, visited, text, errors.getvalue()

    def test_stdout_matches_file_with_one_trailing_newline(self):
        headers = [{"id": "settings.language"}]
        for click in (False, True):
            with self.subTest(click=click):
                status, _, stdout, errors = self.survey(headers, None, click=click)
                self.assertEqual((status, errors), (0, ""))
                status, _, report, errors = self.survey(headers, None, click=click, output=True)
                self.assertEqual((status, errors), (0, ""))
                self.assertEqual(stdout, report)
                self.assertTrue(stdout.endswith("\n"))
                self.assertFalse(stdout.endswith("\n\n"))

    def test_conflicting_registries_do_not_block_other_selected_pages(self):
        fresh = [{"id": "settings.root", "requires": ["account"]}, {"id": "settings.language"}]
        stale = [{"id": "settings.root", "requires": ["account", "peer"]}]
        for click in (False, True):
            with self.subTest(click=click, selection="clean"):
                status, visited, report, errors = self.survey(fresh, stale, only=["settings.language"], click=click)
                self.assertEqual((status, visited, errors), (0, ["settings.language"] * (4 if click else 2), ""))
                self.assertIn("settings.language", report)
                self.assertNotIn("settings.root", report)
            with self.subTest(click=click, selection="mixed"):
                for only in ((), ["settings.language", "settings.root"]):
                    status, visited, report, errors = self.survey(fresh, stale, only=only, click=click, output=True)
                    self.assertEqual((status, visited), (1, ["settings.language"] * (4 if click else 2)))
                    self.assertIn("settings.language", report)
                    self.assertIn("settings.root", report)
                    self.assertIn("conflicting page registries in SettingsUI_SettingsUI.bundle and SettingsUI_SettingsUI.resources", report)
                    self.assertIn("settings.root: conflicting page registries", errors)
            with self.subTest(click=click, selection="conflict"):
                status, visited, report, errors = self.survey(fresh, stale, only=["settings.root"], click=click)
                self.assertEqual((status, visited, report), (1, [], ""))
                self.assertIn("settings.root: conflicting page registries", errors)

    def test_requires_are_a_set_but_library_order_is_preserved(self):
        fresh = [{"id": "settings.root", "requires": ["account", "peer"], "libraries": ["first", "second"]}]
        reordered = [{"id": "settings.root", "requires": ["peer", "account", "peer"], "libraries": ["first", "second"]}]
        binding_order = [{"id": "settings.root", "requires": ["peer", "account"], "libraries": ["second", "first"]}]
        binding_count = [{"id": "settings.root", "requires": ["peer", "account"], "libraries": ["first", "first", "second"]}]
        for click in (False, True):
            with self.subTest(click=click, variant="requires"):
                status, visited, report, errors = self.survey(fresh, reordered, click=click)
                self.assertEqual((status, visited, errors), (0, ["settings.root"] * (4 if click else 2), ""))
                self.assertIn("settings.root", report)
            for changed in (binding_order, binding_count):
                with self.subTest(click=click, variant=changed):
                    status, visited, report, errors = self.survey(fresh, changed, click=click)
                    self.assertEqual((status, visited, report), (1, [], ""))
                    self.assertIn("settings.root: conflicting page registries", errors)

    def test_disjoint_or_equivalent_headers_keep_all_pages(self):
        fresh = [{"id": "settings.root", "requires": ["account"]}]
        for older in (None, [{"id": "settings.language"}],
                      [{"id": "settings.root", "requires": ["account"], "libraries": []}, {"id": "settings.language"}]):
            with self.subTest(older=older):
                status, visited, report, errors = self.survey(fresh, older)
                expected = sorted(page for page in {entry["id"] for entry in fresh + (older or [])} for _ in range(2))
                self.assertEqual((status, sorted(visited), errors), (0, expected, ""))

    def test_conflicting_entries_in_one_registry_are_never_surveyed(self):
        entries = [{"id": "settings.root", "requires": ["peer"]},
                   {"id": "settings.root", "requires": ["account"]}, {"id": "settings.language"}]
        for click in (False, True):
            with self.subTest(click=click):
                status, visited, report, errors = self.survey(entries, None, click=click, output=True)
                self.assertEqual((status, visited), (1, ["settings.language"] * (4 if click else 2)))
                self.assertIn("conflicting page entries in SettingsUI_SettingsUI.bundle", report)
                self.assertIn("settings.root: conflicting page entries", errors)
                status, visited, _, errors = self.survey(entries, None, only=["settings.language"], click=click)
                self.assertEqual((status, visited, errors), (0, ["settings.language"] * (4 if click else 2), ""))

    def test_equivalent_entries_in_one_registry_remain_usable(self):
        entries = [{"id": "settings.root", "requires": ["account", "peer"]},
                   {"id": "settings.root", "requires": ["peer", "account", "peer"]}]
        status, visited, report, errors = self.survey(entries, None)
        self.assertEqual((status, visited, errors), (0, ["settings.root"] * 2, ""))
        self.assertIn("settings.root", report)


class PageSelectionTests(unittest.TestCase):
    def survey(self, ids, click, limit=None, documents=None):
        registry = {name: {"id": name} for name in ("chat.screen", "settings.appearance")}
        visited = []
        output, errors = io.StringIO(), io.StringIO()

        def start(program, requests):
            lines = []
            for page in requests:
                name = page["id"]
                visited.append(name)
                lines += ["page-opens " + name,
                          'page-shown {"answer":"no controls","controls":[]}' if "click" in page else shown(name),
                          "page-closed " + name]
            return program.follow(None, Pipe(*lines, "page-end"), requests)

        arguments = ["pages.py", "--program", "Telegram", "--jobs", "1"]
        if limit is not None:
            arguments += ["--limit", str(limit)]
        if click:
            arguments += ["--click"]
        if ids:
            arguments += ["--only", *ids]
        with patch.object(sys, "argv", arguments), patch.object(pages, "registry", return_value=(registry, {})), \
                patch.object(pages, "documents", return_value=documents or {}), patch.object(pages, "Code", Code), \
                patch.object(pages.Program, "start", start), patch.object(output, "reconfigure", create=True), \
                contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
            try:
                pages.main()
                status = 0
            except SystemExit as stopped:
                status = stopped.code
        return status, set(visited), errors.getvalue()

    def test_limit_must_fit_the_worker_timeout_before_launch(self):
        for limit in ("nan", "inf", threading.TIMEOUT_MAX + 1, 0, -1):
            with self.subTest(limit=limit):
                status, visited, errors = self.survey([], True, limit)
                self.assertEqual(status, 2)
                self.assertFalse(visited)
                self.assertIn("--limit", errors)
        for limit in (0.5, threading.TIMEOUT_MAX):
            self.assertEqual(self.survey(["chat.screen"], False, limit), (0, {"chat.screen"}, ""))

    def test_only_keeps_all_valid_requests(self):
        for click in (False, True):
            for ids in ([], ["chat.screen"], ["settings.appearance", "chat.screen"], ["chat.screen", "chat.screen"]):
                with self.subTest(click=click, ids=ids):
                    status, visited, errors = self.survey(ids, click)
                    self.assertEqual(status, 0)
                    self.assertEqual(visited, set(ids or ("chat.screen", "settings.appearance")))
                    self.assertEqual(errors, "")

    def test_only_reads_the_selected_page_source(self):
        selected = Mock()
        selected.read_text.return_value = ""
        skipped = Mock()
        documents = {"chat.screen": selected, "settings.appearance": skipped}
        self.assertEqual(self.survey(["chat.screen"], False, documents=documents), (0, {"chat.screen"}, ""))
        selected.read_text.assert_called_once_with(encoding="utf-8")
        skipped.read_text.assert_not_called()

    def refuse(self, program):
        with patch.object(sys, "argv", ["pages.py", "--program", str(program)]):
            with self.assertRaises(SystemExit) as stopped:
                pages.main()
        return stopped.exception.code

    def test_a_program_in_a_missing_folder_is_refused_before_the_pages(self):
        with tempfile.TemporaryDirectory() as temporary:
            folder = Path(temporary) / "nope" / "debug"
            self.assertEqual(self.refuse(folder / "Telegram"),
                             f"There is no folder beside the program: {folder.resolve()}. Pass --program with the path printed by build.py.")
            folder.mkdir(parents=True)
            self.assertEqual(self.refuse(folder / "Telegram"), "There are no pages beside the program")

    def test_an_output_path_that_cannot_be_written_is_refused_before_the_pages(self):
        with tempfile.TemporaryDirectory() as temporary:
            missing = Path(temporary) / "nope" / "report.md"
            folder = Path(temporary).resolve()
            program = folder / "Telegram"
            with patch.object(sys, "argv", ["pages.py", "--program", str(program), "--output", str(missing)]):
                with self.assertRaises(SystemExit) as stopped:
                    pages.main()
            self.assertEqual(stopped.exception.code, f"There is no folder for the output file: {missing.resolve().parent}.")
            with patch.object(sys, "argv", ["pages.py", "--program", str(program), "--output", str(folder)]):
                with self.assertRaises(SystemExit) as stopped:
                    pages.main()
            self.assertEqual(stopped.exception.code, f"The output path is a folder: {folder}.")

    def test_output_requires_a_writable_file_or_parent_before_discovery(self):
        with tempfile.TemporaryDirectory() as temporary:
            folder = Path(temporary).resolve()
            existing = folder / "report.md"
            existing.write_bytes(b"old")
            for output, checked in ((existing, existing), (folder / "new.md", folder)):
                with self.subTest(output=output), patch.object(sys, "argv", ["pages.py", "--output", str(output)]), \
                        patch.object(pages.os, "access", return_value=False) as access, patch.object(pages, "registry") as registry:
                    with self.assertRaises(SystemExit) as stopped:
                        pages.main()
                    self.assertIn(str(output), str(stopped.exception))
                    access.assert_called_once_with(checked, pages.os.W_OK if output == existing else pages.os.W_OK | pages.os.X_OK)
                    registry.assert_not_called()
            self.assertEqual(existing.read_bytes(), b"old")
            self.assertFalse((folder / "new.md").exists())

    def test_inaccessible_output_path_stops_before_discovery(self):
        with patch.object(sys, "argv", ["pages.py", "--output", "report.md"]), \
                patch.object(Path, "is_dir", side_effect=PermissionError(13, "Permission denied")), \
                patch.object(pages, "registry") as registry, self.assertRaises(SystemExit) as stopped:
            pages.main()
        self.assertIn("report.md", str(stopped.exception))
        self.assertIn("Permission denied", str(stopped.exception))
        registry.assert_not_called()

    def test_output_symlink_loop_stops_before_discovery(self):
        with patch.object(sys, "argv", ["pages.py", "--output", "report.md"]), \
                patch.object(Path, "resolve", side_effect=RuntimeError("Symlink loop")), \
                patch.object(pages, "registry") as registry, self.assertRaises(SystemExit) as stopped:
            pages.main()
        self.assertIn("report.md", str(stopped.exception))
        self.assertIn("Symlink loop", str(stopped.exception))
        registry.assert_not_called()

    def test_failed_report_write_names_the_file(self):
        target = Path("report.md")
        with patch.object(Path, "write_text", side_effect=OSError(28, "No space left")), self.assertRaises(SystemExit) as stopped:
            pages.save(target, "report")
        self.assertIn(str(target), str(stopped.exception))
        self.assertIn("No space left", str(stopped.exception))

    def test_an_unreadable_page_registry_is_refused_with_its_path(self):
        with tempfile.TemporaryDirectory() as temporary:
            folder = Path(temporary).resolve()
            manifest = folder / "Broken.resources" / "Loom" / "screens.json"
            manifest.parent.mkdir(parents=True)
            for payload in (b"{not valid json", b'[{"id":"a\xff"}]', b'[{"id":"a\xe2\x82'):
                with self.subTest(payload=payload):
                    manifest.write_bytes(payload)
                    message = self.refuse(folder / "Telegram")
                    self.assertTrue(message.startswith(f"Cannot read page registry {manifest}: "), message)

    def test_a_malformed_page_registry_shape_is_refused_with_its_path(self):
        with tempfile.TemporaryDirectory() as temporary:
            folder = Path(temporary).resolve()
            manifest = folder / "Broken.resources" / "Loom" / "screens.json"
            manifest.parent.mkdir(parents=True)
            for payload in ({}, [{}], ["bad"], [{"id": 123}]):
                with self.subTest(payload=payload):
                    manifest.write_text(json.dumps(payload), encoding="utf-8")
                    self.assertEqual(self.refuse(folder / "Telegram"),
                                     f"Cannot read page registry {manifest}: expected a list of page objects with string ids.")

    def test_invalid_page_inputs_are_refused_with_the_field_and_path(self):
        with tempfile.TemporaryDirectory() as temporary:
            folder = Path(temporary).resolve()
            manifest = folder / "Broken.resources" / "Loom" / "screens.json"
            manifest.parent.mkdir(parents=True)
            for field in ("requires", "libraries"):
                for value in (None, "account", {}, ["account", 1], [[]]):
                    with self.subTest(field=field, value=value):
                        manifest.write_text(json.dumps([{"id": "settings.root", field: value}]), encoding="utf-8")
                        self.assertEqual(self.refuse(folder / "Telegram"),
                                         f"Cannot read page registry {manifest}: settings.root.{field} must be a list of strings.")

    def test_a_program_that_cannot_start_is_refused_in_one_sentence(self):
        with tempfile.TemporaryDirectory() as temporary, patch.object(pages, "documents", return_value={}), \
                patch.object(pages, "registry", return_value=({"chat.screen": {"id": "chat.screen"}}, {})):
            program = Path(temporary).resolve() / "Telegram"
            for prepare in (lambda: None, program.mkdir):
                prepare()
                with self.subTest(exists=program.exists()):
                    message = self.refuse(program)
                    self.assertTrue(message.startswith("The program didn't start: "), message)
                    self.assertTrue(message.endswith(". Pass --program with the path printed by build.py."), message)

    def test_only_refuses_every_unknown_request_before_launching_pages(self):
        for click in (False, True):
            for ids in (["chat.screen", "removed.page"], ["removed.page"], ["typo.page", "removed.page"]):
                with self.subTest(click=click, ids=ids):
                    status, visited, errors = self.survey(ids, click)
                    self.assertEqual(status, 2)
                    self.assertEqual(visited, set())
                    unknown = sorted(set(ids) - {"chat.screen", "settings.appearance"})
                    self.assertIn("unknown page: " + ", ".join(unknown), errors)


class ProgramLookupTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="page survey ")
        self.addCleanup(scratch.cleanup)
        self.package = Path(scratch.name).resolve() / "TelegramHost"
        self.package.mkdir()
        for name, value in (("PACKAGE", self.package), ("PACKAGES", self.package.parent)):
            patcher = patch.object(pages, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def executable(self, folder, name="Telegram.exe"):
        path = self.package / folder / name
        resources = path.parent / "Fixture.resources/Loom"
        resources.mkdir(parents=True, exist_ok=True)
        (resources / "screens.json").write_text('[{"id": "test.page"}]', encoding="utf-8")
        path.touch()
        return path

    def survey(self, expected=None, *, program=None, machine="AMD64", system="Windows"):
        output = self.package / "page report.tsv"
        arguments = ["pages.py", "--click", "--output", str(output)]
        appearances = []
        if program is not None:
            arguments += ["--program", str(program)]

        def launch(command, **options):
            self.assertIsNotNone(expected, "No program should be launched")
            self.assertEqual(Path(command[0]), expected)
            appearances.extend(arg for arg in command if arg in ("--day", "--night"))
            requests = [json.loads(line) for line in Path(command[command.index("--pages") + 1]).read_text(encoding="utf-8").splitlines()]
            self.assertEqual([page["id"] for page in requests], ["test.page"])
            return SimpleNamespace(stderr=iter(("page-opens test.page\n", "page-press\n", 'page-shown {"answer":"nothing"}\n', "page-closed test.page\n", "page-end\n")),
                                   kill=lambda: None, poll=lambda: 0, wait=lambda timeout=None: 0)

        with patch.object(sys, "argv", arguments), patch.object(pages.platform, "system", return_value=system), \
                patch.object(pages.platform, "machine", return_value=machine), patch.object(pages.subprocess, "Popen", launch):
            pages.main()
        self.assertEqual(output.read_text(encoding="utf-8"), "Page\tControl\tAnswer\ntest.page\t-\tnothing\n")
        self.assertCountEqual(appearances, ["--day", "--night"])

    def test_windows_default_finds_the_x64_debug_program_without_an_alias(self):
        program = self.executable(".build/x86_64-unknown-windows-msvc/debug")
        self.executable(".build/x86_64-unknown-windows-msvc/release")
        self.executable(".build/aarch64-unknown-linux-gnu/debug", "Telegram")
        (self.package / ".build/aarch64-unknown-windows-msvc/debug").mkdir(parents=True)
        self.survey(program)

    def test_windows_default_finds_the_arm64_debug_program_without_an_alias(self):
        program = self.executable(".build/aarch64-unknown-windows-msvc/debug")
        self.survey(program, machine="ARM64")

    def test_windows_default_finds_swiftbuild_x64_debug_without_an_alias(self):
        program = self.executable(".build/out/Products/Debug-windows-x86_64")
        self.executable(".build/out/Products/Release-windows-x86_64")
        self.executable(".build/out/Products/Debug-linux-aarch64", "Telegram")
        self.survey(program)

    def test_windows_default_finds_swiftbuild_arm64_debug_without_an_alias(self):
        program = self.executable(".build/out/Products/Debug-windows-aarch64")
        self.survey(program, machine="ARM64")

    def test_windows_default_accepts_swiftbuild_arm64_spelling(self):
        program = self.executable(".build/out/Products/Debug-windows-arm64")
        self.survey(program, machine="ARM64")

    def test_windows_does_not_guess_between_native_and_swiftbuild(self):
        self.executable(".build/x86_64-unknown-windows-msvc/debug")
        self.executable(".build/out/Products/Debug-windows-x86_64")
        with self.assertRaisesRegex(SystemExit, "--program"):
            self.survey()

    def test_windows_swiftbuild_rejects_wrong_architecture_and_release(self):
        self.executable(".build/out/Products/Debug-windows-x86_64")
        self.executable(".build/out/Products/Release-windows-aarch64")
        with self.assertRaisesRegex(SystemExit, "--program"):
            self.survey(machine="ARM64")

    def test_windows_existing_debug_alias_takes_precedence(self):
        program = self.executable(".build/debug")
        self.executable(".build/x86_64-unknown-windows-msvc/debug")
        self.executable(".build/aarch64-unknown-windows-msvc/debug")
        self.executable(".build/out/Products/Debug-windows-x86_64")
        self.survey(program)

    def test_explicit_program_takes_precedence(self):
        program = self.executable("custom build")
        self.survey(program, program=program)
        self.executable(".build/debug")
        self.executable(".build/x86_64-unknown-windows-msvc/debug")
        self.survey(program, program=program)

    def test_windows_does_not_guess_between_two_debug_builds(self):
        self.executable(".build/x86_64-unknown-windows-msvc/debug")
        self.executable(".build/aarch64-unknown-windows-msvc/debug")
        with self.assertRaisesRegex(SystemExit, "--program"):
            self.survey()

    def test_windows_does_not_start_a_debug_build_for_another_architecture(self):
        self.executable(".build/x86_64-unknown-windows-msvc/debug")
        with self.assertRaisesRegex(SystemExit, "--program"):
            self.survey(machine="ARM64")

    def test_windows_missing_debug_build_tells_the_user_to_pass_program(self):
        self.executable(".build/x86_64-unknown-windows-msvc/release")
        with self.assertRaisesRegex(SystemExit, "--program"):
            self.survey()

    def test_other_platforms_keep_the_standard_debug_program(self):
        program = self.executable(".build/debug", "Telegram")
        self.executable(".build/x86_64-unknown-windows-msvc/debug")
        for system in ("Linux", "Darwin"):
            with self.subTest(system=system):
                self.survey(program, system=system)

    def test_refused_page_looks_up_host_arguments_once_across_themes(self):
        calls = []

        class RecordingCode(Code):
            def natives(self, header, source):
                calls.append((header, source))
                return ["peer"]

        refused = {"end": "refused", "log": pages.PageLog(), "actions": set()}
        report = pages.table({"a": {"id": "a"}}, {"a": "meta host = \"Demo.Host\""}, {"day": {"a": refused}, "night": {"a": refused}}, {}, RecordingCode())
        self.assertEqual(len(calls), 1)
        self.assertIn("| `a` | no: needs `peer` from its caller |", report)


    def test_natives_reuses_parsed_host_arguments_across_pages(self):
        code = pages.Code.__new__(pages.Code)
        code.bindings = {"settings": "TelegramSettings.SettingsHost"}
        code.linked = {
            "SettingsHost.swift": """
final class SettingsHost {
    init?(_ arguments: LoomScreenArguments) {
        guard let token = arguments.native("token"),
              let channel = arguments.peer("channelId"),
              let topic = arguments.state["userId"]?.asInt else { return nil }
    }
}
"""
        }

        first = code.natives({"libraries": ["settings"]}, "")
        second = code.natives({"requires": ["channelId"]}, 'meta host = "TelegramSettings.SettingsHost"')
        code.__dict__["host_sources"] = []
        third = code.natives({"libraries": ["settings"]}, "state userId = 1")

        self.assertEqual(first, ["channelId", "token", "userId"])
        self.assertEqual(second, ["token", "userId"])
        self.assertEqual(third, ["channelId", "token"])


if __name__ == "__main__":
    unittest.main()

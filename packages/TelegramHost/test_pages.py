import json
import queue
import sys
import unittest
from unittest.mock import patch
from pathlib import Path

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
    def place(self, function):
        return ("caller", "ChatUI") if function == "app.row" else ("mac", "Install.swift")

    def natives(self, header, source):
        return ["gift"] if "gift" in source else []

    def unset(self):
        return ["AHooks"], ["BHooks"], ["openA"], {"a.set", "a.unset"}


def shown(name, count=2, silent=(), missing=()):
    return "page-shown " + json.dumps({"id": name, "count": count, "kinds": {"text": count} if count else {"vstack": 1}, "texts": ["A"] * count, "silent": list(silent), "answered": [], "missing": list(missing)})


class PagesTests(unittest.TestCase):
    def test_the_host_gets_one_json_record_per_lf_on_every_platform(self):
        requests = [{"id": name, "click": []} for name in "ab"]
        def check(command, **kwargs):
            data = Path(command[command.index("--pages") + 1]).read_bytes()
            self.assertNotIn(b"\r", data)
            self.assertEqual([json.loads(line) for line in data.splitlines()], requests)
            raise StopIteration
        with patch.object(pages.subprocess, "Popen", check), self.assertRaises(StopIteration):
            pages.Program("Telegram", "day", requests, 1).start(requests)

    def test_an_empty_batch_cannot_repeat_forever(self):
        program = pages.Program("Telegram", "day", [{"id": "a"}], 1)
        with patch.object(program, "start", side_effect=[0, 1]), self.assertRaises(SystemExit):
            program.run()

    def test_clicks_on_the_same_page_are_separate_and_ignore_errors_before_the_press(self):
        requests = [{"id": "a", "click": path} for path in (["More"], ["More", "Copy"])]
        program = pages.Program("Telegram", "day", requests, 1)
        program.follow(None, Pipe("page-opens a", "page-action setup", "error loading", "page-press",
                                  'page-shown {"answer":"menu","controls":["Copy"]}', "page-closed a",
                                  "page-opens a", "page-press", "page-action copy", "error copying", "page-end"), requests)
        self.assertEqual(pages.answer(program.results["a", "More"]), "menu")
        self.assertEqual(pages.answer(program.results["a", "More", "Copy"]), "unanswered copy")

    def test_losing_the_sample_account_retries_only_the_interrupted_press_once(self):
        program, done = self.follow("page-opens a", "page-closed a", "page-opens b", "page-disconnected")
        self.assertEqual(done, 1)
        program, done = self.follow("page-opens b", "page-disconnected")
        self.assertEqual(done, 1)
        self.assertEqual(pages.answer(program.results["b"]), "sample account closed")

    def test_click_failure_precedence(self):
        result = {"end": "opened", "actions": set(), "log": ["Error reading"], "answer": "changed"}
        self.assertEqual(pages.answer(result), "error Error reading")
        self.assertEqual(pages.answer(result | {"end": "hangs", "actions": {"copy"}}), "hangs")

    def follow(self, *lines, ends=True, limit=30):
        program = pages.Program("Telegram", "day", [], limit)
        return program, program.follow(None, Pipe(*lines, ends=ends), [])

    def test_clicks_reopen_each_page_and_follow_only_one_menu_level(self):
        def run(program):
            for page in program.pages:
                path = page["click"]
                result = {"end": "opened", "actions": set(), "log": [], "answer": "nothing"}
                if not path:
                    result["controls"] = ["More", "Copy"]
                elif path[0] == "More":
                    result.update(answer="menu", controls=["Nested"])
                program.results[page["id"], *path] = result
            return program

        with patch.object(pages.Program, "run", run):
            text = pages.clicks("Telegram", [{"id": "b"}, {"id": "a"}], 2, 1)
        self.assertEqual(text, "Page\tControl\tAnswer\n" + "".join(
            f"{name}\tCopy\tnothing\n{name}\tMore\tmenu\n{name}\tMore > Nested\tmenu\n" for name in "ab"))

    def test_a_program_presses_only_as_much_as_its_time_allows(self):
        started = []
        for page in ({"id": "a", "click": []}, {"id": "a"}):
            program = pages.Program("Telegram", "day", [page] * (pages.PRESSES + 1), 1)
            with patch.object(program, "start", lambda part: started.append(len(part)) or len(part)):
                program.run()
        self.assertEqual(started, [pages.PRESSES, 1, pages.PRESSES + 1])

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
        self.assertEqual(pages.reason(program.results["a"], {}, []), "yes")
        self.assertEqual(pages.reason(program.results["b"], {}, []), "crashes: Fatal error: Hooks.install must be called")

    def test_a_page_without_an_answer_hangs(self):
        program, opened = self.follow("page-opens a", ends=False, limit=0.01)
        self.assertEqual((opened, pages.reason(program.results["a"], {}, [])), (1, "hangs"))

    def test_a_refused_page_says_what_it_lacks(self):
        program, _ = self.follow("page-opens a", "a is bound to Feature.Host, which is not a LoomBoundLibrary", "page-refused a", "page-opens b", "page-refused b", "page-end")
        self.assertEqual(pages.reason(program.results["a"], {}, []), "no: `Feature.Host` is not in the program")
        self.assertEqual(pages.reason(program.results["b"], {}, ["gift"]), "no: needs `gift` from its caller")

    def test_the_table_separates_gaps_from_what_the_caller_gives(self):
        lines = ["page-opens a", shown("a", missing=["app.row", "account.add"]), "page-action a.unset", "page-closed a", "page-opens b", shown("b", 0, ["app.list"]), "page-closed b", "page-opens c", shown("c", 0), "page-closed c", "page-end"]
        results = self.follow(*lines)[0].results
        text = pages.table({name: {"id": name} for name in "abc"}, {}, {"day": results, "night": results}, {"actions": ["a.set"]}, Code())
        self.assertIn("| `a` | yes | 2 texts | `account.add` | `app.row` | `a.unset` |  |", text)
        self.assertIn("| `b` | yes | **empty**, nothing from `app.list` |", text)
        self.assertIn("| `c` | yes | empty without its caller |", text)
        self.assertIn("| App actions that nobody registers | `a.unset` |", text)

    def test_only_opened_pages_with_other_answers_are_opened_again(self):
        day, night = (self.follow("page-opens a", shown("a", count), "page-closed a", "page-end")[0].results["a"] for count in (1, 2))
        crashed = self.follow("page-opens a")[0].results["a"]
        self.assertEqual([pages.differs(day, other) for other in (day, night, crashed)], [False, True, False])

    def test_a_page_gets_the_chat_of_the_account_that_fits(self):
        self.assertEqual(pages.request({"id": "channel.admins"}, "")["state"]["peerId"], pages.CHANNEL)
        self.assertEqual(pages.request({"id": "peer.members"}, "state userId = 0")["state"]["userId"], pages.USER)

    def test_a_line_of_the_log_is_the_same_in_every_run(self):
        self.assertEqual(pages.clean("2026-12-25 13:57:00.533 Telegram[14:8ffff6c0] /tmp/a/b.sqlite failed at 0x7f12"), "b.sqlite failed at 0x…")


if __name__ == "__main__":
    unittest.main()

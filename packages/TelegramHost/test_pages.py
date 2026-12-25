import json
import queue
import sys
import unittest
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
    def follow(self, *lines, ends=True, limit=30):
        program = pages.Program("Telegram", "day", [], limit)
        return program, program.follow(None, Pipe(*lines, ends=ends), [])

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

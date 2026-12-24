import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import stage

WORKFLOW = ".github/workflows/portable-client-linux.yml"
TEXT = (stage.REPO / WORKFLOW).read_text(encoding="utf-8")
PATTERNS = re.findall(r"^      - '(.+)'$", TEXT, re.M)


def expression(pattern):
    parts = {"**": ".*", "*": "[^/]*"}
    return re.compile("".join(parts.get(part, re.escape(part)) for part in re.split(r"(\*\*|\*)", pattern)))


def uncovered(paths):
    return sorted(path for path in paths if not any(expression(pattern).fullmatch(path) for pattern in PATTERNS))


def relative(path):
    path = path.resolve()
    return path.relative_to(stage.REPO.resolve()).as_posix() + ("/Source.swift" if path.is_dir() else "")


class WorkflowTests(unittest.TestCase):
    def test_paths_use_only_the_wildcards_of_this_test(self):
        self.assertEqual([pattern for pattern in PATTERNS if re.search(r"[{}\[\]?+!]", pattern)], [])
        self.assertEqual(uncovered(["packages/One.swift", WORKFLOW]), ["packages/One.swift"])

    def test_paths_cover_the_staged_documents(self):
        self.assertEqual(uncovered(f"{folder}/{name}.loom" for name, folder in stage.DOCUMENTS.items()), [])

    def test_paths_cover_the_staged_sources(self):
        self.assertEqual(uncovered(relative(path) for path in (*stage.PORTABLE.values(), *stage.APP.values())), [])

    def test_every_path_names_something(self):
        self.assertEqual([pattern for pattern in PATTERNS if not any(stage.REPO.glob(pattern.removesuffix("/**")))], [])


if __name__ == "__main__":
    unittest.main()

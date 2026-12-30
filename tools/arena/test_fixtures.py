import contextlib
import io
import unittest

import fixtures


class FixtureNameTests(unittest.TestCase):
    def test_a_missing_or_unknown_name_prints_the_known_names(self):
        for arguments in ([], ["nope"], ["--help"], ["settings-root", "extra"]):
            with self.subTest(arguments=arguments):
                errors, output = io.StringIO(), io.StringIO()
                with contextlib.redirect_stderr(errors), contextlib.redirect_stdout(output):
                    code = fixtures.main(arguments)
                self.assertEqual(code, 2)
                self.assertEqual(output.getvalue(), "")
                self.assertEqual(errors.getvalue(), "usage: fixtures.py {%s}\n" % "|".join(fixtures.FIXTURES))

    def test_a_known_name_prints_its_fixture(self):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            self.assertEqual(fixtures.main(["settings-root"]), 0)
        self.assertTrue(output.getvalue().startswith("{"))


if __name__ == "__main__":
    unittest.main()

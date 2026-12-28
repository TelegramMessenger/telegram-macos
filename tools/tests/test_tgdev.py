import importlib.machinery
import importlib.util
import io
import sys
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import mock_open, patch

TOOL = Path(__file__).resolve().parents[1] / "tgdev" / "tgdev"
loader = importlib.machinery.SourceFileLoader("tgdev_tool", str(TOOL))
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)


class TgdevTests(unittest.TestCase):
    def test_invalid_point_reports_argument_error_without_traceback(self):
        err = io.StringIO()
        with patch.object(sys, "argv", ["tgdev", "scroll", "--point", "3"]), \
                patch.object(mod, "send") as send, \
                redirect_stderr(err):
            with self.assertRaises(SystemExit) as ctx:
                mod.main()
        self.assertEqual(ctx.exception.code, 2)
        self.assertIn("x,y", err.getvalue())
        send.assert_not_called()

    def test_scroll_rejects_nonfinite_numeric_arguments(self):
        for flag in ("--dy", "--dx"):
            with self.subTest(flag=flag):
                err = io.StringIO()
                with patch.object(sys, "argv", ["tgdev", "scroll", flag, "nan"]), \
                        patch.object(mod, "send") as send, \
                        redirect_stderr(err):
                    with self.assertRaises(SystemExit) as ctx:
                        mod.main()
                self.assertEqual(ctx.exception.code, 2)
                self.assertIn("finite", err.getvalue())
                send.assert_not_called()

    def test_send_closes_socket_on_receive_timeout(self):
        info = '{"token":"","socket":"s"}'
        with patch.object(mod, "info_path", return_value="i"), \
                patch("builtins.open", mock_open(read_data=info)), \
                patch.object(mod.socket, "socket") as factory:
            client = factory.return_value
            client.recv.side_effect = TimeoutError
            with self.assertRaises(TimeoutError):
                mod.send({}, 1)
            self.assertEqual(client.close.call_count, 1)


if __name__ == "__main__":
    unittest.main()

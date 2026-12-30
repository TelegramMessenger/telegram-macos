import importlib.machinery
import importlib.util
import io
import json
import os
import socket
import subprocess
import sys
import tempfile
import threading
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

    @unittest.skipUnless(hasattr(socket, "AF_UNIX"), "needs Unix sockets")
    def test_an_unreadable_reply_is_reported_without_a_traceback(self):
        replies = {
            b'{"ok": true, "loom": [{"scr': "unreadable response (",
            b"\xff\xfe": "unreadable response (",
            b"[]": "expected a JSON object, got list",
            b"null": "expected a JSON object, got NoneType",
            b'"ok"': "expected a JSON object, got str",
        }
        for reply, reason in replies.items():
            with self.subTest(reply=reply), tempfile.TemporaryDirectory() as folder:
                address = os.path.join(folder, "s")
                info = os.path.join(folder, "inspector.json")
                with open(info, "w", encoding="utf-8") as handle:
                    json.dump({"token": "t", "socket": address}, handle)
                server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                server.settimeout(30)
                server.bind(address)
                server.listen(1)

                def answer():
                    connection, _ = server.accept()
                    with connection:
                        connection.makefile("rb").readline()
                        connection.sendall(reply)

                thread = threading.Thread(target=answer)
                thread.start()
                try:
                    result = subprocess.run([sys.executable, "-B", str(TOOL), "tree"], env=dict(os.environ, TGDEV_INFO=info),
                                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
                finally:
                    thread.join()
                    server.close()
                error = result.stderr.decode("utf-8")
                self.assertEqual(result.returncode, 1)
                self.assertEqual(result.stdout, b"")
                self.assertEqual(len(error.splitlines()), 1, error)
                self.assertTrue(error.startswith("tgdev: "), error)
                self.assertIn(reason, error)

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

    def test_a_broken_inspector_file_is_named_without_a_traceback(self):
        shape = "must be a JSON object with a token and a socket path"
        cases = {
            None: "cannot read inspector file",
            b"": "cannot read inspector file",
            b"{": "cannot read inspector file",
            b"\xff\xfe{": "cannot read inspector file",
            b"[]": shape,
            b"null": shape,
            b'{"socket": "s"}': shape,
            b'{"token": "t"}': shape,
            b'{"token": "t", "socket": 5}': shape,
            b'{"token": 5, "socket": "s"}': shape,
        }
        for content, reason in cases.items():
            with self.subTest(content=content), tempfile.TemporaryDirectory() as folder:
                path = os.path.join(folder, "inspector.json")
                if content is not None:
                    with open(path, "wb") as handle:
                        handle.write(content)
                result = subprocess.run([sys.executable, "-B", str(TOOL), "ping"], env=dict(os.environ, TGDEV_INFO=path),
                                        stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                error = result.stderr.decode("utf-8")
                self.assertEqual(result.returncode, 1)
                self.assertEqual(result.stdout, b"")
                self.assertNotIn("Traceback", error)
                self.assertEqual(len(error.splitlines()), 1)
                self.assertTrue(error.startswith("tgdev: "), error)
                self.assertIn(path, error)
                self.assertIn(reason, error)

    def test_a_shot_without_a_picture_or_a_place_for_it_is_reported_without_a_traceback(self):
        with tempfile.TemporaryDirectory() as folder:
            picture = os.path.join(folder, "shot.png")
            absent = os.path.join(folder, "absent", "shot.png")
            for reply, output, message in (({"ok": True}, picture, "tgdev: unreadable response (no picture in it)"),
                                           ({"ok": True, "png": 5}, picture, "tgdev: unreadable response (no picture in it)"),
                                           ({"ok": True, "png": "a"}, picture, "tgdev: unreadable response (no picture in it)"),
                                           ({"ok": True, "png": "aGk="}, absent, "tgdev: cannot write %s (" % absent)):
                with self.subTest(reply=reply, output=output):
                    with patch.object(sys, "argv", ["tgdev", "shot", "-o", output]), patch.object(mod, "send", return_value=reply), \
                            redirect_stdout(io.StringIO()) as out:
                        with self.assertRaises(SystemExit) as ctx:
                            mod.main()
                    self.assertEqual(str(ctx.exception.code)[:len(message)], message)
                    self.assertEqual(out.getvalue(), "")
                    self.assertFalse(os.path.exists(picture))


if __name__ == "__main__":
    unittest.main()

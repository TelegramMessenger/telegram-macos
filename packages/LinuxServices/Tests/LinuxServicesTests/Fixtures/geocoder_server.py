import http.server
import json
import sys
import time
import urllib.parse

PLACE = {"address": {"road": "Test Road", "city": "Example", "country": "Sample", "country_code": "gb", "state": "District"}}


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *arguments):
        pass

    def answer(self, status, body, headers=()):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        try:
            self.send_response(status)
            for name, value in headers:
                self.send_header(name, value)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def stream(self, data):
        try:
            self.send_response(200)
            self.end_headers()
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass
        self.close_connection = True

    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        query = urllib.parse.parse_qs(url.query)
        text = query.get("q", [""])[0] or query.get("lat", [""])[0]
        if "slow" in text:
            time.sleep(14)
        if "refused" in text:
            return self.answer(429, {"error": "slow down"})
        if "redirect" in text:
            return self.answer(302, b"", [("Location", "http://127.0.0.1:%d/search?q=landing" % self.server.server_address[1])])
        if "stream" in text:
            return self.stream(b" " * (200 * 1024) + b'[{"lat":"1","lon":"2"}]')
        if "garbage" in text:
            return self.answer(200, b"[{")
        if "huge" in text:
            return self.answer(200, b" " * (200 * 1024) + b'[{"lat":"1","lon":"2"}]')
        if url.path.endswith("/search"):
            return self.answer(200, [{"lat": "12.25", "lon": "-34.5"}])
        if url.path.endswith("/reverse"):
            return self.answer(200, {"error": "Unable to geocode"} if query.get("lat") == ["2.0"] else PLACE)
        self.answer(404, {})


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True


Server(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()

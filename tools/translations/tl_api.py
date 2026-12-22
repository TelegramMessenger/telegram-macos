import json
import re
import time
import urllib.error
import urllib.parse
import urllib.request

BASE = 'https://translations.telegram.org'
USER_AGENT = 'telegram-macos-translations/1'
MAX_FLOOD_RETRIES = 30
DEFAULT_RETRY_AFTER = 60
LOCAL_HOSTS = ('127.0.0.1', 'localhost', '::1')


class ApiError(Exception):
    def __init__(self, status, code, message, detail=None):
        super().__init__('HTTP {} {}: {}'.format(status, code, message))
        self.status = status
        self.code = code
        self.message = message
        self.detail = detail


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


OPENER = urllib.request.build_opener(_NoRedirect)


def read_token(path):
    try:
        with open(path) as f:
            token = f.read().strip()
    except OSError as e:
        raise SystemExit('cannot read token file {}: {}'.format(path, e.strerror))
    if not re.match(r'^tlt\d+:\S+$', token):
        raise SystemExit('token file {} does not hold a tlt<user_id>:<token> value'.format(path))
    return token


class Api:
    def __init__(self, token, base_url=BASE, pack='macos', sleep=time.sleep, out=print):
        parsed = urllib.parse.urlparse(base_url)
        if parsed.scheme != 'https' and not (parsed.scheme == 'http' and parsed.hostname in LOCAL_HOSTS):
            raise SystemExit('refusing to send the token to a non-https URL: ' + base_url)
        self.site = base_url.rstrip('/')
        self.root = self.site + '/api/v1'
        self.token = token
        self.pack = pack
        self.sleep = sleep
        self.out = out
        self.mcp_session = None
        self.mcp_ready = False
        self.mcp_id = 0

    def request(self, method, url, body=None, headers=None, authorized=True):
        sent = {'User-Agent': USER_AGENT, 'Accept': 'application/json'}
        if authorized:
            sent['Authorization'] = 'Bearer ' + self.token
        sent.update(headers or {})
        for _ in range(MAX_FLOOD_RETRIES + 1):
            request = urllib.request.Request(url, data=body, method=method, headers=sent)
            try:
                with OPENER.open(request, timeout=180) as response:
                    return response.status, response.headers, response.read()
            except urllib.error.HTTPError as e:
                raw = e.read()
                if e.code == 304:
                    return 304, e.headers, b''
                try:
                    error = json.loads(raw.decode('utf-8')).get('error') or {}
                except (ValueError, AttributeError):
                    error = {}
                if e.code == 429:
                    wait = self.retry_after(e.headers, error)
                    self.out('429 from the platform, waiting {} s'.format(wait))
                    self.sleep(wait)
                    continue
                raise ApiError(e.code, error.get('code', 'HTTP_' + str(e.code)), error.get('message', ''),
                               error.get('detail'))
        raise ApiError(429, 'FLOOD', 'still flooded after {} retries'.format(MAX_FLOOD_RETRIES))

    @staticmethod
    def retry_after(headers, error):
        value = headers.get('Retry-After')
        if value and value.strip().isdigit():
            return int(value.strip())
        detail = error.get('detail')
        if isinstance(detail, dict) and isinstance(detail.get('retry_after'), (int, float)):
            return detail['retry_after']
        return DEFAULT_RETRY_AFTER

    def json(self, method, url, body=None, headers=None):
        _, _, raw = self.request(method, url, body, headers)
        try:
            return json.loads(raw.decode('utf-8'))
        except ValueError:
            raise ApiError(200, 'NOT_JSON', 'the server answered 2xx with a body that is not JSON')

    def pages(self, url, resource):
        items = []
        first = None
        cursor = None
        while True:
            page_url = url
            if cursor:
                page_url += ('&' if '?' in url else '?') + urllib.parse.urlencode({'changed_since': cursor})
            page = self.json('GET', page_url)
            if first is None:
                first = page
            items.extend(page.get(resource) or [])
            cursor = page.get('next_cursor')
            if not cursor:
                return items, first

    def languages(self, pack=None):
        return self.pages('{}/{}/languages'.format(self.root, pack or self.pack), 'languages')[0]

    def strings(self, lang):
        strings, first = self.pages('{}/{}/{}/strings'.format(self.root, self.pack, urllib.parse.quote(lang)), 'strings')
        return strings, first.get('missing') or []

    def kb(self, name, etag=None):
        headers = {'Accept': 'text/markdown'}
        if etag:
            headers['If-None-Match'] = etag
        try:
            status, response_headers, raw = self.request('GET', '{}/kb/{}'.format(self.root, name), headers=headers)
        except ApiError as e:
            if e.status == 404:
                return None, None
            raise
        if status == 304:
            return None, response_headers.get('ETag') or etag
        return raw.decode('utf-8'), response_headers.get('ETag')

    def export(self, lang, pack=None):
        url = '{}/{}/{}/export'.format(self.site, urllib.parse.quote(lang), pack or self.pack)
        _, _, raw = self.request('GET', url, headers={'Accept': '*/*'}, authorized=False)
        return raw.decode('utf-8')

    def post_strings(self, lang, items):
        body = json.dumps({'strings': items}, ensure_ascii=False).encode('utf-8')
        url = '{}/{}/{}/strings'.format(self.root, self.pack, urllib.parse.quote(lang))
        result = self.json('POST', url, body, {'Content-Type': 'application/json'})
        return result.get('results') or []

    def mcp(self, payload, expect_reply=True):
        headers = {'Authorization': 'Bearer ' + self.token, 'User-Agent': USER_AGENT,
                   'Content-Type': 'application/json', 'Accept': 'application/json, text/event-stream'}
        if self.mcp_session:
            headers['Mcp-Session-Id'] = self.mcp_session
        body = json.dumps(payload).encode('utf-8')
        for attempt in range(6):
            request = urllib.request.Request(self.site + '/mcp', data=body, method='POST', headers=headers)
            try:
                with OPENER.open(request, timeout=180) as response:
                    self.mcp_session = response.headers.get('Mcp-Session-Id') or self.mcp_session
                    raw = response.read().decode('utf-8')
                break
            except urllib.error.HTTPError as e:
                e.read()
                if (e.code < 500 and e.code != 429) or attempt == 5:
                    raise ApiError(e.code, 'HTTP_' + str(e.code), 'MCP request failed')
            except OSError:
                if attempt == 5:
                    raise
            self.sleep(2 ** attempt)
        if not expect_reply:
            return None
        data_lines = [line[5:].strip() for line in raw.splitlines() if line.startswith('data:')]
        message = json.loads(data_lines[-1] if data_lines else raw)
        if 'error' in message:
            raise ApiError(200, 'MCP_ERROR', str(message['error'].get('message', message['error'])))
        return message.get('result') or {}

    def tool(self, name, arguments):
        if not self.mcp_ready:
            self.mcp_id += 1
            self.mcp({'jsonrpc': '2.0', 'id': self.mcp_id, 'method': 'initialize',
                      'params': {'protocolVersion': '2025-03-26', 'capabilities': {},
                                 'clientInfo': {'name': 'telegram-macos-translations', 'version': '1'}}})
            self.mcp({'jsonrpc': '2.0', 'method': 'notifications/initialized'}, expect_reply=False)
            self.mcp_ready = True
        self.mcp_id += 1
        result = self.mcp({'jsonrpc': '2.0', 'id': self.mcp_id, 'method': 'tools/call',
                           'params': {'name': name, 'arguments': arguments}})
        if result.get('isError'):
            text = ' '.join(c.get('text', '') for c in result.get('content') or [])
            raise ApiError(200, 'TOOL_ERROR', '{}: {}'.format(name, text))
        if 'structuredContent' in result:
            return result['structuredContent']
        texts = [c.get('text', '') for c in result.get('content') or [] if c.get('type') == 'text']
        return json.loads(texts[0]) if texts else {}

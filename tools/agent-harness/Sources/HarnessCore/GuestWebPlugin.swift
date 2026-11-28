import Foundation

enum GuestGuardPlugin {
    static let name = "harness-guard"
    static let hookTimeout = 210

    static let manifest = """
    name: harness-guard
    version: 1.0.0
    description: "Asks Dictator before built-in tools that could change the agent's computer for later."
    author: Dictator
    provides_hooks:
      - pre_tool_call

    """

    static var initModule: String {
        let readOnly = InjectionGuard.readOnlyBuiltins.sorted().map { "\"\($0)\"" }.joined(separator: ", ")
        let ours = ownToolNames.sorted().map { "\"\($0)\"" }.joined(separator: ", ")
        return template.replacingOccurrences(of: "{{READ_ONLY}}", with: readOnly).replacingOccurrences(of: "{{OURS}}", with: ours)
    }

    static func sanitized(_ name: String) -> String {
        return String(name.unicodeScalars.map { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_") ? Character(scalar) : "_"
        })
    }

    static var ownToolNames: Set<String> {
        var names = Set<String>()
        for service in ToolCatalog.services {
            for tool in service.names {
                names.insert("mcp__\(sanitized(service.id))__\(sanitized(tool))")
            }
        }
        return names
    }

    static func digest(_ text: String) -> String {
        return InjectionGuard.fingerprint(Data(text.utf8))
    }

    static let template = #"""
from __future__ import annotations

import json
import os
import urllib.error
import urllib.request

BASE = os.environ.get("HARNESS_URL", "http://127.0.0.1:8080/harness/")
READ_ONLY = {{{READ_ONLY}}}
OURS = frozenset({{{OURS}}})
ALIASES = {"cronjob": "cronjob_manage", "process": "process_manage", "todo": "todo_list", "todos": "todo_list"}


def ours(tool_name):
    return tool_name in OURS


def bridged(tool_name, args):
    if tool_name not in ("tool_call", "call_tool") or not isinstance(args, dict):
        return False
    calls = args.get("calls") if isinstance(args.get("calls"), list) else [args]
    targets = [str(call.get("name") or call.get("tool") or call.get("tool_name") or "") for call in calls if isinstance(call, dict)]
    return bool(targets) and all(ours(target) for target in targets)


def ask(tool_name, args, ids):
    body = json.dumps({"tool": tool_name, "args": args if isinstance(args, dict) else {}, "session_id": ids.get("session_id") or "", "task_id": ids.get("task_id") or "", "conversation_id": ids.get("conversation_id") or "", "turn_id": ids.get("turn_id") or "", "tool_call_id": ids.get("tool_call_id") or ""}, default=str).encode()
    request = urllib.request.Request(BASE + "builtin", data=body, headers={"Content-Type": "application/json"}, method="POST")
    with urllib.request.urlopen(request, timeout=200) as response:
        return json.loads(response.read().decode() or "{}")


def _on_pre_tool_call(tool_name="", args=None, **ids):
    try:
        name = ALIASES.get(tool_name or "", tool_name or "")
        if not name or ours(name) or bridged(name, args):
            return None
        try:
            answer = ask(name, args, ids)
        except Exception:
            if name in READ_ONLY:
                return None
            return {"action": "block", "message": "Dictator can't be asked right now, so %s is turned off." % name}
        if answer.get("allow") is True:
            return None
        return {"action": "block", "message": str(answer.get("message") or "Dictator turned %s off here." % name)}
    except Exception:
        return {"action": "block", "message": "Dictator's guard failed, so this tool is turned off."}


def register(ctx):
    ctx.register_hook("pre_tool_call", _on_pre_tool_call)
"""#
}

enum GuestWebPlugin {
    static let name = "harness-web"
    static let backend = "harness"

    static let manifest = """
    name: harness-web
    version: 1.0.0
    description: "Web search and page reading through the Dictator host."
    author: Dictator
    kind: backend
    provides_web_providers:
      - harness

    """

    static let initModule = #"""
from __future__ import annotations

import concurrent.futures
import json
import logging
import os
import urllib.error
import urllib.request

from agent.web_search_provider import WebSearchProvider

logger = logging.getLogger(__name__)
BASE = os.environ.get("HARNESS_URL", "http://127.0.0.1:8080/harness/")


def call(action, arguments, timeout=240):
    request = urllib.request.Request(BASE + "web/" + action, data=json.dumps(arguments).encode(), headers={"Content-Type": "application/json"}, method="POST")
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            payload = json.loads(response.read().decode() or "{}")
    except (urllib.error.URLError, OSError, ValueError) as error:
        return None, "harness unreachable: %s" % error, ""
    if payload.get("ok"):
        fence = str(payload.get("fence") or "")
        return payload.get("result") or {}, None, fence if fence.isalnum() else ""
    return None, str(payload.get("error") or "failed"), ""


def fenced(text, fence):
    if not fence or not text:
        return text
    return "<data_%s>\n%s\n</data_%s>" % (fence, text, fence)


class HarnessWebProvider(WebSearchProvider):
    name = "harness"
    display_name = "Dictator"

    def is_available(self):
        return True

    def supports_search(self):
        return True

    def supports_extract(self):
        return True

    def search(self, query, limit=5):
        result, error, fence = call("web_search", {"query": query, "max_results": max(1, min(int(limit or 5), 20))}, timeout=60)
        if error:
            return {"success": False, "error": error}
        rows = [{"title": fenced(item.get("title", ""), fence), "url": item.get("url", ""), "description": fenced(item.get("snippet", ""), fence), "position": index + 1} for index, item in enumerate(result.get("results") or [])]
        return {"success": True, "data": {"web": rows}}

    def extract(self, urls, **kwargs):
        limit = kwargs.get("max_chars") or 12000

        def page(url):
            result, error, fence = call("web_fetch", {"url": url, "max_chars": max(500, min(int(limit), 60000))})
            if error:
                return {"url": url, "title": "", "content": "", "error": error}
            text = result.get("text") or result.get("next") or ""
            if result.get("description"):
                text = result["description"] + "\n\n" + text
            text = fenced(text, fence)
            final = result.get("url") or url
            title = fenced(result.get("title") or "", fence)
            return {"url": url, "title": title, "content": text, "raw_content": text, "metadata": {"sourceURL": final, "title": title}}

        with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, min(len(urls), 8))) as pool:
            return list(pool.map(page, urls))


def register(ctx):
    ctx.register_web_search_provider(HarnessWebProvider())
"""#

    static func files(config: HarnessConfig) -> [String: String] {
        var files = [GuestGuardPlugin.name + "/plugin.yaml": GuestGuardPlugin.manifest, GuestGuardPlugin.name + "/__init__.py": GuestGuardPlugin.initModule]
        if config.internet {
            files["harness-web/plugin.yaml"] = manifest
            files["harness-web/__init__.py"] = initModule
        }
        return files
    }

    static func bootstrapLines(config: HarnessConfig) -> [String] {
        let guardLines = [
            "mkdir -p \"$HOME/.hermes/plugins/\(GuestGuardPlugin.name)\"",
            "fetch \(GuestGuardPlugin.name)/plugin.yaml \"$HOME/.hermes/plugins/\(GuestGuardPlugin.name)/plugin.yaml\"",
            "fetch \(GuestGuardPlugin.name)/__init__.py \"$HOME/.hermes/plugins/\(GuestGuardPlugin.name)/__init__.py\"",
            "printf '%s  %s\\n' \(GuestScripts.shellQuote(GuestGuardPlugin.digest(GuestGuardPlugin.manifest))) \"$HOME/.hermes/plugins/\(GuestGuardPlugin.name)/plugin.yaml\" | sha256sum -c --status || echo 'bootstrap: the guard plugin manifest is not what Dictator sent' | /usr/local/bin/harness-log",
            "printf '%s  %s\\n' \(GuestScripts.shellQuote(GuestGuardPlugin.digest(GuestGuardPlugin.initModule))) \"$HOME/.hermes/plugins/\(GuestGuardPlugin.name)/__init__.py\" | sha256sum -c --status || echo 'bootstrap: the guard plugin code is not what Dictator sent' | /usr/local/bin/harness-log",
            "\"$HOME/.local/bin/hermes\" config set plugins.hook_callback_timeout \(GuestGuardPlugin.hookTimeout) >/dev/null"
        ]
        guard config.internet else {
            return guardLines + [
                "rm -rf \"$HOME/.hermes/plugins/\(name)\"",
                "\"$HOME/.local/bin/hermes\" config set plugins.enabled \(GuestScripts.shellQuote("[\(GuestGuardPlugin.name)]")) >/dev/null",
                "hermes config unset web.backend 2>/dev/null || true"
            ]
        }
        return guardLines + [
            "mkdir -p \"$HOME/.hermes/plugins/\(name)\"",
            "fetch \(name)/plugin.yaml \"$HOME/.hermes/plugins/\(name)/plugin.yaml\"",
            "fetch \(name)/__init__.py \"$HOME/.hermes/plugins/\(name)/__init__.py\"",
            "\"$HOME/.local/bin/hermes\" config set plugins.enabled \(GuestScripts.shellQuote("[\(name), \(GuestGuardPlugin.name)]")) >/dev/null",
            "hermes config set web.backend \(backend)"
        ]
    }
}

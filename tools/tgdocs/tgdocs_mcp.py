#!/usr/bin/env python3
import contextlib
import io
import json
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))

import tgdocs_core

SERVER_NAME = "tgdocs"
SERVER_VERSION = "1"
PROTOCOL_VERSIONS = ("2025-06-18", "2025-03-26", "2024-11-05")
OUTPUT_LIMIT = 24000

class InvalidParams(Exception):
    pass


def text(value):
    if not isinstance(value, str):
        raise InvalidParams("expected a string, got %s" % type(value).__name__)
    return " " + value if value.startswith("-") else value


def positive_integer(arguments, key):
    value = arguments[key]
    if isinstance(value, float) and value.is_integer():
        value = int(value)
    if type(value) is not int or value < 1:
        raise InvalidParams("%s must be a positive integer" % key)
    return str(value)


TOOLS = [
    {
        "name": "search",
        "description": "Ranked search over every Telegram for macOS doc section, task recipe, module card and Loom library: paths, lines, excerpts and the top hit's text. Start here for any question about the codebase.",
        "inputSchema": {"type": "object", "properties": {
            "query": {"type": "string", "description": "English words, e.g. \"add a toggle to Settings General\""},
            "limit": {"type": "integer", "minimum": 1, "description": "Hits to return (default 8)"}},
            "required": ["query"]},
        "argv": lambda a: ["search", text(a["query"])] + (["--limit", positive_integer(a, "limit")] if "limit" in a else []),
    },
    {
        "name": "show",
        "description": "One doc section by id (from search), path or path:line, in 8 KB pages.",
        "inputSchema": {"type": "object", "properties": {
            "id": {"type": "string", "description": "Section id such as START_HERE/7-testing, or docs/HOW_TO.md:40"},
            "page": {"type": "integer", "minimum": 1, "description": "Page number (default 1)"}},
            "required": ["id"]},
        "argv": lambda a: ["show", text(a["id"])] + ([positive_integer(a, "page")] if "page" in a else []),
    },
    {
        "name": "how",
        "description": "The step-by-step recipe for a task (add a screen, add a setting, fix a crash, port from iOS, land a change, ...), with the files to touch and how to prove it. An empty task lists every recipe.",
        "inputSchema": {"type": "object", "properties": {"task": {"type": "string"}}},
        "argv": lambda a: ["how"] + ([text(a["task"])] if a.get("task") else []),
    },
    {
        "name": "module",
        "description": "Module card for a package, target, XPC service or lab: purpose, dependencies, dependents, screens, libraries, hooks, entry points, tests and the exact test command.",
        "inputSchema": {"type": "object", "properties": {"name": {"type": "string", "description": "e.g. ChatUI, LoomCore, ImageDecodeService"}}, "required": ["name"]},
        "argv": lambda a: ["module", text(a["name"])],
    },
    {
        "name": "modules",
        "description": "Every module with its purpose and number of dependents, optionally filtered by words or sorted by dependents (hubs).",
        "inputSchema": {"type": "object", "properties": {
            "filter": {"type": "string"},
            "hubs": {"type": "boolean", "description": "Sort by number of dependents"}}},
        "argv": lambda a: ["modules"] + (["--hubs"] if a.get("hubs") else []) + ([text(w) for w in a["filter"].split()] if a.get("filter") else []),
    },
    {
        "name": "where",
        "description": "The code behind a visible UI string, a string key, a Loom screen id, a library function (lib.fn), a hook, a type or function, a Media prefix, or a path:line from a stack trace.",
        "inputSchema": {"type": "object", "properties": {"query": {"type": "string"}}, "required": ["query"]},
        "argv": lambda a: ["where", text(a["query"])],
    },
    {
        "name": "ios",
        "description": "Porting from telegram-ios: given feature words, an iOS string key or strings.X_Y accessor, a macOS key, or an iOS type, returns the iOS files, strings and guides, each iOS string mapped to our key, and the matching macOS screens, modules and types. Read docs/PORTING_FROM_IOS.md before porting.",
        "inputSchema": {"type": "object", "properties": {"query": {"type": "string", "description": "e.g. \"star gift upgrade\", Conversation.Pin, ChatMessageGiftBubbleContentNode"}}, "required": ["query"]},
        "argv": lambda a: ["ios", text(a["query"])],
    },
]

BY_NAME = {tool["name"]: tool for tool in TOOLS}


def refresh_caches():
    index = tgdocs_core._index
    if index is not None and not tgdocs_core.signature_fresh(index.data["signature"]):
        tgdocs_core._index = None
    modules = tgdocs_core._modules_cache
    if modules is not None and not tgdocs_core.signature_fresh(modules["signature"]):
        tgdocs_core._modules_cache = None


def run_tool(name, arguments):
    tool = BY_NAME.get(name) if isinstance(name, str) else None
    if tool is None:
        raise InvalidParams("unknown tool %r; tools: %s" % (name, ", ".join(BY_NAME)))
    if arguments is not None and not isinstance(arguments, dict):
        raise InvalidParams("arguments must be an object")
    try:
        argv = tool["argv"](arguments or {})
    except (KeyError, TypeError, ValueError) as error:
        return "Bad arguments for %s: %s" % (name, error), True
    refresh_caches()
    out = io.StringIO()
    err = io.StringIO()
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = tgdocs_core.main(argv)
    except Exception as error:
        return "%s failed: %s: %s" % (name, type(error).__name__, error), True
    text = out.getvalue()
    if err.getvalue():
        text = (text + "\n" + err.getvalue()).strip()
    if len(text) > OUTPUT_LIMIT:
        text = text[:OUTPUT_LIMIT] + "\n… (clipped)"
    return text or "(no output)", code not in (0, 1)


def respond(message_id, result=None, error=None):
    payload = {"jsonrpc": "2.0", "id": message_id}
    if error is not None:
        payload["error"] = error
    else:
        payload["result"] = result
    sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def handle(message):
    method = message.get("method")
    message_id = message.get("id")
    params = message.get("params", {})
    if not isinstance(params, dict):
        raise InvalidParams("params must be an object")
    if method == "initialize":
        requested = params.get("protocolVersion")
        version = requested if requested in PROTOCOL_VERSIONS else PROTOCOL_VERSIONS[0]
        return {"protocolVersion": version, "capabilities": {"tools": {"listChanged": False}},
                "serverInfo": {"name": SERVER_NAME, "version": SERVER_VERSION},
                "instructions": "Offline docs, recipes, module cards, code lookup and iOS porting lookup for Telegram for macOS. "
                                "Use search or how first, where to find the code behind a string, screen or symbol, ios before porting from telegram-ios."}
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": [{key: tool[key] for key in ("name", "description", "inputSchema")} for tool in TOOLS]}
    if method == "tools/call":
        text, failed = run_tool(params.get("name"), params.get("arguments"))
        return {"content": [{"type": "text", "text": text}], "isError": failed}
    if message_id is None:
        return None
    raise LookupError(method)


def serve(stdin=None):
    stdin = stdin or sys.stdin
    for line in stdin:
        line = line.strip()
        if not line:
            continue
        try:
            message = json.loads(line)
        except ValueError:
            respond(None, error={"code": -32700, "message": "Parse error"})
            continue
        if not isinstance(message, dict):
            respond(None, error={"code": -32600, "message": "Invalid request"})
            continue
        message_id = message.get("id")
        try:
            result = handle(message)
        except InvalidParams as error:
            if message_id is not None:
                respond(message_id, error={"code": -32602, "message": str(error)})
            continue
        except LookupError as missing:
            if message_id is not None:
                respond(message_id, error={"code": -32601, "message": "Method not found: %s" % missing})
            continue
        except Exception as error:
            if message_id is not None:
                respond(message_id, error={"code": -32603, "message": "%s: %s" % (type(error).__name__, error)})
            continue
        if message_id is not None and result is not None:
            respond(message_id, result)


if __name__ == "__main__":
    try:
        sys.stdin.reconfigure(encoding="utf-8")
        sys.stdout.reconfigure(encoding="utf-8")
        serve()
    except (BrokenPipeError, KeyboardInterrupt):
        pass

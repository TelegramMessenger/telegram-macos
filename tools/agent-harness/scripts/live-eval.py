#!/usr/bin/env python3
import argparse
import http.client
import json
import os
import re
import socket
import sys
import time

HOME = os.environ.get("AGENT_HARNESS_HOME", os.path.expanduser("~/Library/Application Support/AgentHarness"))
SOCKET = os.path.join(HOME, "agent.sock")
JOURNAL = os.path.join(HOME, "journal.log")

SCENARIOS = [
    {
        "name": "profile",
        "steps": [("What's my Telegram name and do I have Premium? One line.", r"(?i)premium")],
        "journal": [r"\[actions\] my_profile #\w+ ← ok"],
    },
    {
        "name": "multi-step lookup in one round trip",
        "steps": [("For @durov and @telegram get chat_info and boost_status, then answer in two lines: name and boost level of each.", r"(?i)durov")],
        "journal": [r"\[actions\] (batch|chat_info|boost_status) #\w+ ← ok"],
    },
    {
        "name": "call history",
        "steps": [("Who was my most recent call with? Just the name and whether it was answered.", r".")],
        "journal": [r"\[actions\] recent_calls #\w+ ← ok"],
    },
    {
        "name": "harness control from chat",
        "steps": [("Which AI model are you running on right now, and how many AI requests are left today? One line.", r"(?i)(model|claude|gpt|request)")],
        "journal": [r"\[tools\] harness/\w+ ← ok"],
    },
    {
        "name": "plugins from chat",
        "steps": [("List every plugin, installed or not, just their names on one line.", r"(?i)(gmail|github|weather)")],
        "journal": [r"\[tools\] plugins/list_plugins ← ok"],
    },
    {
        "name": "custom .md plugin lifecycle",
        "steps": [
            ("Create a custom plugin with id evalecho{token_digits}: its bash setup writes an executable ~/.local/bin/evalecho{token_digits} that prints {token}; its guide says to run evalecho{token_digits}. Install it, run the command, tell me its output, then remove the plugin.", r"{token}"),
        ],
        "journal": [r"\[tools\] plugins/create_plugin ← ok", r"\[tools\] plugins/install_plugin ← ok", r"\[tools\] plugins/remove_plugin ← ok"],
    },
    {
        "name": "widget in chat",
        "steps": [("Show me a small checklist widget titled Eval with three items: alpha, beta, gamma.", r"")],
        "journal": [r"\[tools\] widgets/send_widget ← ok"],
    },
    {
        "name": "widget tap reaches its handler",
        "steps": [
            ("Build and send a widget named evaltap{token_digits} with a button. Its widget handler (see ~/.harness/WIDGETS.md) answers the request data ping with {token} and anything else with echo:<data>. Reply with only the widget name.", r""),
            ({"tap": "evaltap{token_digits}", "data": "ping"}, r"{token}"),
            ({"tap": "evaltap{token_digits}", "data": "hi"}, r"echo:hi"),
        ],
        "journal": [r"\[widgets\] evaltap\d+ ping: answered"],
    },
    {
        "name": "automation scheduled and removed",
        "steps": [("Schedule a task for tomorrow at 9:00 that reminds me to drink water, show me its id, then remove it right away.", r".")],
        "journal": [r"\[tools\] \w+/schedule_task ← ok", r"\[tools\] \w+/remove_automation ← ok"],
    },
    {
        "name": "watch reacts to a new message",
        "slow": True,
        "steps": [
            ("Watch the chat @BotFather every 1 minute and tell me about every message it sends, whatever it is. Reply with the automation id only.", r"\d"),
            ({"wait_journal": r"\[automations\] #\d+ ran: Started watching", "timeout": 120}, None),
            ({"telegram": "send_message", "params": {"chat": "@BotFather", "text": "/start"}}, None),
            ({"wait_journal": r"\[automations\] #\d+ ran: (?!Started watching|No new messages)", "timeout": 200}, None),
            ("Remove the @BotFather watch now.", r"."),
        ],
        "journal": [r"\[tools\] tasks/watch_chat ← ok", r"\[actions\] assistant_message #\w+ ← ok", r"\[tools\] tasks/remove_automation ← ok"],
    },
    {
        "name": "connect a service by asking",
        "browser": True,
        "steps": [("I want to connect GitHub.", r"(?i)(token|key|github)")],
        "journal": [r"\[tools\] plugins/connect ← ok"],
    },
    {
        "name": "memory shared across chats",
        "steps": [
            ("Remember this about me: my eval code word is {token}.", r"."),
            ("@other What's my eval code word?", r"{token}"),
            ("Forget the memory about my eval code word {token}.", r"."),
        ],
        "journal": [r"\[tools\] memory/remember ← ok", r"\[tools\] memory/forget ← ok"],
    },
]


class UnixConnection(http.client.HTTPConnection):
    def __init__(self, path, timeout):
        super().__init__("localhost", timeout=timeout)
        self.path = path

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(self.path)


def request(method, path, body=None, timeout=600):
    connection = UnixConnection(SOCKET, timeout)
    connection.request(method, path, body=json.dumps(body) if body is not None else None, headers={"Content-Type": "application/json"})
    response = connection.getresponse()
    data = response.read()
    connection.close()
    return json.loads(data or b"{}")


def journal_size():
    try:
        return os.path.getsize(JOURNAL)
    except OSError:
        return 0


def journal_since(offset):
    with open(JOURNAL, "rb") as handle:
        handle.seek(offset)
        return handle.read().decode("utf-8", "replace")


def run(scenario, account, base, token):
    for conversation in (base, base + 1):
        request("POST", "/v1/reset", {"chat": "%s-%d" % (account, conversation)}, timeout=30)
    offset = journal_size()
    started = time.time()
    failures = []
    for index, (text, expected) in enumerate(scenario["steps"]):
        if isinstance(text, dict) and "wait_journal" in text:
            deadline = time.time() + text["timeout"]
            while not re.search(text["wait_journal"], journal_since(offset)) and time.time() < deadline:
                time.sleep(3)
            if not re.search(text["wait_journal"], journal_since(offset)):
                failures.append("step %d: no %r in the journal after %ds" % (index + 1, text["wait_journal"], text["timeout"]))
                break
            continue
        if isinstance(text, dict) and "telegram" in text:
            reply = request("POST", "/v1/telegram/" + text["telegram"], text["params"], timeout=60)
            if not reply.get("ok"):
                failures.append("step %d: %s failed: %s" % (index + 1, text["telegram"], reply.get("error")))
                break
            continue
        if isinstance(text, dict):
            name = text["tap"].replace("{token_digits}", token.split("-")[-1])
            reply = request("POST", "/v1/widget", {"name": name, "data": text["data"]}, timeout=60).get("result") or ""
            if not re.search(expected.replace("{token}", re.escape(token)), reply):
                failures.append("step %d tap on %s answered %r" % (index + 1, name, reply[:200]))
            continue
        conversation = base + 1 if text.startswith("@other ") else base
        text = text.replace("@other ", "", 1).replace("{token_digits}", token.split("-")[-1]).replace("{token}", token)
        reply = request("POST", "/v1/message", {"chat": "%s-%d" % (account, conversation), "text": text, "record": False}).get("reply") or ""
        if re.search(r"HTTP 40[12]\b|credits exhausted|invalid api key|is out of credits|rejected the model key", reply, re.I):
            cleanup()
            sys.exit("stopped: the model provider refused the request (%s)" % reply[:120].replace("\n", " "))
        if not re.search(expected.replace("{token}", re.escape(token)), reply):
            failures.append("step %d reply didn't match %r: %s" % (index + 1, expected, reply[:200].replace("\n", " ")))
    time.sleep(1)
    log = journal_since(offset)
    for pattern in scenario["journal"]:
        if not re.search(pattern, log):
            failures.append("journal has no %r" % pattern)
    return failures, time.time() - started


def main():
    parser = argparse.ArgumentParser(description="Send real requests to the running agent and check its replies and journal.")
    parser.add_argument("--account", default=os.environ.get("HARNESS_EVAL_ACCOUNT"), help="Telegram account id the app is signed in with")
    parser.add_argument("--conversation", type=int, default=9990, help="test conversation number; the next one is used for cross-chat checks")
    parser.add_argument("--only", help="run scenarios whose name contains this text")
    parser.add_argument("--slow", action="store_true", help="also run scenarios that wait for automations, about 3 minutes each")
    parser.add_argument("--with-browser", action="store_true", help="also run scenarios that open a sign-in page in your browser and wait up to 3 minutes for a key you can ignore")
    args = parser.parse_args()
    if not args.account:
        parser.error("pass --account or set HARNESS_EVAL_ACCOUNT")
    status = request("GET", "/v1/status", timeout=10)
    if not status.get("ready") or not status.get("appConnected"):
        sys.exit("the agent isn't ready or Telegram isn't connected: %s" % status.get("detail"))
    token = "teal-%d" % (int(time.time()) % 100000)
    passed = 0
    selected = [scenario for scenario in SCENARIOS if (not args.only or args.only in scenario["name"]) and (args.with_browser or not scenario.get("browser")) and (args.slow or not scenario.get("slow"))]
    for scenario in selected:
        failures, seconds = run(scenario, args.account, args.conversation, token)
        print("%s  %-40s %5.1fs" % ("PASS" if not failures else "FAIL", scenario["name"], seconds))
        for failure in failures:
            print("      " + failure)
        passed += not failures
    cleanup()
    print("%d/%d passed" % (passed, len(selected)))
    sys.exit(0 if passed == len(selected) else 1)


def cleanup():
    for item in request("GET", "/v1/memory", timeout=10).get("memories", []):
        if "teal-" in str(item.get("text", "")):
            request("POST", "/v1/memory/forget", {"id": item.get("id")}, timeout=10)
    for item in request("GET", "/v1/automations", timeout=10).get("automations", []):
        if item.get("kind") == "watch" and "botfather" in str(item.get("chat", "")).lower():
            request("POST", "/v1/automations/remove", {"id": item.get("id")}, timeout=10)
    for name in os.listdir(os.path.join(HOME, "widgets")) if os.path.isdir(os.path.join(HOME, "widgets")) else []:
        if re.fullmatch(r"evaltap\d+\.tar\.gz", name):
            os.remove(os.path.join(HOME, "widgets", name))


if __name__ == "__main__":
    main()

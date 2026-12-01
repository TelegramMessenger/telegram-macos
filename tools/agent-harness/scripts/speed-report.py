#!/usr/bin/env python3
import os
import re
import statistics
import sys
from datetime import datetime, timedelta, timezone

JOURNAL = os.path.expanduser("~/Library/Application Support/AgentHarness/journal.log")


def stamp(line):
    try:
        return datetime.strptime(line[:23], "%Y-%m-%dT%H:%M:%S.%f").replace(tzinfo=timezone.utc)
    except ValueError:
        return None


def median(values):
    return f"{statistics.median(values):.1f}" if values else "-"


def main():
    hours = float(sys.argv[1]) if len(sys.argv) > 1 else 24
    since = datetime.now(timezone.utc) - timedelta(hours=hours)
    lines = []
    rotated = JOURNAL.replace("journal.log", "journal.1.log")
    for path in (rotated, JOURNAL) if os.path.exists(rotated) else (JOURNAL,):
        with open(path, errors="replace") as handle:
            lines += [line for line in handle if (stamp(line) or since) >= since]
    turns = [float(m.group(1)) for line in lines for m in [re.search(r"\[agent\] chat \d+-\d+: \d+ chars in ([0-9.]+)s", line)] if m]
    calls = [line for line in lines if "[llm] ← ChatGPT" in line or "[llm] ← " in line]
    socket = [line for line in calls if "over WebSocket" in line]
    durations = [float(m.group(1)) for line in calls for m in [re.search(r" in ([0-9.]+)s", line)] if m]
    direct = [line for line in lines if "answered from Telegram directly" in line]
    direct_ms = [int(m.group(1)) for line in direct for m in [re.search(r", (\d+) ms, no model", line)] if m]
    routed_direct = [int(m.group(1)) for line in lines for m in [re.search(r"sorted a message naming \d+ chats? in (\d+) ms while the agent started: (?:messages|unread|search|list_chats|unread_count)(?:$| )", line)] if m]
    sorted_lines = [line for line in lines if "sorted a message naming" in line]
    router_ms = [int(m.group(1)) for line in sorted_lines for m in [re.search(r" in (\d+) ms", line)] if m]
    outcomes = {}
    for line in sorted_lines:
        m = re.search(r" ms(?: while the agent started)?: (.+)$", line)
        if m:
            key = m.group(1).split(" but ")[0].split(",")[0].strip()
            outcomes[key] = outcomes.get(key, 0) + 1
    pauses = [line for line in lines if "ChatGPT WebSocket:" in line]
    print(f"Dictator speed, last {hours:g} h ({len(lines)} journal lines)")
    print(f"  agent turns: {len(turns)}, median {median(turns)} s")
    print(f"  model calls: {len(calls)}, median {median(durations)} s, over WebSocket {len(socket)}")
    print(f"  answered straight from Telegram: {len(direct)}")
    print(f"    by the patterns: {len(direct_ms)}, median {median([v / 1000 for v in direct_ms])} s")
    print(f"    by the sorting call beside the agent: {len(routed_direct)}, median decision {median([v / 1000 for v in routed_direct])} s (the read adds about 0.03 s)")
    print(f"  sorting calls: {len(sorted_lines)}, median {median([v / 1000 for v in router_ms])} s")
    for key, count in sorted(outcomes.items(), key=lambda item: -item[1]):
        print(f"    {count:4}  {key}")
    print(f"  WebSocket notices: {len(pauses)}")
    for line in pauses[-3:]:
        print("    " + line.strip()[:160])


main()

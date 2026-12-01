---
id: calendar
name: Google Calendar
summary: Reads the user's Google Calendar (or any iCal calendar) agenda.
secrets:
  CALENDAR_ICS_URL: The secret iCal address of the calendar: calendar.google.com/calendar/r/settings → your calendar → Integrate calendar → Secret address in iCal format.
---

# Calendar
Read-only agenda (JSON, times in the user's time zone):

    calendar agenda --days 7
    calendar agenda --days 1 --query standup
    calendar free --date 2026-11-03 --from 9 --to 18

Repeating events are expanded for daily and weekly rules. To add events, use the Mac's Calendar through mcp__mac scripts if available, or send the user an .ics file they can open.

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/calendar" <<'HARNESS_PLUGIN_HELPER'
#!/usr/bin/env python3
import argparse, datetime as dt, json, os, re, sys, urllib.request
path = os.path.expanduser("~/.harness/secrets.env")
if os.path.exists(path):
    for line in open(path):
        line = line.strip().removeprefix("export ")
        if "=" in line and not line.startswith("#"):
            key, value = line.split("=", 1)
            os.environ.setdefault(key.strip(), value.strip().strip("'\""))
url = os.environ.get("CALENDAR_ICS_URL")
if not url:
    sys.exit("CALENDAR_ICS_URL is not set; ask the user with request_secret")
parser = argparse.ArgumentParser(prog="calendar")
commands = parser.add_subparsers(dest="command", required=True)
agenda = commands.add_parser("agenda")
agenda.add_argument("--days", type=int, default=7)
agenda.add_argument("--query", default="")
free = commands.add_parser("free")
free.add_argument("--date", required=True)
free.add_argument("--from", dest="start", type=int, default=9)
free.add_argument("--to", dest="end", type=int, default=18)
args = parser.parse_args()
text = urllib.request.urlopen(url.replace("webcal://", "https://"), timeout=30).read().decode("utf-8", "replace")
text = re.sub(r"\r?\n[ \t]", "", text)
local = dt.datetime.now().astimezone().tzinfo
def parse(name, value):
    if "VALUE=DATE" in name and len(value) == 8:
        return dt.datetime.strptime(value, "%Y%m%d").replace(tzinfo=local), True
    if value.endswith("Z"):
        return dt.datetime.strptime(value, "%Y%m%dT%H%M%SZ").replace(tzinfo=dt.timezone.utc).astimezone(local), False
    try:
        from zoneinfo import ZoneInfo
        zone = re.search(r"TZID=([^;:]+)", name)
        tz = ZoneInfo(zone.group(1)) if zone else local
    except Exception:
        tz = local
    return dt.datetime.strptime(value[:15], "%Y%m%dT%H%M%S").replace(tzinfo=tz).astimezone(local), False
events = []
for block in text.split("BEGIN:VEVENT")[1:]:
    block = block.split("END:VEVENT")[0]
    fields = {}
    for line in block.splitlines():
        if ":" in line:
            name, value = line.split(":", 1)
            fields.setdefault(name.split(";")[0], (name, value))
    if "DTSTART" not in fields:
        continue
    start, all_day = parse(*fields["DTSTART"])
    end = parse(*fields["DTEND"])[0] if "DTEND" in fields else start + (dt.timedelta(days=1) if all_day else dt.timedelta(hours=1))
    unescape = lambda v: v.replace("\\n", "\n").replace("\\,", ",").replace("\;", ";")
    events.append({"title": unescape(fields.get("SUMMARY", ("", ""))[1]), "start": start, "end": end, "all_day": all_day, "location": unescape(fields.get("LOCATION", ("", ""))[1]), "rule": fields.get("RRULE", ("", ""))[1]})
def occurrences(event, window_start, window_end):
    rule = dict(part.split("=", 1) for part in event["rule"].split(";") if "=" in part)
    step = {"DAILY": dt.timedelta(days=1), "WEEKLY": dt.timedelta(weeks=1)}.get(rule.get("FREQ"))
    if not step:
        if event["end"] > window_start and event["start"] < window_end:
            yield event
        return
    step *= int(rule.get("INTERVAL", "1"))
    until = parse("", rule["UNTIL"])[0] if "UNTIL" in rule else window_end
    count = int(rule.get("COUNT", "100000"))
    start, length, n = event["start"], event["end"] - event["start"], 0
    while start < min(window_end, until + dt.timedelta(seconds=1)) and n < count:
        if start + length > window_start:
            yield dict(event, start=start, end=start + length)
        start += step
        n += 1
if args.command == "agenda":
    window_start = dt.datetime.now(local).replace(hour=0, minute=0, second=0, microsecond=0)
    window_end = window_start + dt.timedelta(days=args.days)
else:
    window_start = dt.datetime.strptime(args.date, "%Y-%m-%d").replace(tzinfo=local)
    window_end = window_start + dt.timedelta(days=1)
found = sorted((o for e in events for o in occurrences(e, window_start, window_end) if args.command != "agenda" or args.query.lower() in o["title"].lower()), key=lambda o: o["start"])
if args.command == "agenda":
    print(json.dumps([{"title": o["title"], "start": o["start"].isoformat(timespec="minutes"), "end": o["end"].isoformat(timespec="minutes"), "all_day": o["all_day"], "location": o["location"]} for o in found], ensure_ascii=False, indent=1))
else:
    cursor, day_end, gaps = window_start.replace(hour=args.start), window_start.replace(hour=args.end), []
    for o in found:
        if o["all_day"]:
            continue
        if o["start"] > cursor:
            gaps.append([cursor, min(o["start"], day_end)])
        cursor = max(cursor, o["end"])
    if cursor < day_end:
        gaps.append([cursor, day_end])
    print(json.dumps([{"from": a.strftime("%H:%M"), "to": b.strftime("%H:%M")} for a, b in gaps if b > a], indent=1))
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/calendar"
```

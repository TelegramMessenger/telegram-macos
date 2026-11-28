---
id: gmail
name: Gmail
summary: Reads, searches and sends the user's Gmail.
secrets:
  GMAIL_ADDRESS: Your Gmail address.
  GMAIL_APP_PASSWORD: A Gmail app password: myaccount.google.com/apppasswords (needs 2-step verification).
---

# Gmail
Commands (JSON output):

    gmail list --query "from:anna newer_than:7d" --limit 10
    gmail read <id>
    gmail send --to someone@example.com --subject "Hi" --body "Text"

--query uses Gmail search syntax. Always show the user a draft and get a yes before sending mail.

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/gmail" <<'HARNESS_PLUGIN_HELPER'
#!/usr/bin/env python3
import os
def load_secrets():
    path = os.path.expanduser("~/.harness/secrets.env")
    if os.path.exists(path):
        for line in open(path):
            line = line.strip()
            if line.startswith("export "):
                line = line[7:]
            if "=" in line and not line.startswith("#"):
                key, value = line.split("=", 1)
                value = value.strip()
                if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
                    value = value[1:-1]
                os.environ.setdefault(key.strip(), value)
load_secrets()
import argparse, email, imaplib, json, re, smtplib, sys
from email.header import decode_header, make_header
from email.message import EmailMessage
address, password = os.environ.get("GMAIL_ADDRESS"), os.environ.get("GMAIL_APP_PASSWORD")
if not address or not password:
    sys.exit("GMAIL_ADDRESS and GMAIL_APP_PASSWORD are not set; ask the user with request_secret")
def text(value):
    return str(make_header(decode_header(value or "")))
def body(message):
    for part in message.walk() if message.is_multipart() else [message]:
        if part.get_content_type() == "text/plain" and not part.get_filename():
            return (part.get_payload(decode=True) or b"").decode(part.get_content_charset() or "utf-8", "replace")
    return ""
def all_mail(imap):
    status, lines = imap.list()
    if status != "OK":
        sys.exit("gmail: Gmail didn't list the mailboxes (%s)" % status)
    for line in lines or []:
        if isinstance(line, tuple):
            head, literal = line[0].decode("utf-8", "replace"), line[1].decode("utf-8", "replace")
            match = re.match(r'\((?P<flags>[^)]*)\)', head)
            name = '"%s"' % literal.replace("\\", "\\\\").replace('"', '\\"')
        else:
            match = re.match(r'\((?P<flags>[^)]*)\) (?:"(?:[^"\\]|\\.)*"|NIL) (?P<name>.+)$', (line or b"").decode("utf-8", "replace"))
            name = match.group("name") if match else None
        if match and name and "\\all" in match.group("flags").lower().split():
            return name
    sys.exit("gmail: All Mail isn't shown over IMAP. In Gmail, Settings → Labels, turn on Show in IMAP for All Mail, then try again.")
parser = argparse.ArgumentParser(prog="gmail")
commands = parser.add_subparsers(dest="command", required=True)
listing = commands.add_parser("list")
listing.add_argument("--query", default="")
listing.add_argument("--limit", type=int, default=10)
reading = commands.add_parser("read")
reading.add_argument("id")
sending = commands.add_parser("send")
sending.add_argument("--to", required=True)
sending.add_argument("--subject", required=True)
sending.add_argument("--body", required=True)
args = parser.parse_args()
if args.command == "send":
    message = EmailMessage()
    message["From"], message["To"], message["Subject"] = address, args.to, args.subject
    message.set_content(args.body)
    with smtplib.SMTP_SSL("smtp.gmail.com", 465) as smtp:
        smtp.login(address, password)
        smtp.send_message(message)
    print(json.dumps({"sent": True, "to": args.to}))
    sys.exit(0)
imap = imaplib.IMAP4_SSL("imap.gmail.com")
imap.login(address, password)
mailbox = all_mail(imap)
status, detail = imap.select(mailbox, readonly=True)
if status != "OK":
    sys.exit("gmail: Gmail didn't open %s: %s" % (mailbox, b" ".join(part for part in detail or [] if isinstance(part, bytes)).decode("utf-8", "replace")))
if args.command == "list":
    criteria = ["X-GM-RAW", '"%s"' % args.query.replace('"', "")] if args.query else ["ALL"]
    ids = imap.uid("search", None, *criteria)[1][0].split()[-args.limit:]
    out = []
    for uid in reversed(ids):
        data = imap.uid("fetch", uid, "(BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE)])")[1][0][1]
        header = email.message_from_bytes(data)
        out.append({"id": uid.decode(), "from": text(header["From"]), "subject": text(header["Subject"]), "date": header["Date"]})
    print(json.dumps(out, ensure_ascii=False, indent=1))
else:
    data = imap.uid("fetch", args.id, "(BODY.PEEK[])")[1][0][1]
    message = email.message_from_bytes(data)
    print(json.dumps({"from": text(message["From"]), "to": text(message["To"]), "subject": text(message["Subject"]), "date": message["Date"], "body": body(message)[:20000]}, ensure_ascii=False, indent=1))
imap.logout()
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/gmail"
```

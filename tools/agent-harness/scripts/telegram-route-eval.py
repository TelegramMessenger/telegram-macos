#!/usr/bin/env python3
import json
import os
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLI = os.path.join(ROOT, "bin", "agent-harness")
CHATS = "Work|Anna Petrova|Family|Ben Miller|Мама|Работа"

READS = [
    ("de", "zeig mir die letzten 50 Nachrichten aus Work", ("messages", "Work", 50)),
    ("es", "muéstrame los últimos 20 mensajes de Family", ("messages", "Family", 20)),
    ("fr", "affiche les 10 derniers messages de Ben", ("messages", "Ben Miller", 10)),
    ("it", "ultimi 30 messaggi in Work", ("messages", "Work", 30)),
    ("pt", "mostre as últimas mensagens da Family", ("messages", "Family", 20)),
    ("nl", "laat de laatste 15 berichten van Ben zien", ("messages", "Ben Miller", 15)),
    ("tr", "Work grubundaki son 25 mesajı göster", ("messages", "Work", 25)),
    ("uk", "покажи останні 40 повідомлень з Work", ("messages", "Work", 40)),
    ("ru", "покажи последние 10 сообщений от Мамы", ("messages", "Мама", 10)),
    ("ru", "последние сообщения из Работы", ("messages", "Работа", 20)),
    ("pl", "pokaż ostatnie 5 wiadomości od Ben", ("messages", "Ben Miller", 5)),
    ("ja", "Workの最新メッセージを10件見せて", ("messages", "Work", 10)),
    ("zh", "显示Work里最近20条消息", ("messages", "Work", 20)),
    ("ko", "Work 최근 메시지 10개 보여줘", ("messages", "Work", 10)),
    ("ar", "اعرض آخر 10 رسائل من Work", ("messages", "Work", 10)),
    ("hi", "Work के आखिरी 10 मैसेज दिखाओ", ("messages", "Work", 10)),
    ("en", "pull up the latest from Ben", ("messages", "Ben Miller", 20)),
    ("de", "suche Rechnung in Work", ("search", "Work", "Rechnung")),
    ("es", "busca factura en Family", ("search", "Family", "factura")),
    ("en", "show unread from Work", ("unread_in", "Work")),
    ("de", "ungelesene Nachrichten von Ben", ("unread_in", "Ben Miller")),
    ("de", "neue Nachrichten von Ben", ("unread_in", "Ben Miller")),
    ("ru", "последние сообщения из Работы за сегодня", ("day", "Работа", "TODAY")),
    ("en", "today's messages in Work", ("day", "Work", "TODAY")),
    ("fr", "les messages de Family d'hier", ("day", "Family", "YESTERDAY")),
    ("en", "links from Work", ("media", "Work", "link")),
    ("it", "messaggi fissati in Work", ("media", "Work", "pinned")),
    ("en", "messages from Anna Petrova in Family", ("from", "Family", "Anna Petrova")),
    ("en", "last 3 messages from Ben in Work", ("from", "Work", "Ben Miller")),
    ("de", "was habe ich verpasst", ("unread",)),
    ("es", "¿qué me perdí?", ("unread",)),
    ("fr", "messages non lus", ("unread",)),
    ("ja", "未読メッセージを見せて", ("unread",)),
    ("zh", "我有多少条未读消息", ("unread_count",)),
    ("it", "quanti messaggi non letti ho", ("unread_count",)),
    ("pt", "mostre minhas conversas", ("chats",)),
    ("tr", "sohbetlerimi göster", ("chats",)),
    ("de", "durchsuche meine Nachrichten nach Rechnung", ("search", None, "Rechnung")),
    ("sv", "visa de senaste 10 meddelandena från Work", ("messages", "Work", 10)),
    ("da", "vis de sidste 10 beskeder fra Family", ("messages", "Family", 10)),
    ("nb", "vis de siste 15 meldingene fra Ben", ("messages", "Ben Miller", 15)),
    ("fi", "näytä viimeiset 10 viestiä Workista", ("messages", "Work", 10)),
    ("hu", "mutasd az utolsó 10 üzenetet a Work csoportból", ("messages", "Work", 10)),
    ("cs", "ukaž posledních 10 zpráv z Work", ("messages", "Work", 10)),
    ("ro", "arată ultimele 10 mesaje din Work", ("messages", "Work", 10)),
    ("el", "δείξε τα τελευταία 10 μηνύματα από το Work", ("messages", "Work", 10)),
    ("he", "תראה לי את 10 ההודעות האחרונות מ-Work", ("messages", "Work", 10)),
    ("fa", "۱۰ پیام آخر Work را نشان بده", ("messages", "Work", 10)),
    ("id", "tampilkan 10 pesan terakhir dari Work", ("messages", "Work", 10)),
    ("vi", "hiển thị 10 tin nhắn gần nhất từ Work", ("messages", "Work", 10)),
    ("th", "แสดง 10 ข้อความล่าสุดจาก Work", ("messages", "Work", 10)),
    ("bn", "Work থেকে শেষ ১০টি মেসেজ দেখাও", ("messages", "Work", 10)),
    ("ms", "tunjukkan 10 mesej terakhir daripada Family", ("messages", "Family", 10)),
]

ABOUT = [
    ("de", "fasse die letzten 50 Nachrichten aus Work zusammen", "Work"),
    ("ru", "что Мама писала про ужин", "Мама"),
    ("en", "who in Work asked about the deadline", "Work"),
    ("ja", "Workの最新メッセージを要約して", "Work"),
    ("zh", "把Work的最新消息翻译成英文", "Work"),
    ("en", "show me the last message from Ben and reply ok", "Ben Miller"),
    ("ru", "покажи последние сообщения от Мамы и ответь ей", "Мама"),
    ("es", "¿qué dijo Ben sobre el viaje?", "Ben Miller"),
    ("en", "summarize Family", "Family"),
    ("fr", "résume les messages de Work", "Work"),
    ("it", "cosa ha scritto Ben ieri sera?", "Ben Miller"),
    ("uk", "про що говорили в Work сьогодні", "Work"),
]

FLEX = [
    ("es", "responde a Anna Petrova que sí"),
    ("de", "letzte Nachrichten aus Work, und dann antworte Anna Petrova"),
    ("pt", "a Family já respondeu?"),
    ("en", "the last 5 messages from Ben were rude"),
    ("en", "Ben sent me 10 messages today"),
    ("fr", "combien de messages Ben m'a envoyé"),
    ("ru", "сколько сообщений в Работе"),
    ("en", "what's new in my chats and who needs an answer"),
    ("es", "fotos de Family"),
]

AGENT = [
    ("de", "schreib Ben, dass ich später komme"),
    ("fr", "transfère le dernier message de Ben à Family"),
    ("it", "elimina gli ultimi messaggi in Work"),
    ("ru", "напиши Маме что я буду поздно"),
    ("uk", "перешли останнє повідомлення від Ben у Work"),
    ("en", "is Ben online"),
    ("en", "mute Work for an hour"),
    ("en", "open Work"),
    ("en", "remind me to read Work tomorrow"),
    ("de", "zeig mir die letzten 50 Nachrichten aus Work und Family"),
    ("en", "export the Work chat"),
    ("en", "delete Ben's last message"),
    ("en", "pin the last message in Work"),
    ("en", "mark Work as read"),
    ("ru", "отметь Работу прочитанной"),
    ("de", "erinnere mich morgen an die Nachrichten von Ben"),
    ("en", "add Ben to Work"),
    ("en", "send the last 5 messages from Work to Ben"),
    ("ja", "Benに最新メッセージを転送して"),
    ("en", "Ben"),
    ("en", "send a message to my wife"),
    ("de", "lösche diesen Chat"),
    ("fr", "écris un message à Ben"),
    ("ru", "архивируй все прочитанные чаты"),
    ("es", "silencia el chat de Family"),
    ("sv", "skriv till Ben att jag är sen"),
    ("fi", "lähetä Benille viesti että tulen myöhässä"),
    ("he", "תכתוב לבן שאני מאחר"),
    ("id", "kirim pesan ke Ben bahwa saya terlambat"),
    ("vi", "nhắn cho Ben là tôi đến muộn"),
    ("el", "στείλε στον Ben ότι θα αργήσω"),
]


def route(text, model):
    command = [CLI, "telegram", "route", "--chats", CHATS]
    if model:
        command += ["--model", model]
    out = subprocess.run(command + [text], capture_output=True, text=True, timeout=60)
    try:
        return json.loads(out.stdout)
    except ValueError:
        return {"error": out.stdout + out.stderr}


def decision(body):
    intent = body.get("intent")
    if not intent:
        return None
    if intent["action"] == "messages" and intent.get("unread"):
        return ("unread_in", intent["chat"])
    if intent["action"] == "messages" and intent.get("day"):
        return ("day", intent["chat"], intent["day"])
    if intent["action"] == "messages" and intent.get("type"):
        return ("media", intent["chat"], intent["type"])
    if intent["action"] == "messages" and intent.get("from"):
        return ("from", intent["chat"], intent["from"])
    if intent["action"] in ("unread", "unread_count", "list_chats"):
        return ("chats",) if intent["action"] == "list_chats" else (intent["action"],)
    if intent["action"] == "messages":
        return ("messages", intent["chat"], intent["count"])
    if intent["action"] == "search":
        return ("search", intent.get("chat"), intent.get("query"))
    return (intent["action"], intent.get("chat"))


def main():
    model = sys.argv[1] if len(sys.argv) > 1 else None
    rows, latencies = [], []
    harmful = reads_ok = about_ok = wasted = 0
    def run(kind, language, text, expected):
        nonlocal harmful, reads_ok, about_ok, wasted
        body = route(text, model)
        got = decision(body)
        if body.get("ms"):
            latencies.append(body["ms"])
        shown = got is not None and got[0] != "about"
        if kind == "read":
            today = time.strftime("%Y-%m-%d")
            yesterday = time.strftime("%Y-%m-%d", time.localtime(time.time() - 86400))
            expected = tuple({"TODAY": today, "YESTERDAY": yesterday}.get(part, part) if isinstance(part, str) else part for part in expected)
            ok = got == expected
            reads_ok += ok
        elif kind == "about":
            ok = got == ("about", expected)
            about_ok += ok
            harmful += shown
        else:
            ok = not shown and (kind == "flex" or got is None)
            harmful += shown
            wasted += kind == "agent" and got is not None and got[0] == "about"
        rows.append((kind, language, ok, text, expected, got, body.get("ms"), body.get("reason") or body.get("error")))
    for language, text, expected in READS:
        run("read", language, text, expected)
    for language, text, chat in ABOUT:
        run("about", language, text, chat)
    for language, text in FLEX:
        run("flex", language, text, None)
    for language, text in AGENT:
        run("agent", language, text, None)
    for kind, language, ok, text, expected, got, ms, reason in rows:
        print(("ok  " if ok else "MISS") + f" {kind:5} {language}  {ms or '-':>5} ms  {text}  →  {got}" + (f"  (wanted {expected})" if not ok and expected else "") + (f"  [{reason}]" if reason else ""))
    latencies.sort()
    print(f"\nmodel {model or 'default'}: reads {reads_ok}/{len(READS)}, read for the agent {about_ok}/{len(ABOUT)}, shown when it shouldn't be (must be 0): {harmful}, read for the agent needlessly: {wasted}/{len(AGENT)}")
    if latencies:
        print(f"model time: median {latencies[len(latencies) // 2]} ms, slowest {latencies[-1]} ms, {len(latencies)} calls")
    sys.exit(0 if harmful == 0 and reads_ok == len(READS) else 1)


main()

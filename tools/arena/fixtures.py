import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
WORDS = "the train leaves at nine so bring your own snacks and maybe a jacket because the hill gets windy after sunset and we want photos before dinner".split()
NAMES = ["Ada Lovelace", "Weekend plans", "Product updates", "Bob Marlow", "Hiking club", "Carol Reyes", "Design review", "Night shift", "Movie Friday", "Mila Tan", "Travel notes", "Book circle"]
GLYPHS = [(1, 0x1F600, 80), (2, 0x1F400, 63), (3, 0x1F32D, 80), (4, 0x1F3A0, 60), (5, 0x1F680, 60), (6, 0x1F4A0, 120), (7, 0x2648, 12), (8, 0x1F6A5, 20)]


def text(seed, count):
    return " ".join(WORDS[(seed * 7 + i * (seed % 5 + 1)) % len(WORDS)] for i in range(count)).capitalize()


def emoji_pack(index, size=40):
    items = [{"id": f"{index}_{index * 1000 + i}", "media": f"emoji:{index * 1000 + i}"} for i in range(size)]
    return {"id": str(100 + index), "kind": "installed", "title": f"Pack {index + 1}", "count": size, "emojiPack": True, "hasPremium": index % 3 == 0, "thumbnail": True, "cover": f"pack:{100 + index}", "items": items}


def emoji_panel():
    data = {
        "ready": True, "mode": "emoji", "isPremium": True, "userIsPremium": True, "categories": [{"id": "love", "title": "Love", "identifiers": ["❤"]}, {"id": "smile", "title": "Smile", "identifiers": ["😀", "😃"]}],
        "packs": [emoji_pack(i) for i in range(100)], "segments": [{"id": s, "glyphs": [chr(first + i) for i in range(count)]} for s, first, count in GLYPHS],
        "recentEmoji": [chr(0x1F600 + i) for i in range(24)],
    }
    installed = {**data, "packs": [emoji_pack(100), *data["packs"]]}
    return {"width": 350, "height": 520, "state": {"ready": True, "activeTab": "pack_100", "data": data}, "update": {"data": installed}}


def sticker_pack(index, size=20):
    items = [{"id": f"s{index}_{i}", "premium": i % 7 == 6, "w": 512, "h": 512, "label": "", "token": index * 100 + i} for i in range(size)]
    return {"packId": f"p{index}", "title": f"Pack {index + 1}", "shortName": f"pack{index}", "items": items}


def sticker_panel():
    packs = [sticker_pack(i) for i in range(100)]
    return {"width": 350, "height": 520, "state": {"packs": {"installed": packs}, "canCreate": True}, "update": {"packs": {"installed": [sticker_pack(100), *packs]}}}


def chat_row(index, following):
    title = f"{NAMES[index % len(NAMES)]} {index + 1}"
    row = {"id": f"chat-{index}", "kind": "chat", "peerId": str(index), "avatar": "", "title": title, "titleColor": "text", "date": f"{index % 24:02}:{index * 7 % 60:02}", "senderName": NAMES[index * 5 % len(NAMES)] if index % 3 == 0 else "",
           "text": [{"text": text(index, 9 + index % 6)}], "typing": "", "badge": str(index % 90 + 1) if index % 4 == 1 else "", "label": title, "tags": [], "timer": "", "topic": "", "topicIcon": "", "inset": 70, "canMove": True, "next": following}
    extra = [{"muted": True}, {"online": True}, {"outgoingRead": index % 2 == 0}, {"mention": True, "badge": "3"}, {"peerStatus": {"emoji": False, "verified": True, "scam": False, "fake": False, "premium": False, "width": 16}},
             {"tags": [{"text": "WORK", "color": "accent", "fill": "#3a86ff33", "width": 30}]}, {"reaction": True, "badge": "2"}, {"typing": "x", "activity": {"kind": 1, "text": "typing…"}}]
    return {**row, **extra[index % len(extra)]}


def chat_list():
    rows = lambda order: {"width": 380, "head": [], "pinned": [chat_row(i, f"chat-{i + 1}") for i in range(5)], "rest": [chat_row(i, f"chat-{n}") for i, n in zip(order, order[1:] + [""])]}
    order = list(range(5, 400))
    return {"width": 380, "height": 700, "state": {"rows": rows(order)}, "update": {"rows": rows([14, *order[:9], *order[10:]])}}


def message(index):
    mine = index % 3 == 1
    width = 200 + index * 37 % 120
    x = 340 - width if mine else 20
    lines = 1 + index % 4
    words = text(index, 5 * lines).split()
    body = "\n".join(" ".join(words[i * 5:i * 5 + 5]) for i in range(lines))
    box = {"x": x, "y": 4, "w": width, "h": 88, "r": 12, "c": "accent@0.15" if mine else "listBackground"}
    row = {"list": True, "tx": x + 10, "ty": 12, "text": [{"text": body, "size": 13, "color": "text"}], "dx": x + width - 44, "dy": 74, "time": [{"text": f"{index % 24:02}:{index * 7 % 60:02}", "size": 11, "color": "grayText"}], "boxes": [box]}
    if index % 5 == 0:
        row["text"][0]["text"] = words[0].capitalize()
        row["blocks"] = [{"s": [{"text": "A quoted line that\ngoes on a little", "size": 12, "color": "text"}], "x": x + 14, "y": 44, "f": {"k": "q0", "block": "b0", "w": 150, "h": 32, "r": 0, "ink": "accent", "shown": False}}]
    if not mine:
        row["chrome"] = {"k": 1, "parts": [{"s": [{"text": NAMES[index % len(NAMES)], "size": 13, "weight": "medium", "color": "accent"}], "x": x + 10, "y": 6, "r": "senderName"}]}
        row["ty"] = 24
    return row


def chat_history():
    rows = lambda first, count: [{"k": k, "h": 96, "r": 0} for k in range(first, first + count)]
    return {"width": 400, "height": 700, "libraries": {"app.rowData": {"sequence": [{"value": message(i)} for i in range(240)]}, "time.now": 1800000000},
            "state": {"rows": rows(1000, 200)}, "update": {"rows": rows(950, 250)}}


def settings():
    source = json.loads((ROOT / "packages/SettingsUI/Sources/SettingsUI/Loom/settings.root.mock.json").read_text())
    return {"width": 380, "height": 700, "state": source["state"], "update": {"data": {**source["state"]["data"], "language": "Deutsch"}}}


def profile():
    scenarios = json.loads((ROOT / "packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.page.mock.json").read_text())["scenarios"]

    def rows(suffix):
        result = [{"id": 1, "media": "peerinfo-row:1", "height": 120}]
        for name in ("user", "business", "group", "channel", "secret-chat", "bot", "self"):
            source = scenarios.get(name + suffix, scenarios[name])
            for row in source["state"]["rows"][1:]:
                number = len(result) + 1
                text = json.dumps({**row, "id": number, "media": f"peerinfo-row:{number}"})
                result.append(json.loads(text.replace(f"c{row['id']}/", f"c{number}/").replace("#ffffffff", "background").replace("#ffffff00", "background@0")))
        return result

    return {"width": 420, "height": 700, "state": {"rows": rows("")}, "update": {"rows": rows("-coloured")}}


FIXTURES = {"emoji-panel-100-packs": emoji_panel, "sticker-panel-100-packs": sticker_panel, "chat-list-400": chat_list, "chat-history-200": chat_history, "settings-root": settings, "peer-info": profile}

def main(arguments):
    if len(arguments) != 1 or arguments[0] not in FIXTURES:
        sys.stderr.write("usage: fixtures.py {%s}\n" % "|".join(FIXTURES))
        return 2
    json.dump(FIXTURES[arguments[0]](), sys.stdout, ensure_ascii=False, separators=(",", ":"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

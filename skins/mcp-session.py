import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import subprocess
import sys
import tempfile
import time

REPO = Path(__file__).resolve().parents[1]
SKIN = "square-desk"
SQUARE_BUBBLE = """component BubbleFrame(b, m, flip = true, torn = false, fly = nil, selected = false) {
    ZStack(alignment: .topLeading) {
        if startsWith(b.fm, "#") {
            BubbleFill(c: b.fm, w: b.w, h: b.h).animation(m)
        } else {
            Image(b.fill).contentMode(b.fm).frame(width: b.w, height: b.h).animation(m)
        }
    }.frame(width: b.w, height: b.h).cornerRadius(4).clip()
        .offset(x: torn ? 0 : b.x, y: torn ? 0 : b.y).flipsForRightToLeft(flip).animation(torn ? nil : m)
}"""
PALETTE = {"palette": {"day": {"accent": "#7347BE", "bubbleBackground_outgoing": "#EFE6FB"},
                       "night": {"accent": "#C3A4FF", "bubbleBackground_outgoing": "#4A3474"}}}


def wait_for(path, app):
    for _ in range(1200):
        if path.exists():
            return
        if app.poll() is not None:
            break
        time.sleep(0.05)
    raise RuntimeError(f"Missing {path}, check app.log and skins.txt")


def exercise(client, app, output):
    index = 0

    def send(method, params):
        nonlocal index
        index += 1
        message = {"jsonrpc": "2.0", "id": index, "method": method, "params": params}
        client.stdin.write(json.dumps(message) + "\n")
        client.stdin.flush()
        response = json.loads(client.stdout.readline())
        assert response["id"] == index and "result" in response, response
        return response["result"]

    def call(name, fail=False, **arguments):
        result = send("tools/call", {"name": "loom_" + name, "arguments": arguments})
        content = result["content"]
        text = content[0]["text"]
        print(name, text[:160], flush=True)
        assert result.get("isError", False) == fail, text[:1500]
        if fail:
            return text
        value = json.loads(text)
        if name == "skin_screenshot":
            assert len(content) == 1 + 2 * len(arguments["screens"])
            for label, image in zip(value["order"], content[1:]):
                png = base64.b64decode(image["data"], validate=True)
                assert png.startswith(b"\x89PNG\r\n\x1a\n")
                (output / (arguments["skin"] + "-" + label.replace(" ", "-") + ".png")).write_bytes(png)
        return value

    send("initialize", {"protocolVersion": "2025-11-25", "clientInfo": {"name": "Skin Lab", "version": "1"}})
    tools = send("tools/list", {})["tools"]
    assert len([tool for tool in tools if tool["name"].startswith("loom_skin_")]) == 14
    assert "loom_skin_contracts" in call("docs", query="skins")
    assert "square-desk" in call("docs", query="telegram-skins")
    examples = call("examples", query="skins")["examples"]
    assert [entry["title"] for entry in examples] == ["Compact desktop", "Airy rounded", "High contrast", "Square bubbles"]

    assert call("skin_create", skin="scratch", brief="airy mint")["valid"]
    assert call("skin_delete", skin="scratch")["deleted"] == "scratch"
    call("skin_delete", fail=True, skin="desktop-base")

    created = call("skin_create", skin=SKIN, title="Square Desk", template="desktop-base")
    assert created["valid"] and created["extends"] == "desktop-base"
    listed = call("skin_list")
    assert SKIN in listed["drafts"] and listed["previewing"] is None and "desktop-base" in listed["official"]
    found = call("skin_contracts", query="bubble background", skin=SKIN)["contracts"]
    assert found[0]["name"] == "BubbleFrame" and found[0]["implementedBy"] == "desktop-base"

    broken = call("skin_override", skin=SKIN, component="BubbleFrame", source=SQUARE_BUBBLE.replace("b.h).cornerRadius", "b.h.cornerRadius", 1))
    assert not broken["valid"]
    problem = broken["problems"][0]
    assert problem["name"] == "BubbleFrame" and problem["line"] >= 1 and problem["column"] >= 1, problem
    call("skin_preview", fail=True, skin=SKIN)
    assert call("skin_override", skin=SKIN, component="BubbleFrame", source=SQUARE_BUBBLE)["valid"]
    assert call("skin_set_tokens", skin=SKIN, style=PALETTE)["valid"]
    assert call("skin_validate", skin=SKIN)["valid"]

    preview = call("skin_preview", skin=SKIN)
    assert preview["preview"] == SKIN and preview["follows"]
    wait_for(output / "preview", app)
    listed = call("skin_list")
    assert listed["previewing"] == SKIN and listed["active"] == SKIN and listed["selected"] == "builtin"
    night = dict(PALETTE["palette"]["night"], accent="#B08CFF")
    assert call("skin_set_tokens", skin=SKIN, style={"palette": {"night": night}})["live"]
    call("skin_screenshot", skin=SKIN, screens=["chatlist.list", "settings.root"])

    export = call("skin_export", skin=SKIN)
    assert export["folder"] == SKIN
    for path, text in export["files"].items():
        (output / SKIN / path).parent.mkdir(parents=True, exist_ok=True)
        (output / SKIN / path).write_text(text)
    manifest = json.loads(export["files"]["manifest.json"])
    assert manifest["formatVersion"] == 2 and manifest["extends"] == "desktop-base"
    assert "components/BubbleFrame.loom" in export["files"]
    assert call("skin_import", files=dict(export["files"], **{"manifest.json": json.dumps(dict(manifest, id="square-folder"))}))["valid"]
    assert call("skin_delete", skin="square-folder")["deleted"] == "square-folder"
    package = json.loads(call("skin_read", skin=SKIN)["source"])
    assert package["manifest"]["contracts"]["BubbleFrame"] >= 1
    package["manifest"]["id"] = "square-copy"
    assert call("skin_import", source=json.dumps(package))["valid"]
    assert call("skin_delete", skin="square-copy")["deleted"] == "square-copy"

    assert call("skin_reset")["selected"] == "builtin"
    assert app.wait(timeout=15) == 0
    print((output / "skins.txt").read_text())


def run(binary, output, home, profile):
    support = home / "Library/Application Support"
    endpoint = support / "Telegram" / ("LoomDev-" + profile)
    tokens = support / "Loom Developer CLI"
    endpoint.mkdir(parents=True, mode=0o700)
    tokens.mkdir(parents=True, mode=0o700)
    secret = secrets.token_bytes(32)
    client_name = "Skin Lab"
    record = {"name": client_name, "date": 0, "hash": base64.b64encode(hashlib.sha256(secret).digest()).decode()}
    (endpoint / "clients").write_text(json.dumps([record]))
    (tokens / "token").write_text(json.dumps({endpoint.name: {"clients": {client_name: base64.b64encode(secret).decode()}}}))
    output.mkdir(parents=True)
    env = dict(os.environ, CFFIXED_USER_HOME=str(home), TG_ISOLATED_PROFILE=profile)
    lab = dict(env, TG_LOOM_LAB=str(output), TG_LOOM_LAB_OFFLINE_ACCOUNT="1", TG_LOOM_OVERRIDES=str(output / "overrides"),
               TG_LOOM_LAB_SCENE="skins", TG_LOOM_LAB_VARIANT="mcp", TG_LOOM_LAB_SKIN=SKIN)
    with (output / "app.log").open("w") as log:
        app = subprocess.Popen([binary, "-LoomDeveloper.AIToolsEnabled." + profile, "YES"], env=lab, stdout=log, stderr=log)
        try:
            wait_for(endpoint / "s", app)
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as peer:
                peer.connect(str(endpoint / "s"))
                peer.sendall(b'{"v":1,"id":"bad","method":"skin_reset","params":{}}\n')
                assert json.loads(peer.makefile().readline())["error"]["code"] == "unauthorized"
            with subprocess.Popen([binary, "--loom-mcp"], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log, text=True) as client:
                try:
                    exercise(client, app, output)
                finally:
                    client.stdin.close()
        finally:
            if app.poll() is None:
                app.terminate()
                app.wait(timeout=10)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--profile", default="skin-mcp")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir="/private/tmp") as home:
        run(args.binary.resolve(), args.output.resolve(), Path(home), args.profile)

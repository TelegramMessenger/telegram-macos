import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[3]


def generate(output, feed, archive, app, ed_key, dsa_key, command=subprocess.run):
    deploy = Path(os.environ.get("UPDATE_LAB_DEPLOY", str(ROOT.parent / "deploy-sparkle2")))
    output.mkdir(parents=True, exist_ok=True)
    versions = output / "versions"
    if not versions.exists():
        sources = sorted((deploy / "stable-versions").glob("*.swift")) + [deploy / "stable-versions/versions/main.swift"]
        command(["xcrun", "swiftc", "-O", "-module-cache-path", str(output / "modules"), *map(str, sources), "-o", str(versions)], check=True, capture_output=True)
    signature = command([str(deploy / "sign_update"), str(archive), str(dsa_key)], check=True, capture_output=True, text=True).stdout.strip()
    notes = output / "notes.txt"
    notes.write_text("Sparkle migration from the deploy versions tool")
    feed.write_text('<rss version="2.0"><channel/></rss>')
    environment = dict(os.environ, SPARKLE_ED_KEY_FILE=str(ed_key))
    command([str(versions), "add", "--feedURL", str(feed), "--env", "beta", "--appPath", str(app), "--zipPath", str(archive), "--dsaSignature", signature, "--notes", str(notes)], env=environment, check=True, capture_output=True)
    return feed.read_bytes()

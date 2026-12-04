import argparse
import json
import os
import re
import subprocess
import time

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
BUILDLOCK = os.path.join(REPO, "..", "loom-ui-refactoring", "tools", "buildlock.sh")

PROBE_SITES = {
    "TelegramUtils": ("packages/TelegramUtils/Sources/TelegramUtils/Notices.swift", "    let key = ValueBoxKey(length: 4)"),
    "TelegramTheme": ("packages/TelegramTheme/Sources/TelegramTheme/TelegramPresentationTheme.swift", "    precondition(Thread.isMainThread)\n    guard !wallpaperRefreshScheduled else { return }"),
    "InputDataUI": ("packages/InputDataUI/Sources/InputDataUI/LoomModalController.swift", "    private func prepareButton() {"),
    "TGUIKit": ("packages/TGUIKit/Sources/GlassSegmentView.swift", "    private func applyTheme() {"),
    "SharedCore": ("packages/SharedCore/Sources/SharedCore/SharedCore.swift", "    public static func initializeOpenSSL() {"),
    "ChatUI": ("packages/ChatUI/Sources/ChatUI/ChatEventLogHistory.swift", "    private func applyPending() {"),
    "ChatListUI": ("packages/ChatListUI/Sources/ChatListUI/ChatListPluginHooks.swift", "    private func update() {"),
    "SettingsUI": ("packages/SettingsUI/Sources/SettingsUI/EditAccountAvatarAcquisition.swift", "    private func reset() {"),
    "StarsUI": ("packages/StarsUI/Sources/StarsUI/GiftButtonTwinkleLayer.swift", "    private func start() {"),
    "PeerInfoUI": ("packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoController.swift", "    private func pauseProfileEditors() {"),
}

LOOM_PROBE = "packages/ChatUI/Sources/ChatUI/Loom/chat.dice.stake.loom"
STRINGS = "Telegram-Mac/en.lproj/Localizable.strings"
SCENARIOS = ("body", "public", "internal", "loom", "strings", "noop")


def read(path):
    with open(os.path.join(REPO, path), "rb") as f:
        return f.read()


def write(path, data):
    with open(os.path.join(REPO, path), "wb") as f:
        f.write(data)


def apply_edit(scenario, module, site):
    if scenario == "noop":
        return None
    if scenario == "loom":
        original = read(LOOM_PROBE)
        write(LOOM_PROBE, original + b"\n")
        return (LOOM_PROBE, original)
    if scenario == "strings":
        original = read(STRINGS)
        text = original.decode("utf-16") + '\n"BuildSpeed.Probe" = "Probe";\n'
        write(STRINGS, text.encode("utf-16"))
        return (STRINGS, original)
    path, anchor = site or PROBE_SITES[module]
    original = read(path)
    text = original.decode("utf-8")
    if scenario == "body":
        index = text.index(anchor) + len(anchor)
        text = text[:index] + "\n        _ = 0" + text[index:]
    elif scenario == "public":
        text += "\npublic let buildSpeedProbe%s = 0\n" % module
    elif scenario == "internal":
        text += "\nlet buildSpeedProbe%s = 0\n" % module
    write(path, text.encode("utf-8"))
    return (path, original)


def build(derived_data, log, extra):
    command = [
        "xcodebuild", "-workspace", "Telegram-Mac.xcworkspace", "-scheme", "Telegram",
        "-configuration", "Debug", "-destination", "platform=macOS,arch=arm64",
        "-derivedDataPath", derived_data, "-skipPackagePluginValidation",
        "MACOSX_DEPLOYMENT_TARGET=12.0", "-showBuildTimingSummary",
    ] + extra + ["build"]
    if os.path.exists(BUILDLOCK):
        command = [BUILDLOCK] + command
    start = time.time()
    with open(log, "w") as f:
        status = subprocess.call(command, cwd=REPO, stdout=f, stderr=subprocess.STDOUT)
    return status, time.time() - start


def count(log):
    text = open(log, errors="replace").read()
    compiled = re.findall(r"^SwiftCompile normal \S+ (/\S+\.swift) \(in target '([^']+)'", text, re.M)
    per_target = {}
    for _, target in compiled:
        per_target[target] = per_target.get(target, 0) + 1
    summary = text.split("Build Timing Summary")[-1] if "Build Timing Summary" in text else ""
    timing = re.findall(r"^(\w[\w ]*?) \((\d+) tasks?\) \| ([\d.]+) seconds", summary, re.M)
    links = re.findall(r"^Ld (\S+)", text, re.M)
    return {
        "swift_files": len(set(path for path, _ in compiled)),
        "modules_rebuilt": len(set(re.findall(r"^SwiftEmitModule normal \S+ .*?\(in target '([^']+)'", text, re.M))),
        "targets_relinked": len(links),
        "relinked": [os.path.basename(link) for link in links],
        "compiled_per_target": dict(sorted(per_target.items(), key=lambda item: -item[1])),
        "timing": {name: [int(tasks), float(seconds)] for name, tasks, seconds in timing},
    }


def run(label, derived_data, out, extra):
    slug = re.sub(r"[^A-Za-z0-9]+", "-", label).strip("-")
    log = os.path.join(out, "log-%s.txt" % slug)
    status, wall = build(derived_data, log, extra)
    result = count(log)
    result.update({"label": label, "status": status, "wall_seconds": round(wall, 1), "log": log})
    with open(os.path.join(out, "results.jsonl"), "a") as f:
        f.write(json.dumps(result) + "\n")
    brief = {key: result[key] for key in ("label", "status", "wall_seconds", "swift_files", "modules_rebuilt", "targets_relinked")}
    print(json.dumps(brief), flush=True)
    if status != 0:
        print(open(log, errors="replace").read()[-3000:])
    return result


def main():
    parser = argparse.ArgumentParser(description="Measure one incremental Debug build scenario from docs/BUILD_SPEED.md: make the edit, build, undo it, build again.")
    parser.add_argument("scenario", choices=SCENARIOS)
    parser.add_argument("module", nargs="?", default="", help="module whose probe site is edited (body, public, internal): " + ", ".join(sorted(PROBE_SITES)))
    parser.add_argument("--dd", required=True, help="DerivedData folder, the same for every measurement")
    parser.add_argument("--out", default=".", help="folder for logs and results.jsonl")
    parser.add_argument("--site", nargs=2, metavar=("FILE", "ANCHOR"), help="edit this repo-relative file after the first occurrence of ANCHOR instead of the module's probe site")
    parser.add_argument("--label", default="")
    parser.add_argument("--xcodebuild-arg", action="append", default=[], help="extra xcodebuild argument, repeatable")
    args = parser.parse_args()
    if args.scenario in ("body", "public", "internal") and not (args.module in PROBE_SITES or args.site):
        parser.error("pick a module with a probe site or pass --site")
    os.makedirs(args.out, exist_ok=True)
    label = " ".join(part for part in (args.scenario, args.module, args.label) if part)
    saved = apply_edit(args.scenario, args.module, args.site)
    try:
        run(label + " edit", args.dd, args.out, args.xcodebuild_arg)
    finally:
        if saved:
            write(saved[0], saved[1])
    if saved:
        run(label + " undo", args.dd, args.out, args.xcodebuild_arg)


main()

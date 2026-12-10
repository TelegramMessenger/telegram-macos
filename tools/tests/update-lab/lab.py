import argparse
import base64
import hashlib
import http.server
import threading
import importlib.util
import json
import math
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import time
from types import SimpleNamespace
from contextlib import contextmanager
import xml.etree.ElementTree as XML

from windows import read_windows


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
SCENARIOS = [
    "old121-to-ed-only", "arm64", "x86_64", "rosetta", "macos1014",
    "arm64-bcj", "bad-arch-signature", "partial-arch", "native-delta-stripped",
    "bad-signature", "tampered-archive", "foreign-designated-requirement",
    "downgrade", "staged-refresh", "ready-tamper", "helper-delta",
    "tampered-feed", "unsigned-feed", "bad-feed-signature", "bad-ed-signature",
    "same-version",
    "unsigned-staged-feed", "forbidden", "minimum-os", "dmg-fallback",
    "install-on-quit", "relaunch", "channel", "fallback-install-on-quit",
    "http-filename-thin", "http-filename-delta", "staged-offline",
]

REQUIRED_ACCEPTANCE = [
    "old121-to-sparkle2-dsa", "sparkle2-to-sparkle2-eddsa",
    "arm64", "x86_64", "rosetta", "macos1014", "arm64-bcj", "helper-delta",
    "native-delta-stripped", "tampered-archive", "bad-signature", "tampered-feed",
    "unsigned-feed", "bad-feed-signature", "foreign-designated-requirement",
    "downgrade", "staged-refresh", "unsigned-staged-feed", "ready-tamper",
    "channel", "install-on-quit", "fallback-install-on-quit", "relaunch", "forbidden", "minimum-os",
    "same-version", "dmg-fallback",
    "http-filename-thin", "http-filename-delta", "staged-offline",
]


def acceptance_failures(report):
    failures = []
    versions = report.get("framework_versions", {})
    if versions.get("baseline") != "1.21.0":
        failures.append("the unchanged baseline must run Sparkle 1.21.0")
    if versions.get("candidate") != "2.10.1":
        failures.append("the candidate must run Sparkle 2.10.1; a Sparkle 1.21 harness cannot validate this migration")
    pending = report.get("pending_coverage", [])
    if pending:
        failures.append("pending acceptance coverage: " + ", ".join(pending))
    rows = report.get("acceptance", [])
    results = {row["name"]: row for row in rows}
    if len(rows) != len(results):
        failures.append("duplicate acceptance scenarios")
    for name in REQUIRED_ACCEPTANCE:
        if name not in results or results[name].get("passed") is not True:
            failures.append("required acceptance scenario failed or is missing: " + name)
            continue
        evidence = results[name].get("evidence", {})
        runtime = "1.21.0" if name == "old121-to-sparkle2-dsa" else "2.10.1"
        if evidence.get("client_framework") != runtime:
            failures.append("acceptance scenario did not observe the required client framework: " + name)
        if name == "sparkle2-to-sparkle2-eddsa" and (not evidence.get("production_adapter") or not evidence.get("deploy_generated")):
            failures.append("modern migration must install deploy output through the production adapter")
        if name in ("old121-to-sparkle2-dsa", "sparkle2-to-sparkle2-eddsa") and evidence.get("installed_framework") != "2.10.1":
            failures.append("acceptance scenario did not install a Sparkle 2 app: " + name)
    return failures


def lifecycle_failures(name, evidence, host):
    failures = []
    quitting = name in ("install-on-quit", "fallback-install-on-quit")
    if quitting or name in ("staged-refresh", "unsigned-staged-feed", "staged-offline", "ready-tamper", "relaunch"):
        if not evidence.get("target_running") or not evidence.get("ready_observed"):
            failures.append(name + " requires a live target and an observed ready state")
    if quitting and evidence.get("version_before_quit") != "100":
        failures.append("install-on-quit must keep the old app until quit")
    if quitting and any(row.get("version") != "100" for row in evidence.get("launches", [])):
        failures.append("install-on-quit must not relaunch the app")
    if (quitting or name == "relaunch") and evidence.get("installed_version") != "101":
        failures.append(name + " must install version 101")
    if name == "relaunch" and not any(row.get("version") == "101" and row.get("path") == str(host) for row in evidence.get("launches", [])):
        failures.append("relaunch must launch version 101 from the installed path")
    return failures


def ui_sequence_failures(baseline, candidate):
    expected = ["initializing", "loading", "unarchiving", "readyToInstall", "installing"]
    failures = []
    for role, rows in (("baseline", baseline), ("candidate", candidate)):
        by_name = {row["name"]: row for row in rows}
        for name in ("arm64", "install-on-quit", "relaunch", "channel"):
            states = by_name.get(name, {}).get("evidence", {}).get("ui_states")
            if states != expected:
                failures.append(f"{role} {name} controller UI states differ from Sparkle 1 baseline: {states}")
    return failures


def select_scenarios(names):
    unknown = set(names) - set(SCENARIOS)
    if unknown:
        raise ValueError("unknown scenarios: " + ", ".join(sorted(unknown)))
    return names or SCENARIOS


def prepare_output(path):
    if path.exists() and any(path.iterdir()):
        raise ValueError(f"output directory must be empty: {path}")
    path.mkdir(parents=True, exist_ok=True)


def budget_failures(baseline, candidate):
    failures = []
    before = {row["name"]: row for row in baseline}
    after = {row["name"]: row for row in candidate}
    if not before or set(before) != set(after) or len(before) != len(baseline) or len(after) != len(candidate):
        failures.append("baseline and candidate must contain the same nonempty set of unique scenarios")
    for name in sorted(set(before) | set(after)):
        for role, rows in [("baseline", before), ("candidate", after)]:
            row = rows.get(name)
            if row is None or not row["passed"]:
                failures.append(f"{role} {name} failed or is missing")
            elif any(not math.isfinite(row[key]) or row[key] <= 0 for key in ("seconds", "rss_bytes")):
                failures.append(f"{role} {name} has invalid measurements")
            elif row.get("measurement", {}).get("scope") != "process-tree-through-completion" or row["measurement"].get("completed") is not True:
                failures.append(f"{role} {name} did not measure the process tree through confirmed completion")
            if row is not None:
                measurement = row.get("measurement", {})
                if not measurement.get("window_samples") or measurement.get("window_violations") != []:
                    failures.append(f"{role} {name} has updater windows or missing window observations")
        if name in before and name in after:
            if after[name]["seconds"] > before[name]["seconds"] * 1.15 + 0.25:
                failures.append(f"{name} exceeded time budget (baseline + 15% + 250 ms)")
            if after[name]["rss_bytes"] > before[name]["rss_bytes"] * 1.10 + (16 << 20):
                failures.append(f"{name} exceeded RSS budget (baseline + 10% + 16 MiB)")
    return failures


def command(arguments, **options):
    return subprocess.run(list(map(str, arguments)), check=True, capture_output=True, **options)


def load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def sign(path, identity):
    command(["codesign", "--force", "--sign", identity, "--options", "runtime", "--timestamp=none", path])
    command(["codesign", "--verify", "--deep", "--strict", path])


def copy_framework(source, directory, identity):
    target = directory / "Sparkle.framework"
    shutil.copytree(source, target, symlinks=True)
    paths = [path for path in target.rglob("*") if not path.is_symlink()]
    bundles = [target] + [path for path in paths if path.is_dir() and path.suffix in (".app", ".xpc", ".bundle", ".framework")]
    bundle_executables = set()
    for bundle in bundles:
        info_paths = [bundle / "Contents/Info.plist", bundle / "Resources/Info.plist"]
        if bundle.suffix == ".framework":
            info_paths.extend(bundle.glob("Versions/*/Resources/Info.plist"))
        name = bundle.stem
        for info in info_paths:
            if info.is_file():
                name = plistlib.loads(info.read_bytes()).get("CFBundleExecutable", name)
                break
        if bundle.suffix == ".framework":
            bundle_executables.add((bundle / name).resolve())
            bundle_executables.update(path.resolve() for path in bundle.glob("Versions/*/" + name))
        else:
            bundle_executables.add((bundle / "Contents/MacOS" / name).resolve())
    executables = [path for path in paths if path.is_file() and path.stat().st_mode & 0o111 and path.resolve() not in bundle_executables]
    for path in sorted(bundles + executables, key=lambda path: (-len(path.parts), str(path))):
        sign(path, identity)
    return target


def make(output, identity):
    if not identity or identity == "-":
        raise ValueError("IMAGE_LAB_SIGN_IDENTITY must name a code signing identity; ad-hoc signing is not sufficient")
    output.mkdir(parents=True, exist_ok=True)
    for name in ["keys", "apps", "archives", "feeds", "build"]:
        (output / name).mkdir()
    keys = output / "keys"
    keys.chmod(0o700)
    tool = output / "build/ed25519-sign"
    command(["xcrun", "swiftc", "-O", "-module-cache-path", output / "build/modules", ROOT / "buildbox/ed25519-sign.swift", "-o", tool])
    sign(tool, identity)
    key = keys / "ed-test-seed"
    public = command([tool, "generate", key], text=True).stdout.strip()
    command(["openssl", "dsaparam", "-out", keys / "parameters.pem", "1024"])
    command(["openssl", "gendsa", "-out", keys / "dsa.pem", keys / "parameters.pem"])
    (keys / "dsa.pem").chmod(0o600)
    command(["openssl", "dsa", "-in", keys / "dsa.pem", "-pubout", "-out", keys / "dsa_pub.pem"])
    main = HERE / "Host.m"
    for arch, minimum in [("arm64", "11.0"), ("x86_64", "10.13")]:
        command(["xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa", "-arch", arch, "-mmacosx-version-min=" + minimum, main, "-o", output / ("build/" + arch)])
    command(["xcrun", "lipo", "-create", output / "build/arm64", output / "build/x86_64", "-output", output / "build/universal"])
    bundle_id = "org.telegram.update-lab." + hashlib.sha256(str(output).encode()).hexdigest()[:12]

    def app(name, version, arch, legacy=False, signing_identity=identity):
        path = output / "apps" / name / "UpdLab.app"
        (path / "Contents/MacOS").mkdir(parents=True)
        (path / "Contents/Resources").mkdir()
        shutil.copy2(output / ("build/" + arch), path / "Contents/MacOS/UpdLab")
        shutil.copy2(keys / "dsa_pub.pem", path / "Contents/Resources/dsa_pub.pem")
        info = {"CFBundleIdentifier": bundle_id, "CFBundleName": "UpdLab", "CFBundleExecutable": "UpdLab", "CFBundlePackageType": "APPL", "CFBundleVersion": str(version), "CFBundleShortVersionString": "1." + str(version), "LSMinimumSystemVersion": "10.13", "SUFeedURL": "https://example.invalid/feed.xml", "LabArchive": name.removesuffix("-ed")}
        info.update({"SUPublicDSAKeyFile": "dsa_pub.pem"} if legacy else {"SUPublicEDKey": public})
        (path / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
        sign(path, signing_identity)
        return path

    app("host", 100, "universal", legacy=True)
    app("host-arm64", 100, "arm64", legacy=True)
    app("host-ed", 100, "universal")
    app("host-arm64-ed", 100, "arm64")
    apps = {name: app(name, version, arch) for name, version, arch in [("universal", 101, "universal"), ("arm64", 101, "arm64"), ("x86_64", 101, "x86_64"), ("arm64-newer", 102, "arm64"), ("older", 99, "universal"), ("same-version", 100, "universal")]}
    apps["foreign"] = app("foreign", 101, "universal", signing_identity="-")
    xz = shutil.which("xz") or next((str(path) for path in [Path("/opt/homebrew/bin/xz"), Path("/usr/local/bin/xz")] if path.exists()), None)
    if xz is None:
        raise ValueError("xz 5.4 or later is required to make the ARM64-filtered fixture")

    def archive(name, app_path, kind):
        path = output / "archives" / (name + (".zip" if kind == "zip" else ".tar.xz"))
        if kind == "zip":
            command(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app_path, path])
        else:
            tar = command(["tar", "-c", "--no-mac-metadata", "-f", "-", "UpdLab.app"], cwd=app_path.parent, env=dict(os.environ, COPYFILE_DISABLE="1")).stdout
            filters = ["--arm64", "--lzma2=preset=6,dict=64MiB"] if kind == "bcj" else ["-6"]
            path.write_bytes(command([xz, "-c", *filters], input=tar).stdout)
        return path

    paths = {name: archive(name, path, "xz" if name.startswith("arm64") or name == "x86_64" else "zip") for name, path in apps.items()}
    paths["arm64Bcj"] = archive("arm64Bcj", apps["arm64"], "bcj")
    paths["dmg"] = output / "archives/fallback.dmg"
    command(["hdiutil", "create", "-quiet", "-srcfolder", apps["universal"], "-volname", "UpdateLab", "-format", "UDZO", paths["dmg"]])
    sign(paths["dmg"], identity)
    helper_tests = load_module("delta_fixture_helpers", ROOT / "Telegram-Mac/TelegramUpdateDelta/tests/test_update_delta.py")
    craft = output / "build/craft"
    command(["xcrun", "clang", ROOT / "Telegram-Mac/TelegramUpdateDelta/tests/craft.c", "-lxar", "-o", craft])
    sign(craft, identity)
    cdhashes = {}
    for suffix in ["", "-ed"]:
        host_arm64 = output / ("apps/host-arm64" + suffix) / "UpdLab.app"
        delta = output / ("archives/ed" if suffix else "archives") / "arm64.delta"
        delta.parent.mkdir(exist_ok=True)
        arguments = [craft, delta, "-a", "major-version", "2", "-a", "minor-version", "5", "-a", "before-tree-sha1", helper_tests.tree_hash(host_arm64), "-a", "after-tree-sha1", helper_tests.tree_hash(apps["arm64"])]
        for path in sorted(apps["arm64"].rglob("*")):
            if path.is_file():
                relative = path.relative_to(apps["arm64"])
                old = host_arm64 / relative
                if not old.exists() or old.read_bytes() != path.read_bytes():
                    arguments.extend(["-e", str(relative), path, "extract=true"])
        command(arguments)
        paths["delta" + suffix] = delta
        cdhashes[suffix] = re.search(r"^CDHash=(.+)$", command(["codesign", "-d", "-vvv", host_arm64], text=True).stderr, re.MULTILINE).group(1)

    def attributes(path):
        digest = command(["openssl", "dgst", "-sha1", "-binary", path]).stdout
        signature = command(["openssl", "dgst", "-sha1", "-sign", keys / "dsa.pem"], input=digest).stdout
        return {"Url": path.as_uri(), "Length": str(path.stat().st_size), "DsaSignature": base64.b64encode(signature).decode(), "EdSignature": command([tool, "sign", path, key], text=True).stdout.strip(), "FileName": path.name, "InternalUrl": "https://t.me/update_lab_files/1"}

    signatures = {name: attributes(path) for name, path in paths.items()}

    def enclosure(name="universal", version="101", variants=False):
        row = {"sparkle:version": version, "sparkle:shortVersionString": "1." + version, "type": "application/octet-stream"}
        mapping = {"Url": "url", "Length": "length", "DsaSignature": "sparkle:dsaSignature", "EdSignature": "sparkle:edSignature", "FileName": "fileName", "InternalUrl": "internalUrl"}
        row.update({mapping[key]: value for key, value in signatures[name].items()})
        if variants:
            for variant in ["arm64", "x86_64"]:
                row.update({variant + key: value for key, value in signatures[variant].items()})
        return row

    def feed(name, row, native=False, minimum=None, preceding=None):
        rss = XML.Element("rss", {"version": "2.0", "xmlns:sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"})
        channel = XML.SubElement(rss, "channel")
        if preceding:
            XML.SubElement(XML.SubElement(channel, "item"), "enclosure", preceding)
        item = XML.SubElement(channel, "item")
        XML.SubElement(item, "title").text = "Update lab"
        XML.SubElement(item, "description").text = "First line & second line"
        XML.SubElement(item, "enclosure", row)
        if minimum:
            XML.SubElement(item, "sparkle:minimumSystemVersion").text = minimum
        if native:
            XML.SubElement(XML.SubElement(item, "sparkle:deltas"), "enclosure", dict(enclosure(), **{"sparkle:deltaFrom": "100"}))
        path = output / "feeds" / (name + ".xml")
        path.write_bytes(XML.tostring(rss, encoding="utf-8", xml_declaration=True))
        command([tool, "sign-feed", path, key])

    feed("universal", enclosure())
    feed("channel", dict(enclosure(), url="https://127.0.0.1:9/unreachable.zip"))
    signed_feed = (output / "feeds/universal.xml").read_bytes()
    (output / "feeds/tampered-feed.xml").write_bytes(signed_feed.replace(b"First", b"Wrong"))
    content, trailer = signed_feed.rsplit(b"<!-- sparkle-signatures:\n", 1)
    (output / "feeds/unsigned-feed.xml").write_bytes(content)
    signature_line = trailer.splitlines()[0]
    (output / "feeds/bad-feed-signature.xml").write_bytes(signed_feed.replace(signature_line, b"edSignature: " + base64.b64encode(bytes(64))))
    feed("arch", enclosure(variants=True))
    feed("native", enclosure(variants=True), native=True)
    row = enclosure(variants=True)
    row.update({"arm64Bcj" + key: value for key, value in signatures["arm64Bcj"].items()})
    feed("bcj", row)
    row = enclosure(variants=True)
    row["arm64DsaSignature"] = signatures["x86_64"]["DsaSignature"]
    row["arm64EdSignature"] = signatures["x86_64"]["EdSignature"]
    feed("bad-arch", row)
    row = enclosure(variants=True)
    del row["arm64InternalUrl"]
    feed("partial", row)
    row = enclosure()
    row["sparkle:dsaSignature"] = signatures["x86_64"]["DsaSignature"]
    row["sparkle:edSignature"] = signatures["x86_64"]["EdSignature"]
    feed("bad-signature", row)
    row = enclosure()
    row["sparkle:edSignature"] = signatures["x86_64"]["EdSignature"]
    feed("bad-ed-signature", row)
    row = enclosure()
    tampered = output / "archives/tampered.zip"
    data = bytearray(paths["universal"].read_bytes())
    data[len(data) // 2] ^= 1
    tampered.write_bytes(data)
    row["url"] = tampered.as_uri()
    feed("tampered", row)
    feed("foreign", enclosure("foreign"))
    feed("older", enclosure("older", "99"))
    feed("same-version", enclosure("same-version"))
    feed("newer", enclosure("arm64-newer", "102"))
    feed("newer-offline", dict(enclosure("arm64-newer", "102"), url=(output / "archives/missing.tar.xz").as_uri()))
    (output / "feeds/newer-unsigned.xml").write_bytes((output / "feeds/newer.xml").read_bytes().rsplit(b"<!-- sparkle-signatures:\n", 1)[0])
    feed("forbidden", enclosure(), preceding=dict(enclosure("arm64-newer", "102"), forbidden="true"))
    feed("minimum-os", enclosure(), minimum="99.0")
    row = enclosure("dmg")
    row["sparkle:dsaSignature"] = signatures["x86_64"]["DsaSignature"]
    row["sparkle:edSignature"] = signatures["x86_64"]["EdSignature"]
    feed("dmg-fallback", row)
    for suffix in ["", "-ed"]:
        row = enclosure(variants=True)
        row.update({"arm64Delta0" + key: value for key, value in signatures["delta" + suffix].items()})
        row.update({"arm64Delta0From": "100", "arm64Delta0CDHash": cdhashes[suffix]})
        feed("delta" + suffix, row)
    (output / "fixtures.json").write_text(json.dumps({"public_test_key": public, "bundle_id": bundle_id, "scenarios": SCENARIOS}, indent=2) + "\n")


def read_processes():
    output = subprocess.check_output(["/bin/ps", "-ww", "-x", "-o", "pid=,ppid=,rss=,command="], text=True)
    rows = {}
    for line in output.splitlines():
        pid, parent, rss, command = line.strip().split(None, 3)
        rows[int(pid)] = {"ppid": int(parent), "rss_bytes": int(rss) * 1024, "command": command}
    return rows


class ProcessMemory:
    def __init__(self, environment):
        self.root_pid = None
        self.host = environment.get("TG_UPDATE_ARCH_LAB_HOST")
        self.identifier = None
        if self.host:
            self.identifier = plistlib.loads((Path(self.host) / "Contents/Info.plist").read_bytes()).get("CFBundleIdentifier")
        initial = read_processes()
        self.preexisting = set(initial)
        self.processes = {}
        self.peak_rss_bytes = 0
        self.peak_processes = []
        self.samples = 0
        self.last_sample = None
        self.max_sample_gap = 0
        self.overlapping_companion_peak_rss_bytes = 0
        self.window_samples = 0
        self.window_violations = []
        self.sample(rows=initial)

    def sample(self, harness_running=True, rows=None):
        if rows is None:
            rows = read_processes()
        now = time.monotonic()
        if self.last_sample is not None:
            self.max_sample_gap = max(self.max_sample_gap, now - self.last_sample)
        self.last_sample = now
        self.samples += 1
        selected = {self.root_pid}
        for pid, row in rows.items():
            command = row["command"]
            retained = pid in self.processes and self.processes[pid]["command"] == command
            target = self.host and self.host in command
            installer = self.identifier and re.search(r"(?:^|\s)" + re.escape(self.identifier) + r"(?:\.telegram-update\.[^\s]+)?(?:\s|$)", command)
            if retained or target or (pid not in self.preexisting and installer):
                selected.add(pid)
        while True:
            descendants = {pid for pid, row in rows.items() if row["ppid"] in selected}
            if descendants <= selected:
                break
            selected.update(descendants)
        self.window_samples += 1
        for window in read_windows():
            if window["pid"] in selected and window not in self.window_violations:
                self.window_violations.append(window)
        current = []
        for pid in sorted(selected & rows.keys()):
            row = rows[pid]
            peak = max(row["rss_bytes"], self.processes.get(pid, {}).get("peak_rss_bytes", 0))
            self.processes[pid] = dict(row, pid=pid, peak_rss_bytes=peak)
            current.append(dict(row, pid=pid))
        total = sum(row["rss_bytes"] for row in current)
        if harness_running:
            companions = sum(row["rss_bytes"] for row in current if row["pid"] != self.root_pid)
            self.overlapping_companion_peak_rss_bytes = max(self.overlapping_companion_peak_rss_bytes, companions)
        if total > self.peak_rss_bytes:
            self.peak_rss_bytes = total
            self.peak_processes = current


def measured_run(arguments, environment, log, timeout=120, tick=None, complete=None, target=None, metrics=None):
    memory = ProcessMemory(environment)
    started = time.monotonic()
    with log.open("wb") as stream:
        process = subprocess.Popen(list(map(str, arguments)), env=environment, stdout=stream, stderr=subprocess.STDOUT, start_new_session=True)
        memory.root_pid = process.pid
        timed_out = False
        completed = False
        harness_rss = 0
        harness_finished = None
        target_stopping = None
        try:
            while True:
                memory.sample(harness_running=process.returncode is None)
                if process.returncode is None:
                    pid, status, usage = os.wait4(process.pid, os.WNOHANG)
                    if pid:
                        process.returncode = os.waitstatus_to_exitcode(status)
                        harness_rss = usage.ru_maxrss
                        harness_finished = time.monotonic()
                if process.returncode is not None:
                    if target is not None and target.poll() is None:
                        if target_stopping is None:
                            target.terminate()
                            target_stopping = time.monotonic()
                        elif time.monotonic() - target_stopping >= 5:
                            target.kill()
                    else:
                        completed = complete is None or complete()
                        if completed:
                            break
                elif tick:
                    tick()
                if time.monotonic() - started >= timeout or (harness_finished is not None and time.monotonic() - harness_finished >= 15):
                    timed_out = True
                    break
                time.sleep(0.025)
        finally:
            if process.returncode is None:
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                process.wait()
        seconds = time.monotonic() - started
        rss = max(harness_rss + memory.overlapping_companion_peak_rss_bytes, memory.peak_rss_bytes)
        scope = "process-tree-through-completion" if complete is not None else "process-tree-through-harness-exit"
        measurement = {"scope": scope, "completed": completed, "seconds": seconds, "rss_bytes": rss, "harness_seconds": harness_finished - started if harness_finished is not None else None, "harness_peak_rss_bytes": harness_rss, "sampled_peak_rss_bytes": memory.peak_rss_bytes, "sample_interval_seconds": 0.025, "max_sample_gap_seconds": memory.max_sample_gap, "samples": memory.samples, "processes": list(memory.processes.values()), "peak_processes": memory.peak_processes}
        measurement["overlapping_companion_peak_rss_bytes"] = memory.overlapping_companion_peak_rss_bytes
        measurement["rss_accounting"] = "harness-peak-plus-overlapping-companions"
        measurement["window_samples"] = memory.window_samples
        measurement["window_violations"] = memory.window_violations
        log.with_suffix(".metrics.json").write_text(json.dumps(measurement, indent=2) + "\n")
        if metrics is not None:
            metrics.update(measurement)
        return process.returncode, seconds, rss, timed_out


def modern_feed_content(content, archives):
    return content.replace(archives.as_uri().encode() + b"/", b"https://update-lab.invalid/")


@contextmanager
def archive_transport(fixtures, folder, environment, name, baseline):
    if name not in ("http-filename-thin", "http-filename-delta"):
        yield
        return

    class ArchiveHandler(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(fixtures / "archives"), **kwargs)

        def end_headers(self):
            self.send_header("Content-Disposition", "attachment; filename=download")
            super().end_headers()

        def log_message(self, *args):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), ArchiveHandler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        origin = f"http://127.0.0.1:{server.server_port}"
        from urllib.parse import urlparse
        source = Path(urlparse(environment["TG_UPDATE_ARCH_LAB_FEED"]).path)
        content = source.read_bytes().split(b"<!-- sparkle-signatures:\n", 1)[0]
        prefix = (fixtures / "archives").as_uri() if baseline else "https://update-lab.invalid"
        content = content.replace(prefix.encode(), origin.encode())
        feed = folder / "http-feed.xml"
        feed.write_bytes(content)
        command([fixtures / "build/ed25519-sign", "sign-feed", feed, fixtures / "keys/ed-test-seed"])
        environment["TG_UPDATE_ARCH_LAB_FEED"] = feed.as_uri()
        environment.pop("TG_UPDATE_ARCH_LAB_ARCHIVE_ROOT", None)
        yield
    finally:
        server.shutdown()
        server.server_close()
        thread.join()


@contextmanager
def running_target(host, environment, log):
    with log.open("wb") as stream:
        process = subprocess.Popen([str(host / "Contents/MacOS/UpdLab"), "--hold"], env=environment, stdout=stream, stderr=subprocess.STDOUT)
        try:
            launches = host.parent / "launches.jsonl"
            deadline = time.monotonic() + 10
            while True:
                rows = [json.loads(line) for line in launches.read_text().splitlines()] if launches.exists() else []
                if process.poll() is not None:
                    raise ValueError("fixture target exited before the update check")
                if any(row.get("pid") == process.pid for row in rows):
                    break
                if time.monotonic() >= deadline:
                    raise ValueError("fixture target did not register its launch")
                time.sleep(0.01)
            yield process
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


def run(fixtures, executable, output, names, baseline=False):
    output.mkdir(parents=True, exist_ok=True)
    results = []
    specifications = {
        "old121-to-ed-only": ("universal", "universal", {}, []),
        "arm64": ("arch", "arm64", {}, []),
        "x86_64": ("arch", "x86_64", {"ARCH": "x86_64"}, []),
        "rosetta": ("arch", "universal", {"ARCH": "x86_64", "TRANSLATED": "1"}, []),
        "macos1014": ("arch", "universal", {"ARCH": "x86_64", "OS": "10.14"}, []),
        "arm64-bcj": ("bcj", "arm64", {"ARM64XZ": "1"}, ["arm64Bcj.tar.xz"]),
        "bad-arch-signature": ("bad-arch", "universal", {}, ["rejected archive"]),
        "partial-arch": ("partial", "universal", {}, []),
        "native-delta-stripped": ("native", "arm64", {}, ["loading arm64.tar.xz"]),
        "bad-signature": ("bad-signature", "host", {}, ["failed", "signature"]),
        "tampered-archive": ("tampered", "host", {}, ["failed", "signature"]),
        "foreign-designated-requirement": ("foreign", "host", {}, ["failed", "not signed like"]),
        "downgrade": ("older", "host", {}, ["uptodate"]),
        "http-filename-thin": ("arch", "arm64", {}, ["ready 101 arm64.tar.xz"]),
        "http-filename-delta": ("delta", "arm64", {}, ["loading arm64.delta", "ready 101 arm64.delta"]),
        "staged-offline": ("arch", "arm64", {"STAGE_FEED": (fixtures / "feeds/newer-offline.xml").as_uri(), "ALLOW_STAGE_REJECTION": "1"}, ["staging over 101", "staged check finished; keeping ready 101"]),
        "staged-refresh": ("arch", "arm64-newer", {"STAGE_FEED": (fixtures / "feeds/newer.xml").as_uri()}, ["staging over 101", "promoted", "ready 102"]),
        "ready-tamper": ("universal", "host", {"TAMPER": "modify"}, ["tampered", "failed"]),
        "helper-delta": ("delta", "arm64", {}, ["loading arm64.delta", "ready 101 arm64.delta"]),
        "forbidden": ("forbidden", "universal", {}, ["ready 101"]),
        "minimum-os": ("minimum-os", "host", {}, ["uptodate"]),
        "dmg-fallback": ("dmg-fallback", "host", {}, ["Unsupported update archive"] if baseline else ["failed", "signature"]),
        "install-on-quit": ("universal", "universal", {"MODE": "hold-quit"}, ["waiting for quit", "quitting with ready update"]),
        "fallback-install-on-quit": ("bad-arch", "universal", {"MODE": "hold-quit"}, ["rejected archive", "waiting for quit", "quitting with ready update"]),
        "relaunch": ("universal", "universal", {"RELAUNCH": "1"}, ["ready 101"]),
        "channel": ("channel", "universal", {"CHANNEL_FEED": str(fixtures / "feeds/channel.xml"), "CHANNEL_ARCHIVE": str(fixtures / "archives/universal.zip")}, ["channel feed received", "channel archive received", "ready 101"]),
        "unsigned-staged-feed": ("arch", "arm64-newer" if baseline else "arm64", {"STAGE_FEED": (fixtures / "feeds/newer-unsigned.xml").as_uri(), "ALLOW_STAGE_REJECTION": "1"}, ["staging over 101", "promoted"] if baseline else ["staging over 101", "staged check finished; keeping ready 101"]),
    }
    for name in ["tampered-feed", "unsigned-feed", "bad-feed-signature"]:
        specifications[name] = (name, "universal" if baseline else "host", {}, [] if baseline else ["failed", "feed signature"])
    specifications["bad-ed-signature"] = ("bad-ed-signature", "universal" if baseline else "host", {}, [] if baseline else ["failed", "signature"])
    specifications["same-version"] = ("same-version", "same-version" if baseline else "host", {}, [] if baseline else ["failed", "newer than the installed app"])
    for name in select_scenarios(names):
        folder = output / name
        folder.mkdir()
        home = folder / "home"
        home.mkdir()
        host = folder / "UpdLab.app"
        host_name = "host-arm64" if name in ("helper-delta", "http-filename-delta") else "host"
        if not baseline:
            host_name += "-ed"
        shutil.copytree(fixtures / "apps" / host_name / "UpdLab.app", host, symlinks=True)
        feed, expected, overrides, markers = specifications[name]
        if not baseline and name in ("helper-delta", "http-filename-delta"):
            feed += "-ed"
        environment = {key: value for key, value in os.environ.items() if not key.startswith(("TG_UPDATE_", "TG_DELTA_LAB_"))}
        environment.update({"CFFIXED_USER_HOME": str(home), "TG_ISOLATED_PROFILE": "update-lab", "TG_UPDATE_ARCH_LAB": str(folder / "report.txt"), "TG_UPDATE_ARCH_LAB_HOST": str(host), "TG_UPDATE_ARCH_LAB_FEED": (fixtures / "feeds" / (feed + ".xml")).as_uri(), "TG_UPDATE_ARCH_LAB_ARCH": "arm64", "TG_UPDATE_ARCH_LAB_FEED_PUBLIC_KEY": json.loads((fixtures / "fixtures.json").read_text())["public_test_key"], "TG_UPDATE_ARCH_LAB_DELTA_HELPER": str(executable.parent / "Contents/Helpers/TelegramUpdateDelta")})
        environment.update({"TG_UPDATE_ARCH_LAB_" + key: value for key, value in overrides.items()})
        if not baseline:
            environment["TG_UPDATE_ARCH_LAB_ARCHIVE_ROOT"] = str(fixtures / "archives")
            for key in ("TG_UPDATE_ARCH_LAB_FEED", "TG_UPDATE_ARCH_LAB_STAGE_FEED", "TG_UPDATE_ARCH_LAB_CHANNEL_FEED"):
                if key in environment:
                    environment[key] = environment[key].replace("/feeds/", "/feeds2/")
        evidence = {}
        options = {}
        if name in ("install-on-quit", "fallback-install-on-quit"):
            quit_file = folder / "quit"
            environment["TG_UPDATE_ARCH_LAB_QUIT_FILE"] = str(quit_file)
            ready_at = None

            def quit_when_ready():
                nonlocal ready_at
                report_path = folder / "report.txt"
                if quit_file.exists() or not report_path.exists() or "waiting for quit" not in report_path.read_text():
                    return
                if ready_at is None:
                    ready_at = time.monotonic()
                if time.monotonic() - ready_at >= 0.5:
                    evidence["version_before_quit"] = plistlib.loads((host / "Contents/Info.plist").read_bytes()).get("CFBundleVersion")
                    quit_file.touch()

            options["tick"] = quit_when_ready
        installed = None
        installed_at = None
        measurement = {}

        def installation_complete():
            nonlocal installed, installed_at
            try:
                installed = plistlib.loads((host / "Contents/Info.plist").read_bytes()).get("LabArchive")
            except (OSError, plistlib.InvalidFileException):
                installed = None
            if installed != expected:
                return False
            if installed_at is None:
                installed_at = time.monotonic()
            if name in ("relaunch", "install-on-quit", "fallback-install-on-quit"):
                launches = folder / "launches.jsonl"
                try:
                    evidence["launches"] = [json.loads(line) for line in launches.read_text().splitlines()] if launches.exists() else []
                except (OSError, json.JSONDecodeError):
                    return False
                if name == "relaunch":
                    return any(row.get("path") == str(host) and row.get("version") == "101" for row in evidence["launches"])
                return time.monotonic() - installed_at >= 1
            return True

        with archive_transport(fixtures, folder, environment, name, baseline):
            with running_target(host, environment, folder / "target.txt") as target:
                evidence["target_running"] = target.poll() is None
                code, seconds, rss, timed_out = measured_run([executable], environment, folder / "stdout.txt", complete=installation_complete, target=target, metrics=measurement, **options)
        report = (folder / "report.txt").read_text() if (folder / "report.txt").exists() else ""
        evidence["ready_observed"] = "ready 101 " in report
        ui_report = folder / "report.txt.ui.json"
        evidence["ui_states"] = json.loads(ui_report.read_text()) if ui_report.exists() else None
        if name in ("relaunch", "install-on-quit", "fallback-install-on-quit"):
            for row in evidence.get("launches", []):
                if row.get("path") == str(host) and row.get("version") == "101":
                    executable_path = host / "Contents/MacOS/UpdLab"
                    running = subprocess.run(["ps", "-p", str(row["pid"]), "-o", "comm="], capture_output=True, text=True)
                    if running.returncode == 0 and running.stdout.strip() == str(executable_path):
                        try:
                            os.kill(row["pid"], signal.SIGTERM)
                        except ProcessLookupError:
                            pass
        try:
            evidence["installed_version"] = plistlib.loads((host / "Contents/Info.plist").read_bytes()).get("CFBundleVersion")
        except (OSError, plistlib.InvalidFileException):
            evidence["installed_version"] = None
        runtime = re.search(r"^runtime (.+)$", report, re.MULTILINE)
        evidence["client_framework"] = runtime.group(1) if runtime else None
        installed_framework = host / "Contents/Frameworks/Sparkle.framework/Resources/Info.plist"
        evidence["installed_framework"] = plistlib.loads(installed_framework.read_bytes()).get("CFBundleShortVersionString") if installed_framework.exists() else None
        expected_code = 3 if name in ("downgrade", "minimum-os") else 2 if expected == "host" else 0
        valid = code == expected_code and not timed_out and installed == expected and all(marker in report for marker in markers)
        lifecycle = lifecycle_failures(name, evidence, host)
        if measurement.get("window_violations"):
            lifecycle.append("an updater-owned window appeared")
        if name == "staged-offline" and not baseline and report.count("extraction-root ") != 1:
            lifecycle.append("failed refresh must retain the original extraction without extracting it again")
        row = {"name": name, "passed": valid and not lifecycle, "exit_code": code, "seconds": seconds, "rss_bytes": rss, "measurement": measurement, "installed": installed, "expected": expected, "timed_out": timed_out, "evidence": evidence, "lifecycle_failures": lifecycle}
        results.append(row)
        print(("PASS " if row["passed"] else "FAIL ") + name + f" ({seconds:.3f}s; {rss / (1 << 20):.1f} MiB)", flush=True)
        (output / "results.json").write_text(json.dumps(results, indent=2) + "\n")
    return results


def signed_run(output):
    prepare_output(output)
    identity = os.environ.get("IMAGE_LAB_SIGN_IDENTITY")
    if not identity or identity == "-":
        raise ValueError("set IMAGE_LAB_SIGN_IDENTITY to the identity used to sign the lab")
    build_module = load_module("update_lab_build", HERE / "build.py")
    original_framework = build_module.framework_path(os.environ.get("SPARKLE1_FRAMEWORK"), version="1.21.0")
    framework = copy_framework(original_framework, output / "frameworks", identity)
    modern_source = build_module.build_sparkle2(output / "sparkle2-framework-build")
    modern_framework = copy_framework(modern_source, output / "frameworks2", identity)
    consumer_checks = command([sys.executable, "-m", "unittest", "test_user_interface", "test_lifecycle", "test_consumers"], cwd=HERE, env=dict(os.environ, SPARKLE2_FRAMEWORK=str(modern_framework)))
    (output / "consumer-checks.log").write_bytes(consumer_checks.stdout + consumer_checks.stderr)
    migration = load_module("update_lab_migration", HERE / "migration.py")
    fixtures = output / "fixtures"
    make(fixtures, identity)
    modern_feeds = fixtures / "feeds2"
    modern_feeds.mkdir()
    for feed in (fixtures / "feeds").glob("*.xml"):
        content = feed.read_bytes()
        content = modern_feed_content(content, fixtures / "archives")
        target = modern_feeds / feed.name
        target.write_bytes(content)
        if feed.name not in ("unsigned-feed.xml", "newer-unsigned.xml", "tampered-feed.xml", "bad-feed-signature.xml"):
            command([fixtures / "build/ed25519-sign", "sign-feed", target, fixtures / "keys/ed-test-seed"])
    executables = {}
    for role in ["baseline", "candidate"]:
        executable = build_module.build(output / role / "build", framework if role == "baseline" else modern_framework, baseline=role == "baseline")
        sign(executable, identity)
        sign(executable.parent / "Contents/Helpers/TelegramUpdateDelta", identity)
        executables[role] = executable
    measurements = {role: [] for role in executables}
    for index, name in enumerate(SCENARIOS):
        for role in (["baseline", "candidate"] if index % 2 == 0 else ["candidate", "baseline"]):
            measurements[role].extend(run(fixtures, executables[role], output / role / "runs", [name], baseline=role == "baseline"))
    failures = budget_failures(measurements["baseline"], measurements["candidate"])
    failures.extend(ui_sequence_failures(measurements["baseline"], measurements["candidate"]))
    modern_executable = migration.build(output / "migration/build", modern_framework, command)
    shutil.copy2(modern_executable.parent / "host", executables["candidate"].parent / "host")
    modern_executable = executables["candidate"]
    transitions = migration.run(output / "migration/runs", fixtures, {"legacy": framework, "modern": modern_framework}, executables["baseline"], modern_executable, identity, SimpleNamespace(sign=sign, command=command, measured_run=measured_run, running_target=running_target))
    transition_baseline = [dict(transitions[0], name="framework-install")] if transitions else []
    transition_candidate = [dict(transitions[1], name="framework-install")] if len(transitions) == 2 else []
    migration_budgets = budget_failures(transition_baseline, transition_candidate)
    failures.extend(migration_budgets)
    acceptance = [row for row in measurements["candidate"] if row["name"] in REQUIRED_ACCEPTANCE] + transitions
    versions = {role: plistlib.loads(((framework if role == "baseline" else modern_framework) / "Resources/Info.plist").read_bytes())["CFBundleShortVersionString"] for role in executables}
    versions["migration"] = plistlib.loads((modern_framework / "Resources/Info.plist").read_bytes())["CFBundleShortVersionString"]
    report = {"baseline_commit": build_module.BASELINE, "framework": str(framework), "migration_framework": str(modern_framework), "sparkle2_commit": build_module.SPARKLE2_COMMIT, "framework_versions": versions, "measurements": measurements, "migration": transitions, "migration_budget_failures": migration_budgets, "failures": failures, "acceptance": acceptance, "pending_coverage": []}
    failures.extend(acceptance_failures(report))
    (output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
    if failures:
        raise ValueError("\n".join(failures))
    print(f"PASS {len(SCENARIOS)} scenarios on baseline and candidate; budgets passed", flush=True)


def main():
    parser = argparse.ArgumentParser()
    subparsers = parser.add_subparsers(dest="action", required=True)
    signed = subparsers.add_parser("signed-run")
    signed.add_argument("output", type=Path)
    fixtures = subparsers.add_parser("make")
    fixtures.add_argument("output", type=Path)
    runner = subparsers.add_parser("run")
    runner.add_argument("fixtures", type=Path)
    runner.add_argument("executable", type=Path)
    runner.add_argument("output", type=Path)
    runner.add_argument("scenarios", nargs="*")
    args = parser.parse_args()
    if args.action == "signed-run":
        signed_run(args.output.resolve())
    elif args.action == "make":
        prepare_output(args.output.resolve())
        make(args.output.resolve(), os.environ.get("IMAGE_LAB_SIGN_IDENTITY"))
    else:
        results = run(args.fixtures.resolve(), args.executable.resolve(), args.output.resolve(), args.scenarios)
        if not all(row["passed"] for row in results):
            raise ValueError("one or more update lab scenarios failed")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        if isinstance(error, subprocess.CalledProcessError):
            sys.stderr.buffer.write(error.stdout or b"") if isinstance(error.stdout, bytes) else sys.stderr.write(error.stdout or "")
            sys.stderr.buffer.write(error.stderr or b"") if isinstance(error.stderr, bytes) else sys.stderr.write(error.stderr or "")
        sys.exit(str(error))

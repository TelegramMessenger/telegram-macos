import base64
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
import time
import xml.etree.ElementTree as XML

from build import framework_path
from deploy_feed import generate


HERE = Path(__file__).resolve().parent
COVERAGE = "deploy versions and sign_update output installed by the production adapter"
SCENARIOS = ("old121-to-sparkle2-dsa", "sparkle2-to-sparkle2-eddsa")


def transition_failures(name, evidence):
    if name not in SCENARIOS:
        raise ValueError("unknown migration scenario: " + name)
    required = "1.21.0" if name == SCENARIOS[0] else "2.10.1"
    expected = {"client_framework": required, "installed_framework": "2.10.1", "installed_version": "101", "installer_started": True}
    if name == SCENARIOS[1]:
        expected.update(production_adapter=True, deploy_generated=True)
    return [f"{name}: expected {key}={value}, observed {evidence.get(key)}" for key, value in expected.items() if evidence.get(key) != value]


def feed_bytes(url, length, dsa, ed):
    rss = XML.Element("rss", {"version": "2.0", "xmlns:sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"})
    channel = XML.SubElement(rss, "channel")
    item = XML.SubElement(channel, "item")
    XML.SubElement(item, "title").text = "Sparkle migration"
    XML.SubElement(item, "enclosure", {"url": url, "length": str(length), "type": "application/octet-stream", "sparkle:version": "101", "sparkle:shortVersionString": "1.101", "sparkle:dsaSignature": dsa, "sparkle:edSignature": ed})
    return XML.tostring(rss, encoding="utf-8", xml_declaration=True)


def build(output, framework, command):
    framework = framework_path(framework, version="2.10.1")
    output.mkdir(parents=True, exist_ok=True)
    main = output / "main.swift"
    main.write_bytes((HERE / "Sparkle2Main.swift").read_bytes())
    executable = output / "MigrationHarness"
    command(["xcrun", "swiftc", "-O", "-module-cache-path", output / "modules", "-F", framework.parent, "-framework", "Sparkle", "-Xlinker", "-rpath", "-Xlinker", framework.parent, main, "-o", executable])
    for arch, minimum in [("arm64", "11.0"), ("x86_64", "10.13")]:
        command(["xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa", "-arch", arch, "-mmacosx-version-min=" + minimum, HERE / "MigrationHost.m", "-o", output / arch])
    command(["xcrun", "lipo", "-create", output / "arm64", output / "x86_64", "-output", output / "host"])
    return executable


def make_app(path, version, framework, host_binary, fixtures, bundle_id, identity, lab):
    contents = path / "Contents"
    (contents / "MacOS").mkdir(parents=True)
    (contents / "Resources").mkdir()
    (contents / "Frameworks").mkdir()
    shutil.copy2(host_binary, contents / "MacOS/UpdLab")
    shutil.copytree(framework, contents / "Frameworks/Sparkle.framework", symlinks=True)
    public = json.loads((fixtures / "fixtures.json").read_text())["public_test_key"]
    info = {"CFBundleIdentifier": bundle_id, "CFBundleName": "UpdLab", "CFBundleExecutable": "UpdLab", "CFBundlePackageType": "APPL", "CFBundleVersion": version, "CFBundleShortVersionString": "1." + version, "LSMinimumSystemVersion": "10.13", "SUFeedURL": "https://update-lab.invalid/beta/versions.xml", "SUEnableAutomaticChecks": False, "SUAutomaticallyUpdate": False, "LabArchive": "universal" if version == "101" else "host"}
    if (framework / "Headers/SUBasicUpdateDriver.h").exists():
        shutil.copy2(fixtures / "keys/dsa_pub.pem", contents / "Resources/dsa_pub.pem")
        info["SUPublicDSAKeyFile"] = "dsa_pub.pem"
    else:
        info.update(SUPublicEDKey=public, SUVerifyUpdateBeforeExtraction=True, SURequireSignedFeed=True, SUSignedFeedFailureExpirationInterval=0)
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    lab.sign(path, identity)
    return path


def run(output, fixtures, frameworks, legacy_executable, modern_executable, identity, lab):
    output.mkdir(parents=True, exist_ok=True)
    temporary_root = Path(lab.command([modern_executable, "--temporary-root"], text=True).stdout.strip()) / "tg-updater"
    temporary_root.mkdir(mode=0o700, exist_ok=True)
    results = []
    for name in SCENARIOS:
        folder = output / name
        folder.mkdir()
        (folder / "home").mkdir()
        legacy = name == SCENARIOS[0]
        bundle_id = "org.telegram.migration." + hashlib.sha256(str(folder).encode()).hexdigest()[:16]
        host = make_app(folder / "UpdLab.app", "100", frameworks["legacy" if legacy else "modern"], modern_executable.parent / "host", fixtures, bundle_id, identity, lab)
        target = make_app(folder / "target/UpdLab.app", "101", frameworks["modern"], modern_executable.parent / "host", fixtures, bundle_id, identity, lab)
        initial = json.loads(lab.command([host / "Contents/MacOS/UpdLab"]).stdout)
        required = "1.21.0" if legacy else "2.10.1"
        if initial != {"version": "100", "framework": required}:
            raise ValueError(f"{name}: the initial fixture did not load Sparkle {required}: {initial}")
        with tempfile.TemporaryDirectory(prefix="migration-", dir=temporary_root) as temporary:
            archive = Path(temporary) / "update.zip"
            feed = Path(temporary) / "feed.xml"
            lab.command(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", target, archive])
            tool = fixtures / "build/ed25519-sign"
            key = fixtures / "keys/ed-test-seed"
            generate(output / "deploy-build", feed, archive, target, key, fixtures / "keys/dsa.pem")
            if legacy:
                content = feed.read_bytes().split(b"<!-- sparkle-signatures:\n", 1)[0]
                enclosure_url = "https://update-lab.invalid/beta/update.zip"
                feed.write_bytes(content.replace(enclosure_url.encode(), archive.as_uri().encode()))
                lab.command([tool, "sign-feed", feed, key])
            shutil.copy2(feed, folder / "feed.xml")
            environment = {key: value for key, value in os.environ.items() if not key.startswith(("TG_UPDATE_", "TG_DELTA_LAB_"))}
            environment.update(CFFIXED_USER_HOME=str(folder / "home"), TG_UPDATE_ARCH_LAB=str(folder / "report.txt"), TG_UPDATE_ARCH_LAB_HOST=str(host), TG_UPDATE_ARCH_LAB_FEED=feed.as_uri(), TG_UPDATE_ARCH_LAB_LEGACY="1", TG_ISOLATED_PROFILE="migration-lab")
            if not legacy:
                environment["TG_UPDATE_ARCH_LAB_ARCHIVE"] = str(archive)
            executable = legacy_executable if legacy else modern_executable
            installed = {}
            measurement = {}

            def installation_complete():
                nonlocal installed
                try:
                    installed = json.loads(lab.command([host / "Contents/MacOS/UpdLab"], timeout=2).stdout)
                except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired, json.JSONDecodeError):
                    installed = {}
                return installed.get("version") == "101" and installed.get("framework") == "2.10.1"

            with lab.running_target(host, environment, folder / "target.txt") as target_process:
                code, seconds, rss, timed_out = lab.measured_run([executable], environment, folder / "stdout.txt", complete=installation_complete, target=target_process, metrics=measurement)
            report = (folder / "report.txt").read_text() if (folder / "report.txt").exists() else ""
            runtime = re.search(r"^runtime (.+)$", report, re.MULTILINE)
            evidence = {"client_framework": runtime.group(1) if runtime else None, "installed_framework": installed.get("framework"), "installed_version": installed.get("version"), "installer_started": ("installing\n" if legacy else "installer-started\n") in report, "deploy_generated": True, "production_adapter": "adapter production\n" in report, "initial_framework": initial["framework"]}
            failures = transition_failures(name, evidence)
            if code != 0 or timed_out:
                failures.append(f"{name}: harness exit {code}; timed_out={timed_out}")
            try:
                lab.command(["codesign", "--verify", "--deep", "--strict", host])
            except subprocess.CalledProcessError as error:
                failures.append(f"{name}: installed signature verification failed: {error.stderr!r}")
            row = {"name": name, "passed": not failures, "seconds": seconds, "rss_bytes": rss, "measurement": measurement, "exit_code": code, "evidence": evidence, "failures": failures, "coverage": COVERAGE}
            results.append(row)
            (output / "results.json").write_text(json.dumps(results, indent=2) + "\n")
            print(("PASS " if row["passed"] else "FAIL ") + name + f" ({seconds:.3f}s; {rss / (1 << 20):.1f} MiB)", flush=True)
    return results

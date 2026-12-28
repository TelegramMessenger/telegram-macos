#!/usr/bin/env python3

import argparse
import plistlib
import re
import subprocess
from pathlib import Path

SANDBOX = {
    "com.apple.security.app-sandbox": True,
    "com.apple.security.hardened-process": True,
    "com.apple.security.hardened-process.checked-allocations": True,
    "com.apple.security.hardened-process.dyld-ro": True,
    "com.apple.security.hardened-process.enhanced-security-version-string": "2",
    "com.apple.security.hardened-process.hardened-heap": True,
    "com.apple.security.hardened-process.platform-restrictions-string": "2",
}
REQUIRED = {"LoomAssetService.xpc", "LoomCMSVerifier.xpc"}


def bundle_services(application):
    directories = [application / "Contents/XPCServices"]
    directories += [appex / "Contents/XPCServices" for appex in (application / "Contents/PlugIns").glob("*.appex")]
    services = [service for directory in directories for service in sorted(directory.glob("*.xpc"))]
    main = {service.name for service in services if service.parent == directories[0]}
    if not REQUIRED <= main:
        raise ValueError(f"Missing required XPC services: {', '.join(sorted(REQUIRED - main))}")
    return services


def require_entitlements(values, service):
    if not isinstance(values, dict) or values.get("com.apple.security.app-sandbox") is not True:
        raise ValueError(f"{service} is missing the App Sandbox entitlement")
    for key, value in values.items():
        expected = SANDBOX.get(key)
        if type(value) is not type(expected) or value != expected:
            raise ValueError(f"{service} contains an unexpected entitlement or value: {key}")
    if service.name in REQUIRED and values != SANDBOX:
        raise ValueError(f"{service} is missing its Enhanced Security entitlements")


def entitlement_file(project, service):
    return project / "Telegram-Mac" / service.stem / f"{service.stem}.entitlements"


def run(*command):
    return subprocess.check_output(command, stderr=subprocess.PIPE)


def codesign_arguments(identity, keychain):
    arguments = ["/usr/bin/codesign", "--force", "--options", "runtime", "--sign", identity]
    if identity == "-":
        arguments += ["--timestamp=none"]
    else:
        arguments += ["--timestamp", "--keychain", str(keychain)]
    return arguments


def sign_nested_frameworks(application, arguments):
    roots = [application] + sorted((application / "Contents/PlugIns").glob("*.appex")) + bundle_services(application)
    for bundle in roots:
        directory = bundle / "Contents/Frameworks"
        code = [item for item in directory.rglob("*") if not item.is_symlink() and item.suffix in (".dylib", ".framework")]
        for item in sorted(code, key=lambda item: (-len(item.parts), str(item))):
            run(*arguments, str(item))


def sign_services(application, project, arguments):
    for service in bundle_services(application):
        entitlements = entitlement_file(project, service)
        require_entitlements(plistlib.loads(entitlements.read_bytes()), service)
        run(*arguments, "--entitlements", str(entitlements), str(service))


def check_services(application, project):
    for service in bundle_services(application):
        expected = plistlib.loads(entitlement_file(project, service).read_bytes())
        require_entitlements(expected, service)
        run("/usr/bin/codesign", "--verify", "--strict", "--all-architectures", str(service))
        info = plistlib.loads((service / "Contents/Info.plist").read_bytes())
        xpc = info.get("XPCService") if isinstance(info, dict) else None
        if not isinstance(info, dict) or info.get("CFBundlePackageType") != "XPC!" or not isinstance(xpc, dict) or xpc.get("ServiceType") != "Application":
            raise ValueError(f"{service} is not an Application XPC service")
        executable = service / "Contents/MacOS" / info["CFBundleExecutable"]
        arches = run("/usr/bin/lipo", "-archs", str(executable)).decode().split()
        if not arches:
            raise ValueError(f"No architectures found in {executable}")
        for arch in arches:
            command = ["/usr/bin/codesign", "-d", "--arch", arch]
            signed = plistlib.loads(run(*command, "--entitlements", "-", "--xml", str(service)))
            require_entitlements(signed, service)
            if signed != expected:
                raise ValueError(f"{service} [{arch}] differs from its entitlement file")
            details = subprocess.run([*command, "--verbose=4", str(service)], check=True, capture_output=True, text=True).stderr
            flags = re.search(r"flags=0x[0-9a-f]+\(([^)]*)\)", details)
            if not flags or "runtime" not in flags[1].split(","):
                raise ValueError(f"{service} [{arch}] is missing hardened runtime")
        print(f"Verified XPC signature for {service.name} ({' '.join(arches)})")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("sign", "sign-appstore", "verify"))
    parser.add_argument("application", type=Path)
    parser.add_argument("project", type=Path)
    parser.add_argument("--identity")
    parser.add_argument("--keychain", type=Path)
    args = parser.parse_args()
    if args.mode != "verify" and (not args.identity or (args.identity != "-" and not args.keychain)):
        parser.error("signing requires an identity and its keychain")
    try:
        if args.mode != "verify":
            signing = codesign_arguments(args.identity, args.keychain)
            if args.mode == "sign-appstore":
                sign_nested_frameworks(args.application, signing)
            sign_services(args.application, args.project, signing)
        check_services(args.application, args.project)
    except subprocess.CalledProcessError as exc:
        detail = exc.stderr.decode(errors="replace") if isinstance(exc.stderr, (bytes, bytearray)) else (exc.stderr or str(exc))
        parser.exit(1, detail + "\n")
    except (OSError, ValueError, KeyError, plistlib.InvalidFileException) as exc:
        parser.exit(1, f"XPC signature verification failed: {exc}\n")


if __name__ == "__main__":
    main()

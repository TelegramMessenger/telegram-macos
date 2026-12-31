import plistlib
import re
import shutil
import subprocess
import sys

DEPLOYMENT = "14.0"
FLAGS = [part for flag in ("-DLOOM_PORTABLE", "-Xfrontend", "-import-module", "-Xfrontend", "CoreGraphics") for part in ("-Xswiftc", flag)]
WINDOW_FLAGS = ["--", "-C", "link-arg=-Wl,-install_name,@rpath/libloom_gpui.dylib"]


def run(*command):
    done = subprocess.run([str(part) for part in command], capture_output=True, text=True)
    if done.returncode != 0:
        sys.exit(f"{' '.join(map(str, command))}\n{done.stdout}{done.stderr}")


def own_service(root, service, identifier):
    path = service / "Contents/Info.plist"
    with open(path, "rb") as file:
        info = plistlib.load(file)
    with open(path, "wb") as file:
        plistlib.dump(info | {"CFBundleIdentifier": identifier}, file)
    run("codesign", "--force", "--deep", "--sign", "-", service)
    run("codesign", "--force", "--sign", "-", "--entitlements", root / f"Telegram-Mac/{service.stem}/{service.stem}.entitlements", service)


def bundle(root, output, window, resources, configuration, services):
    app = output / "Telegram gpui.app"
    shutil.rmtree(app, ignore_errors=True)
    contents, inside, libraries = app / "Contents", app / "Contents/Resources", app / "Contents/Frameworks"
    for folder in (contents / "MacOS", inside, libraries):
        folder.mkdir(parents=True)
    sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-version"], text=True).strip()
    run("vtool", "-set-build-version", "macos", DEPLOYMENT, sdk, "-replace", "-output", contents / "MacOS/Telegram", output / "Telegram")
    for library in [window / "libloom_gpui.dylib", *output.glob("libswiftCompatibility*.dylib")]:
        shutil.copy2(library, libraries)
    for folder in [*output.glob("*.bundle"), output / "en.lproj"]:
        shutil.copytree(folder, inside / folder.name)
    shutil.copytree(output / "Assets.xcassets", inside / "Assets.xcassets")
    (contents / "MacOS/Assets.xcassets").symlink_to("../Resources/Assets.xcassets")
    for item in resources:
        (shutil.copytree if item.is_dir() else shutil.copy2)(item, inside / item.name)
    if services:
        shutil.copytree(services / "Contents/XPCServices", contents / "XPCServices", symlinks=True)
    with open(root / "Telegram-Mac/Info.plist", "rb") as file:
        info = plistlib.load(file)
    kept = {key: value for key, value in info.items() if key.endswith("UsageDescription") or key == "CFBundleVersion"}
    version = re.search(r"MARKETING_VERSION = ([\d.]+);", (root / "Telegram.xcodeproj/project.pbxproj").read_text())[1]
    identifier = "org.telegram.gpui." + configuration
    with open(contents / "Info.plist", "wb") as file:
        plistlib.dump(kept | {
            "CFBundleDevelopmentRegion": "en", "CFBundleExecutable": "Telegram", "CFBundleIdentifier": identifier, "CFBundleName": "Telegram gpui",
            "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version, "SOURCE": "gpui", "LSMinimumSystemVersion": DEPLOYMENT, "NSHighResolutionCapable": True, "NSPrincipalClass": "NSApplication",
        }, file)
    for part in libraries.iterdir():
        run("codesign", "--force", "--sign", "-", part)
    for service in (contents / "XPCServices").glob("*.xpc"):
        own_service(root, service, f"{identifier}.{service.stem}")
    run("codesign", "--force", "--sign", "-", app)
    return app


def tests(app, output):
    runner = app / "Contents/MacOS/xctest"
    runner.symlink_to(subprocess.check_output(["xcrun", "--find", "xctest"], text=True).strip())
    return [(runner, bundle) for bundle in sorted(output.glob("*.xctest"))]

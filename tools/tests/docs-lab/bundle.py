from pathlib import Path
import plistlib
import sys

app = Path(sys.argv[1])
common = {"CFBundleVersion": "1", "CFBundleShortVersionString": "1.0", "CFBundleInfoDictionaryVersion": "6.0", "LSMinimumSystemVersion": "10.15"}
application = dict(common, CFBundleExecutable="DocsLab", CFBundleIdentifier="org.telegram.docs-lab", CFBundleName="DocsLab", CFBundlePackageType="APPL", LSUIElement=True)
root = Path(__file__).resolve().parents[3]
with (root / "Telegram-Mac/DocumentService/Info.plist").open("rb") as stream:
    template = plistlib.load(stream)
files = [(app / "Contents/Info.plist", application)]
for name in ["DocumentService", "DocumentFastService", "DocumentDiagnosticService"]:
    replacements = {
        "$(EXECUTABLE_NAME)": name,
        "$(PRODUCT_BUNDLE_IDENTIFIER)": "org.telegram.docs-lab." + name,
        "$(PRODUCT_NAME)": name,
        "$(MACOSX_DEPLOYMENT_TARGET)": "10.15",
    }
    service = {key: replacements.get(value, value) if isinstance(value, str) else value for key, value in template.items()}
    files.append((app / f"Contents/XPCServices/{name}.xpc/Contents/Info.plist", service))
for path, contents in files:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("wb") as stream:
        plistlib.dump(contents, stream)

from pathlib import Path
import plistlib
import shutil
import sys

root = Path(__file__).resolve().parents[3]
binary = Path(sys.argv[1]).resolve()
output = Path(sys.argv[2]).resolve()
app = output / 'WidgetCapsLab.app'
if app.exists():
    shutil.rmtree(app)
contents = app / 'Contents'
(contents / 'MacOS').mkdir(parents=True)
(contents / 'Resources').mkdir()
shutil.copy2(binary / 'WidgetCapsLab', contents / 'MacOS/WidgetCapsLab')
with (contents / 'Info.plist').open('wb') as file:
    plistlib.dump({'CFBundleIdentifier': 'org.telegram.WidgetCapsLab', 'CFBundleExecutable': 'WidgetCapsLab', 'CFBundlePackageType': 'APPL', 'CFBundleVersion': '1', 'CFBundleShortVersionString': '1', 'LSUIElement': True, 'LSMinimumSystemVersion': '10.13'}, file)
for name in ['WidgetService', 'ModelPreviewService']:
    service = contents / 'XPCServices' / (name + '.xpc') / 'Contents'
    (service / 'MacOS').mkdir(parents=True)
    (service / 'Resources').mkdir()
    shutil.copy2(binary / name, service / 'MacOS' / name)
    with (root / 'Telegram-Mac' / name / 'Info.plist').open('rb') as file:
        info = plistlib.load(file)
    info.update(CFBundleIdentifier='org.telegram.WidgetCapsLab.' + name, CFBundleExecutable=name, CFBundleVersion='1', CFBundleShortVersionString='1')
    with (service / 'Info.plist').open('wb') as file:
        plistlib.dump(info, file)
    for resource in binary.glob('*.bundle'):
        shutil.copytree(resource, service / 'Resources' / resource.name)
for resource in binary.glob('*.bundle'):
    shutil.copytree(resource, contents / 'Resources' / resource.name)
print(app)

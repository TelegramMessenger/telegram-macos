import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
LAB = Path(__file__).resolve().parent
REVISION = '8c4109ea0'


def prepare(output):
    package = output / 'package'
    shutil.copytree(LAB / 'Sources', package / 'Sources', dirs_exist_ok=True)
    paths = ['packages/ChatUI/Sources/ChatUI/ChatContactRowItem.swift', 'packages/PhoneNumberUtils/Sources/PhoneNumberUtils/PhoneNumberUtils.swift']
    originals = {path: subprocess.check_output(['git', 'show', REVISION + ':' + path], cwd=ROOT, text=True) for path in paths}
    expression = 'try? CNContactVCardSerialization.contacts(with: vCard)'
    assert expression in originals[paths[0]]
    phone = originals[paths[1]]
    phone = phone[phone.index('private let phoneNumberUtil'):phone.index('private func removePlus')].replace('formatPhoneNumber', 'originalFormatPhoneNumber')
    baseline = 'import Contacts\nimport libphonenumber\n' + phone + '\nfunc originalContact(_ vCard: Data) -> CNContact? {\n    let contacts = ' + expression + '\n    return contacts?.first\n}\n'
    (package / 'Sources/VCardLab/Baseline.swift').write_text(baseline)
    sys.path.insert(0, str(ROOT / 'tools/tests/vcard-callers'))
    from harness import source
    preview = 'import DocumentXPC\n' + source(ROOT)
    (package / 'Sources/VCardLab/Preview.swift').write_text(preview)
    provenance = dict(revision=REVISION, sources={p: hashlib.sha256(s.encode()).hexdigest() for p, s in originals.items()}, generated_sha256=hashlib.sha256(baseline.encode()).hexdigest())
    provenance['preview_sha256'] = hashlib.sha256(preview.encode()).hexdigest()
    (output / 'baseline-provenance.json').write_text(json.dumps(provenance, indent=2) + '\n')
    document = json.dumps(str(ROOT / 'packages/DocumentXPC'))
    phone_path = json.dumps(str(ROOT / 'submodules/telegram-ios/submodules/libphonenumber'))
    signals = json.dumps(str(ROOT / 'submodules/telegram-ios/submodules/SSignalKit'))
    (package / 'Package.swift').write_text('''// swift-tools-version:5.5
import PackageDescription
let package = Package(name: "VCardLab", platforms: [.macOS(.v10_13)], dependencies: [.package(path: DOCUMENT), .package(path: PHONE), .package(path: SIGNALS)], targets: [
    .executableTarget(name: "VCardLab", dependencies: [.product(name: "DocumentXPC", package: "DocumentXPC"), .product(name: "DocumentServer", package: "DocumentXPC"), .product(name: "libphonenumber", package: "libphonenumber"), .product(name: "SwiftSignalKit", package: "SSignalKit")]),
    .executableTarget(name: "VCardLabService", dependencies: [.product(name: "DocumentServer", package: "DocumentXPC")])
])
'''.replace('DOCUMENT', document).replace('PHONE', phone_path).replace('SIGNALS', signals))
    app = output / 'VCardLab.app'
    common = dict(CFBundleVersion='1', CFBundleShortVersionString='1.0', CFBundleInfoDictionaryVersion='6.0', LSMinimumSystemVersion='10.13')
    info = dict(common, CFBundleExecutable='VCardLab', CFBundleIdentifier='org.telegram.vcard-lab', CFBundleName='VCardLab', CFBundlePackageType='APPL', LSUIElement=True)
    with (ROOT / 'Telegram-Mac/DocumentService/Info.plist').open('rb') as stream:
        template = plistlib.load(stream)
    replacements = {'$(EXECUTABLE_NAME)': 'DocumentService', '$(PRODUCT_BUNDLE_IDENTIFIER)': 'org.telegram.vcard-lab.DocumentService', '$(PRODUCT_NAME)': 'DocumentService', '$(MACOSX_DEPLOYMENT_TARGET)': '10.13'}
    service = {k: replacements.get(v, v) if isinstance(v, str) else v for k, v in template.items()}
    for path, value in [(app / 'Contents/Info.plist', info), (app / 'Contents/XPCServices/DocumentService.xpc/Contents/Info.plist', service)]:
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open('wb') as stream:
            plistlib.dump(value, stream)
    fast = dict(service, CFBundleExecutable='DocumentFastService', CFBundleIdentifier='org.telegram.vcard-lab.DocumentFastService', CFBundleName='DocumentFastService')
    fast_path = app / 'Contents/XPCServices/DocumentFastService.xpc/Contents/Info.plist'
    fast_path.parent.mkdir(parents=True, exist_ok=True)
    with fast_path.open('wb') as stream:
        plistlib.dump(fast, stream)
    for index in range(20):
        cold = dict(service, CFBundleExecutable='DocumentFastServiceCold%d' % index, CFBundleIdentifier='org.telegram.vcard-lab.DocumentFastServiceCold%d' % index, CFBundleName='DocumentFastServiceCold%d' % index)
        cold_path = app / ('Contents/XPCServices/DocumentFastServiceCold%d.xpc/Contents/Info.plist' % index)
        cold_path.parent.mkdir(parents=True, exist_ok=True)
        with cold_path.open('wb') as stream:
            plistlib.dump(cold, stream)
    recognition = dict(service, CFBundleExecutable='DocumentRecognitionService', CFBundleIdentifier='org.telegram.vcard-lab.DocumentRecognitionService', CFBundleName='DocumentRecognitionService')
    recognition_path = app / 'Contents/XPCServices/DocumentRecognitionService.xpc/Contents/Info.plist'
    recognition_path.parent.mkdir(parents=True, exist_ok=True)
    with recognition_path.open('wb') as stream:
        plistlib.dump(recognition, stream)


if __name__ == '__main__':
    prepare(Path(sys.argv[1]).resolve())

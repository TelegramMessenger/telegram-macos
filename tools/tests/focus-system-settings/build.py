import argparse
from dataclasses import dataclass
import importlib.util
import json
from pathlib import Path
import plistlib
import re
import subprocess
import xml.etree.ElementTree as XML


HOST_NAME = 'Telegram Focus CI'
SCHEME = 'FocusSystemSettings'


@dataclass(frozen=True)
class FixtureSigning:
    team: str = ''
    host_id: str = 'org.telegram.FocusSettingsCI'

    @property
    def group(self):
        return f'{self.team or "group"}.{self.host_id}'

    @property
    def settings(self):
        return {
            'CODE_SIGNING_ALLOWED': 'YES', 'DEVELOPMENT_TEAM': self.team,
            'CODE_SIGN_STYLE': 'Automatic' if self.team else 'Manual',
            'CODE_SIGN_IDENTITY': 'Apple Development' if self.team else '-',
        }


def load_extension_builder(root):
    path = root / 'tools/tests/focus-filters/build_extension.py'
    spec = importlib.util.spec_from_file_location('focus_extension_builder', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def write_plist(path, contents):
    path.write_bytes(plistlib.dumps(contents))
    return str(path)


def add_object(objects, suffix, contents):
    key = 'F0C05100000000000000' + suffix
    if key in objects:
        raise ValueError(f'Duplicate fixture object: {key}')
    objects[key] = contents
    return key


def add_configuration(objects, suffix, settings, base_configuration=None):
    configuration = add_object(objects, suffix + '1', {
        'isa': 'XCBuildConfiguration', 'name': 'Debug', 'buildSettings': settings,
    })
    if base_configuration is not None:
        objects[configuration]['baseConfigurationReference'] = base_configuration
    return add_object(objects, suffix + '2', {
        'isa': 'XCConfigurationList', 'buildConfigurations': [configuration],
        'defaultConfigurationIsVisible': '0', 'defaultConfigurationName': 'Debug',
    })


def add_source_phase(objects, suffix, path):
    source = add_object(objects, suffix + '1', {
        'isa': 'PBXFileReference', 'lastKnownFileType': 'sourcecode.swift',
        'path': str(path), 'sourceTree': '<absolute>',
    })
    build_file = add_object(objects, suffix + '2', {'isa': 'PBXBuildFile', 'fileRef': source})
    return add_object(objects, suffix + '3', {
        'isa': 'PBXSourcesBuildPhase', 'buildActionMask': '2147483647',
        'files': [build_file], 'runOnlyForDeploymentPostprocessing': '0',
    })


def add_dependency(objects, suffix, target):
    return add_object(objects, suffix, {'isa': 'PBXTargetDependency', 'target': target})


def signed_settings(signing, identifier, name, info):
    return {
        'PRODUCT_BUNDLE_IDENTIFIER': identifier, 'PRODUCT_NAME': name,
        'INFOPLIST_FILE': info, **signing.settings,
        'MACOSX_DEPLOYMENT_TARGET': '13.0', 'SDKROOT': 'macosx',
        'SWIFT_VERSION': '5.0', 'ONLY_ACTIVE_ARCH': 'YES',
        'GENERATE_INFOPLIST_FILE': 'NO', 'ENABLE_HARDENED_RUNTIME': 'NO',
    }


def configure_extension(objects, target, output, signing):
    entitlements = write_plist(output / 'Extension.entitlements', {
        'com.apple.security.app-sandbox': True,
        'com.apple.security.application-groups': [signing.group],
    })
    for key in objects[target['buildConfigurationList']]['buildConfigurations']:
        settings = objects[key]['buildSettings']
        settings.update({
            'PRODUCT_BUNDLE_IDENTIFIER': signing.host_id + '.FocusIntents',
            'FOCUS_APP_GROUP': signing.group, 'CODE_SIGN_ENTITLEMENTS': entitlements,
            **signing.settings,
        })


def add_host(objects, extension_id, extension, fixtures, output, signing, build_number):
    info = write_plist(output / 'Host-Info.plist', {
        'CFBundleIdentifier': signing.host_id, 'CFBundleExecutable': HOST_NAME,
        'CFBundleName': HOST_NAME, 'CFBundleDisplayName': HOST_NAME,
        'CFBundleVersion': build_number, 'CFBundleShortVersionString': '$(MARKETING_VERSION)',
        'CFBundlePackageType': 'APPL', 'NSPrincipalClass': 'NSApplication',
        'LSMinimumSystemVersion': '13.0', 'NSHighResolutionCapable': True,
        'FocusAppGroup': signing.group, 'SOURCE': 'DEBUG',
    })
    entitlements = write_plist(output / 'Host.entitlements', {'com.apple.security.application-groups': [signing.group]})
    settings = signed_settings(signing, signing.host_id, HOST_NAME, info)
    settings.update({'CODE_SIGN_ENTITLEMENTS': entitlements, 'PRODUCT_MODULE_NAME': 'FocusSettingsHost'})
    debug = next(objects[key] for key in objects[extension['buildConfigurationList']]['buildConfigurations']
                 if objects[key]['name'] == 'Debug')
    configurations = add_configuration(objects, '101', settings, debug['baseConfigurationReference'])
    sources = add_source_phase(objects, '102', fixtures / 'Host.swift')
    frameworks = []
    for index, dependency in enumerate(extension['packageProductDependencies']):
        frameworks.append(add_object(objects, f'103{index}', {'isa': 'PBXBuildFile', 'productRef': dependency}))
    framework_phase = add_object(objects, '1040', {
        'isa': 'PBXFrameworksBuildPhase', 'buildActionMask': '2147483647',
        'files': frameworks, 'runOnlyForDeploymentPostprocessing': '0',
    })
    embedded = add_object(objects, '1050', {
        'isa': 'PBXBuildFile', 'fileRef': extension['productReference'],
        'settings': {'ATTRIBUTES': ['CodeSignOnCopy', 'RemoveHeadersOnCopy']},
    })
    embedding = add_object(objects, '1060', {
        'isa': 'PBXCopyFilesBuildPhase', 'buildActionMask': '2147483647',
        'dstPath': '$(EXTENSIONS_FOLDER_PATH)', 'dstSubfolderSpec': '16',
        'name': 'Embed Focus Extension', 'files': [embedded], 'runOnlyForDeploymentPostprocessing': '0',
    })
    product = add_object(objects, '1070', {
        'isa': 'PBXFileReference', 'explicitFileType': 'wrapper.application',
        'path': HOST_NAME + '.app', 'sourceTree': 'BUILT_PRODUCTS_DIR',
    })
    dependency = add_dependency(objects, '1080', extension_id)
    return add_object(objects, '1090', {
        'isa': 'PBXNativeTarget', 'name': 'FocusSettingsHost', 'productName': HOST_NAME,
        'productType': 'com.apple.product-type.application', 'productReference': product,
        'buildConfigurationList': configurations, 'buildPhases': [sources, framework_phase, embedding],
        'buildRules': [], 'dependencies': [dependency],
        'packageProductDependencies': extension['packageProductDependencies'],
    })


def add_ui_tests(objects, host_id, fixtures, output, signing):
    identifier = signing.host_id + '.UITests'
    info = write_plist(output / 'Tests-Info.plist', {
        'CFBundleIdentifier': identifier,
        'CFBundleExecutable': 'FocusSystemSettingsTests', 'CFBundleName': 'FocusSystemSettingsTests',
        'CFBundleVersion': '1', 'CFBundlePackageType': 'BNDL',
    })
    settings = signed_settings(signing, identifier, 'FocusSystemSettingsTests', info)
    settings.update({
        'TEST_TARGET_NAME': 'FocusSettingsHost', 'ENABLE_APP_SANDBOX': 'NO',
        'LD_RUNPATH_SEARCH_PATHS': ['$(inherited)', '@executable_path/../Frameworks', '@loader_path/../Frameworks'],
    })
    configurations = add_configuration(objects, '201', settings)
    sources = add_source_phase(objects, '202', fixtures / 'SystemSettingsTests.swift')
    product = add_object(objects, '2030', {
        'isa': 'PBXFileReference', 'explicitFileType': 'wrapper.cfbundle',
        'path': 'FocusSystemSettingsTests.xctest', 'sourceTree': 'BUILT_PRODUCTS_DIR',
    })
    dependency = add_dependency(objects, '2040', host_id)
    return add_object(objects, '2050', {
        'isa': 'PBXNativeTarget', 'name': 'FocusSystemSettingsTests', 'productName': 'FocusSystemSettingsTests',
        'productType': 'com.apple.product-type.bundle.ui-testing', 'productReference': product,
        'buildConfigurationList': configurations, 'buildPhases': [sources], 'buildRules': [],
        'dependencies': [dependency],
    })


def buildable(parent, target_id, name, product):
    return XML.SubElement(parent, 'BuildableReference', {
        'BuildableIdentifier': 'primary', 'BlueprintIdentifier': target_id,
        'BuildableName': product, 'BlueprintName': name,
        'ReferencedContainer': 'container:FocusSystemSettings.xcodeproj',
    })


def write_scheme(project, host_id, tests_id):
    scheme = XML.Element('Scheme', {'LastUpgradeVersion': '1600', 'version': '1.3'})
    build = XML.SubElement(scheme, 'BuildAction', {'parallelizeBuildables': 'YES', 'buildImplicitDependencies': 'YES'})
    entries = XML.SubElement(build, 'BuildActionEntries')
    targets = [(host_id, 'FocusSettingsHost', HOST_NAME + '.app')]
    if tests_id:
        targets.append((tests_id, 'FocusSystemSettingsTests', 'FocusSystemSettingsTests.xctest'))
    for identifier, name, product in targets:
        entry = XML.SubElement(entries, 'BuildActionEntry', {
            'buildForTesting': 'YES', 'buildForRunning': 'NO' if tests_id else 'YES', 'buildForProfiling': 'NO',
            'buildForArchiving': 'NO', 'buildForAnalyzing': 'YES',
        })
        buildable(entry, identifier, name, product)
    if tests_id:
        add_test_action(scheme, tests_id)
    path = project / 'xcshareddata/xcschemes' / (SCHEME + '.xcscheme')
    path.parent.mkdir(parents=True, exist_ok=True)
    XML.indent(scheme)
    XML.ElementTree(scheme).write(path, encoding='utf-8', xml_declaration=True)


def add_test_action(scheme, tests_id):
    test = XML.SubElement(scheme, 'TestAction', {
        'buildConfiguration': 'Debug', 'selectedDebuggerIdentifier': 'Xcode.DebuggerFoundation.Debugger.LLDB',
        'selectedLauncherIdentifier': 'Xcode.IDEFoundation.Launcher.LLDB', 'shouldUseLaunchSchemeArgsEnv': 'YES',
        'language': 'en', 'region': 'US',
    })
    environment = XML.SubElement(test, 'EnvironmentVariables')
    XML.SubElement(environment, 'EnvironmentVariable', {'key': 'FOCUS_SETTINGS_CI', 'value': '1', 'isEnabled': 'YES'})
    testable = XML.SubElement(XML.SubElement(test, 'Testables'), 'TestableReference', {'skipped': 'NO'})
    buildable(testable, tests_id, 'FocusSystemSettingsTests', 'FocusSystemSettingsTests.xctest')


def create_project(root, output, signing):
    if not (root / 'packages/Loom/Package.swift').is_file():
        raise RuntimeError('Initialize packages/Loom before resolving the PlatformMac package.')
    builder = load_extension_builder(root)
    project = builder.extract_extension_project(builder.read_production_project(root), root)
    objects = project['objects']
    project_object = objects[project['rootObject']]
    extension_id, extension = builder.find_extension_target(objects)
    configure_extension(objects, extension, output, signing)
    fixtures = root / 'tools/tests/focus-system-settings'
    build_number = plistlib.loads((root / 'Telegram-Mac/Info.plist').read_bytes())['CFBundleVersion']
    host_id = add_host(objects, extension_id, extension, fixtures, output, signing, build_number)
    project_object['targets'].append(host_id)
    tests_id = None
    if not signing.team:
        tests_id = add_ui_tests(objects, host_id, fixtures, output, signing)
        project_object['targets'].append(tests_id)
        project_object['attributes']['TargetAttributes'] = {tests_id: {'TestTargetID': host_id}}
    path = output / 'FocusSystemSettings.xcodeproj'
    path.mkdir(exist_ok=True)
    (path / 'project.pbxproj').write_text(builder.openstep(project))
    write_scheme(path, host_id, tests_id)
    return path


def verify_team_signature(product, signing):
    signature = subprocess.run(['codesign', '-d', '--verbose=4', str(product)],
                               check=True, capture_output=True, text=True)
    if f'TeamIdentifier={signing.team}' not in signature.stderr.splitlines():
        raise RuntimeError(f'{product.name} is not signed by team {signing.team}')
    entitlements = plistlib.loads(subprocess.check_output(['codesign', '-d', '--entitlements', '-', '--xml', str(product)]))
    info = plistlib.loads((product / 'Contents/Info.plist').read_bytes())
    if info.get('FocusAppGroup') != signing.group or entitlements.get('com.apple.security.application-groups') != [signing.group]:
        raise RuntimeError(f'{product.name} does not use the isolated fixture group {signing.group}')


def build(project, output, signing):
    log = output / 'build.log'
    with log.open('w') as stream:
        result = subprocess.run([
            'xcodebuild', '-project', str(project), '-scheme', SCHEME, '-configuration', 'Debug',
            '-skipPackagePluginValidation',
            '-destination', 'platform=macOS', '-derivedDataPath', str(output / 'DerivedData'),
            '-packageCachePath', str(output / 'PackageCache'),
            'build' if signing.team else 'build-for-testing',
        ], stdout=stream, stderr=subprocess.STDOUT)
    if result.returncode:
        print('\n'.join(log.read_text().splitlines()[-100:]))
        raise SystemExit(result.returncode)
    products = output / 'DerivedData/Build/Products'
    app = products / 'Debug' / (HOST_NAME + '.app')
    extension = app / 'Contents/Extensions/FocusIntents.appex'
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
    root = Path(__file__).resolve().parents[3]
    builder = load_extension_builder(root)
    builder.validate_bundle_versions(root, app, extension)
    host_info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    extension_info = plistlib.loads((extension / 'Contents/Info.plist').read_bytes())
    for key in ('CFBundleShortVersionString', 'FocusAppGroup', 'SOURCE'):
        if not host_info.get(key) or host_info[key] != extension_info.get(key):
            raise RuntimeError(f'Host and extension must agree on {key}')
    if host_info['FocusAppGroup'] != signing.group or host_info['SOURCE'] != 'DEBUG':
        raise RuntimeError('The test app must use the isolated Debug catalog.')
    builder.validate_intent_metadata(extension)
    builder.validate_localizations(extension)
    manifest = {'project': str(project), 'scheme': SCHEME, 'app': str(app), 'extension': str(extension),
                'bundle_id': signing.host_id, 'app_group': signing.group}
    if signing.team:
        for product in (app, extension):
            verify_team_signature(product, signing)
        manifest['team_id'] = signing.team
    else:
        runs = list(products.glob('*.xctestrun'))
        if len(runs) != 1:
            raise RuntimeError(f'Expected one test run description, found {runs}')
        manifest['xctestrun'] = str(runs[0])
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    print(json.dumps(manifest, indent=2))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--team-id', help='Build only the manual fixture with an existing Apple Development identity')
    parser.add_argument('--bundle-prefix', help='Reverse DNS prefix for the team-signed test app')
    args = parser.parse_args()
    signing = FixtureSigning()
    if args.team_id is not None or args.bundle_prefix is not None:
        if not re.fullmatch(r'[A-Z0-9]{10}', args.team_id or ''):
            parser.error('Provide a 10-character Apple development team ID with --team-id')
        if not re.fullmatch(r'[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+', args.bundle_prefix or ''):
            parser.error('Provide a unique reverse DNS test prefix with --bundle-prefix')
        signing = FixtureSigning(args.team_id, args.bundle_prefix + '.FocusSettingsCI')
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    root = Path(__file__).resolve().parents[3]
    build(create_project(root, output, signing), output, signing)


if __name__ == '__main__':
    main()

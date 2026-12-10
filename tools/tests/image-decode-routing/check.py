import json
from pathlib import Path
import re
import subprocess

root = Path(__file__).resolve().parents[3]
remote_files = [
    'packages/LoomNative/Sources/LoomNative/Graphics/Image.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/MediaFetchStatus.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/PhotoImages.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/VideoImages.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FileImages.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/StickerImages.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/WallpaperImages.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/MapSnapshotImages.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/ImageDrawing.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/TopicIcons.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/MediaImageDecoding.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/ImageCorners.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/WallpaperCache.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchVideoMediaResource.swift',
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/CGImageExtensions.swift',
    'packages/TelegramUtils/Sources/TelegramUtils/StickerImage.swift',
    'packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift',
    'packages/ChatHistoryModel/Sources/ChatHistoryModel/SenderController.swift',
    'packages/TelegramTheme/Sources/TelegramTheme/ThumbUtils.swift',
    'packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderLoomLibrary.swift',
    'TelegramShare/SELottiePlayer.swift',
    'TelegramShare/SESelectController.swift',
    'Telegram-Mac/utils/TransformOutgoingMessageMedia.swift',
]
unsafe = re.compile(r'\b(?:CGImageSourceCreate\w*|convertFromWebP|drawSvgImageNano|drawSvgImage|renderPreparedImage|svgSlotsDataFromSVG|TGGUnzipData)\s*\(|\bNSImage\s*\(\s*(?:data|contentsOf|contentsOfFile)\s*:|\bWebPImageDecoder\s*\(')
for name in remote_files:
    source = re.sub(r'/\*.*?\*/|//[^\n]*', '', (root / name).read_text(), flags=re.S)
    assert unsafe.search(source) is None, name

gif_fetcher = (root / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchVideoMediaResource.swift').read_text()
assert '.mappedIfSafe' not in gif_fetcher
assert 'isolatedImageData(contentsOf: URL(fileURLWithPath: resource.path))' in gif_fetcher

local_import_packages = ['AuthUI', 'AvatarEditorUI', 'ChatUI', 'ChatListUI', 'CommunityUI', 'ComposeUI', 'ImageCanvasUI', 'PassportUI', 'PeerInfoUI', 'PollResultsUI', 'SettingsUI', 'StoriesUI', 'WallpaperUI']
local_import_files = [path for name in local_import_packages for path in (root / 'packages' / name / 'Sources').rglob('*.swift')]
local_import_files += [root / 'Telegram-Mac/packages-integration/hooks' / name for name in ['ChatUIHooksInstall.swift', 'EntertainmentUIHooksInstall.swift']]
local_unsafe = re.compile(r'\bNSImage\s*\(\s*(?:data|contentsOf|contentsOfFile|pasteboard)\s*:|\bCGImageSourceCreateWith(?:URL|Data)\s*\(')
for path in local_import_files:
    source = re.sub(r'/\*.*?\*/|//[^\n]*', '', path.read_text(), flags=re.S)
    assert local_unsafe.search(source) is None, str(path.relative_to(root))

gif_encoder = (root / 'packages/TGGifConverter/Sources/TGGifConverter/TGGifConverter.m').read_text()
assert 'CGImageSource' not in gif_encoder
assert 'GIF_HEADER' not in gif_encoder

for name in ['TelegramShare/SELottiePlayer.swift', 'Telegram-Mac/packages-integration/hooks/LottieRenderHooksInstall.swift']:
    assert 'TLottieBridge' not in (root / name).read_text(), name

bundled_inflation = {
    'packages/TelegramTheme/Sources/TelegramTheme/TelegramPresentationTheme.swift',
}
for directory in ['packages', 'Telegram-Mac', 'TelegramShare']:
    for path in (root / directory).rglob('*.swift'):
        if 'Tests' in path.parts or '.build' in path.parts:
            continue
        source = re.sub(r'/\*.*?\*/|//[^\n]*', '', path.read_text(), flags=re.S)
        if 'BoundedInflate' not in path.parts:
            assert re.search(r'\bBoundedInflate\.(?:gunzip|decompress)\s*\(|\bimport BoundedInflate\b', source) is None, str(path)
        if re.search(r'\bTGGUnzipData\s*\(', source):
            assert str(path.resolve().relative_to(root)) in bundled_inflation, str(path)

project = json.loads(subprocess.check_output(['plutil', '-convert', 'json', '-o', '-', str(root / 'Telegram.xcodeproj/project.pbxproj')]))
objects = project['objects']
targets = {v['name']: v for v in objects.values() if v.get('isa') == 'PBXNativeTarget'}
image = targets['ImageDecodeService']
assert image['productType'] == 'com.apple.product-type.xpc-service'
for name in ['Telegram', 'TelegramShare']:
    target = targets[name]
    embeds = [objects[key] for key in target['buildPhases'] if objects[key]['isa'] == 'PBXCopyFilesBuildPhase' and 'XPCServices' in objects[key].get('dstPath', '')]
    assert len(embeds) == 1, name
    assert embeds[0]['dstPath'] == '$(CONTENTS_FOLDER_PATH)/XPCServices', name
    assert str(embeds[0]['dstSubfolderSpec']) == '16', name
    products = {objects[objects[file]['fileRef']]['path'] for phase in embeds for file in phase['files']}
    assert {'LottieRenderService.xpc', 'ImageDecodeService.xpc'} <= products, (name, products)
    dependencies = {objects[objects[key]['target']]['name'] for key in target.get('dependencies', [])}
    assert {'ImageDecodeService', 'LottieRenderService'} <= dependencies, name
    for dependency in target['dependencies']:
        value = objects[dependency]
        assert objects[value['targetProxy']]['remoteGlobalIDString'] == value['target'], (name, dependency)
    linked = {objects[file]['productRef'] for phase in target['buildPhases'] if objects[phase]['isa'] == 'PBXFrameworksBuildPhase' for file in objects[phase]['files'] if 'productRef' in objects[file]}
    assert linked <= set(target['packageProductDependencies']), (name, linked - set(target['packageProductDependencies']))
for field in ['dependencies', 'packageProductDependencies']:
    assert set(targets['Telegram'][field]).isdisjoint(targets['TelegramShare'][field]), field
for name in ['ImageDecodeService', 'LottieRenderService']:
    for config in objects[targets[name]['buildConfigurationList']]['buildConfigurations']:
        settings = objects[config]['buildSettings']
        assert settings['ENABLE_HARDENED_RUNTIME'] == 'YES', name
        entitlement = json.loads(subprocess.check_output(['plutil', '-convert', 'json', '-o', '-', str(root / settings['CODE_SIGN_ENTITLEMENTS'])]))
        assert entitlement.get('com.apple.security.app-sandbox') is True, name
        assert all(key == 'com.apple.security.app-sandbox' or key.startswith('com.apple.security.hardened-process') for key in entitlement), (name, sorted(entitlement))
        info = json.loads(subprocess.check_output(['plutil', '-convert', 'json', '-o', '-', str(root / settings['INFOPLIST_FILE'])]))
        assert info['CFBundlePackageType'] == 'XPC!', name
        assert info['XPCService'] == {'ProcessType': 'Interactive', 'ServiceType': 'Application'}, name
        assert info['CFBundleIdentifier'] == '$(PRODUCT_BUNDLE_IDENTIFIER)', name
share_info = json.loads(subprocess.check_output(['plutil', '-convert', 'json', '-o', '-', str(root / 'TelegramShare/Info.plist')]))
assert share_info['CFBundlePackageType'] == 'XPC!'
assert share_info['NSExtension']['NSExtensionPointIdentifier'] == 'com.apple.share-services'
share_controller = (root / 'TelegramShare/ShareViewController.swift').read_text()
assert 'ImageDecodeClient.install(bundle: Bundle(for: ShareViewController.self))' in share_controller
assert 'LottieRenderPool.embeddedServiceName(bundle: Bundle(for: ShareViewController.self))' in share_controller
share_player = (root / 'TelegramShare/SELottiePlayer.swift').read_text()
share_input = (root / 'TelegramShare/SESelectController.swift').read_text()
assert 'loadDataRepresentation(forTypeIdentifier: kUTTypeImage as String' in share_input
assert 'loadItem(forTypeIdentifier: kUTTypeImage' not in share_input
assert 'tiffRepresentation' not in share_input
assert 'fallback.contents = theme.icons.chatEntertainmentSticker' in share_player
assert 'Sticker renderer unavailable; keeping placeholder' in share_player
configurations = objects[image['buildConfigurationList']]['buildConfigurations']
for key in configurations:
    config = objects[key]
    settings = config['buildSettings']
    if config['name'] == 'Release':
        assert settings['SWIFT_OPTIMIZATION_LEVEL'] == '-O'
        assert settings['DEAD_CODE_STRIPPING'] == 'YES'
        assert settings['STRIP_STYLE'] == 'all'
share_products = {objects[key]['productName'] for key in targets['TelegramShare']['packageProductDependencies']}
assert {'SharedCore', 'LottieRenderXPC'} <= share_products
app_products = {objects[key]['productName'] for key in targets['Telegram']['packageProductDependencies']}
assert 'ImageDecodeXPC' not in share_products | app_products
assert '.product(name: "ImageDecodeXPC", package: "ImageDecodeXPC")' in (root / 'packages/SharedCore/Package.swift').read_text()
assert 'BoundedInflate' not in share_products
assert 'TLottie' not in share_products
print(f'PASS: {len(remote_files)} critical host routes plus {len(local_import_files)} local-import source files, both XPC embeddings, unique target dependencies/products, share service plists/fallback, hardened runtime and sandbox-only entitlements, Release settings, share client products')

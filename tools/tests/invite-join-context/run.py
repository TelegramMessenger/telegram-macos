from pathlib import Path
import json
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
base = root / 'packages/InviteLinksUI/Sources/InviteLinksUI'
preview = (base / 'JoinLinkPreviewLoomLibrary.swift').read_text()
request = (base / 'InviteJoinLoomLibrary.swift').read_text()
action = (base / 'InviteJoinAction.swift').read_text()
context = (root / 'packages/AppAnalytics/Sources/AppAnalytics/AnalyticsContext.swift').read_text()
feature = (root / 'packages/FeatureNavigation/Sources/FeatureNavigation/FeatureNavigationHooks.swift').read_text()
install = (root / 'Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift').read_text()
recovery_install = (root / 'packages/InactiveChannelsUI/Sources/InactiveChannelsUI/InactiveChannelsAppActions.swift').read_text()
fixture = Path(__file__).with_name('InviteTests.swift').read_text()
def section(source, begin, end):
    start = source.index(begin)
    return source[start:source.index(end, start)].replace('public ', '')
fixture = fixture.replace('__ACTION__', action[action.index('final class InviteJoinAction'):])
fixture = fixture.replace('__PREVIEW__', preview[preview.index('private final class JoinLinkPreviewSubmission'):].replace('private final class', 'final class', 1))
fixture = fixture.replace('__REQUEST__', request[request.index('func requestInviteJoin('):])
fixture = fixture.replace('__REQUEST_PRESENTATION__', section(request, '    static func withPresentation', '    static func state').replace('static func', 'func', 1))
fixture = fixture.replace('__PREVIEW_SCREEN_PATH__', json.dumps(str(base / 'Loom/invite.joinPreview.loom')))
fixture = fixture.replace('__REQUEST_SCREEN_PATH__', json.dumps(str(base / 'Loom/invite.requestJoin.loom')))
fixture = fixture.replace('__SIGNAL__', section(context, '    public func preservingPresentation<', '\n}\n\npublic final class AnalyticsPresentation'))
fixture = fixture.replace('__JOIN_HOOK__', section(feature, '    public static func openJoinChatBotWebViewObserved', '\n}\n\npublic struct FeatureNavigationHooks'))
fixture = fixture.replace('__RECOVERY_HOOK__', section(feature, '    public static func showInactiveChannelsObserved', '    public static func openStoryStatsObserved'))
fixture = fixture.replace('__JOIN_INSTALL__', section(install, '    AppActions.register(.featureOpenJoinChatBotWebView)', '    AppActions.register(.featureMakeGroupCallAvatarMenuItem)'))
fixture = fixture.replace('__RECOVERY_INSTALL__', section(recovery_install, '        AppActions.register(.featureShowInactiveChannels)', '\n    }\n}'))
with tempfile.TemporaryDirectory(prefix='invite-join-context-') as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    loom = json.dumps(str(root / 'packages/Loom'))
    loom_telegram = json.dumps(str(root / 'packages/LoomTelegram'))
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "InviteContext", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ''' + dependency + '''), .package(path: ''' + loom + '''), .package(path: ''' + loom_telegram + ''')], targets: [.testTarget(name: "InviteContextTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomTelegram", package: "LoomTelegram")], path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/InviteTests.swift').write_text(fixture)
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4']).returncode)

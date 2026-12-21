import argparse
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[2]
FORK = ROOT / "submodules/Sparkle"


def declaration(source, pattern):
    lines = source.splitlines()
    starts = [i for i, line in enumerate(lines) if re.match(pattern, line)]
    if len(starts) != 1:
        raise ValueError(f"Expected one declaration: {pattern}")
    start = starts[0]
    depth = 0
    opened = False
    for index in range(start, len(lines)):
        line = re.sub(r'"(\\.|[^"\\])*"', '""', lines[index])
        depth += line.count("{") - line.count("}")
        opened |= "{" in line
        if opened and depth == 0:
            return "\n".join(lines[start:index + 1])
    raise ValueError("Unterminated declaration: " + pattern)


def patch(source, old, new, count=1, origin="Sparkle source"):
    found = source.count(old)
    if found == 0 or (count is not None and found != count):
        expected = "at least one" if count is None else str(count)
        raise ValueError(f"{origin} changed: expected {expected} of {old!r}, found {found}")
    return source.replace(old, new)


def patch_pattern(source, pattern, replacement, count, origin="Sparkle source"):
    patched, found = re.subn(pattern, replacement, source)
    if found != count:
        raise ValueError(f"{origin} changed: expected {count} matches of {pattern!r}, found {found}")
    return patched


def write_if_changed(path, content):
    if path.exists() and path.read_text() == content:
        return
    path.write_text(content)


def prepare(output):
    output.mkdir(parents=True, exist_ok=True)
    session_header = '#import "' + str(ROOT / "buildbox/sparkle2/Sessions.h") + '"\n'
    extraction_header = '#import "' + str(ROOT / "buildbox/sparkle2/Extraction.h") + '"\n'
    agent_header = '#import "' + str(ROOT / "buildbox/sparkle2/LocalInstallerAgent.h") + '"\n'

    installer = (FORK / "Autoupdate/AppInstaller.m").read_text()
    installer = session_header + extraction_header + agent_header + installer
    installer = patch(installer, '[bundleIdentifier isEqualToString:self->_hostBundleIdentifier]', '[bundleIdentifier isEqualToString:TGOriginalBundleIdentifier(self->_hostBundleIdentifier)]')
    installer = patch(installer, '    BOOL _targetTerminated;', '    BOOL _targetTerminated;\n    BOOL _telegramInstallRequested;')
    installer = patch(installer, '            self->_shouldRelaunch = (BOOL)relaunch;', '            self->_shouldRelaunch = (BOOL)relaunch;\n            self->_telegramInstallRequested = YES;\n            TGInstallationRelaunches = relaunch;\n            if (self->_targetTerminated && self->_performedStage1Installation) {\n                [self finishInstallationAfterHostTermination];\n                return;\n            }')
    installer = patch(installer, 'strongSelf->_activeConnection != nil && !strongSelf->_willCompleteInstallation', 'strongSelf->_activeConnection != nil && !strongSelf->_telegramInstallRequested')
    installer = patch(installer, '    assert(self->_targetTerminated);', '    assert(self->_targetTerminated);\n    if (!_telegramInstallRequested) { return; }')
    installer = patch(installer, '    id<SUUnarchiverProtocol> unarchiver = [SUUnarchiver unarchiverForPath:archivePath extractionDirectory:_extractionDirectory updatingHostBundlePath:_host.bundlePath decryptionPassword:_decryptionPassword expectingInstallationType:_installationType];', '''    TGUpdateUnarchiver *unarchiver = [TGUpdateUnarchiver new];
    unarchiver.archive = archivePath;
    unarchiver.destination = _extractionDirectory;
    unarchiver.host = _host.bundlePath;
    unarchiver.signature = _signatures.ed25519SignatureStatus == SUSigningInputStatusPresent ? [[NSData dataWithBytes:_signatures.ed25519Signature length:64] base64EncodedStringWithOptions:0] : @"";''')
    installer = patch(installer, '@implementation AppInstaller', (ROOT / "buildbox/sparkle2/Unarchiver.m.inc").read_text() + '\n@implementation AppInstaller')
    write_if_changed(output.joinpath("AppInstaller.m"), installer)

    plain = (FORK / "Autoupdate/SUPlainInstaller.m").read_text()
    plain = extraction_header + agent_header + plain
    plain = patch(plain, "@implementation SUPlainInstaller", "extern BOOL TGUseExternalInstallerAgent;\n\n@implementation SUPlainInstaller")
    plain = patch(plain, "    return [self startInstallationToURL:", '''    while (YES) {
        NSString *failure = [TelegramUpdateExtraction verifyApp:_bundlePath host:_host.bundlePath];
        if (failure != nil) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUSignatureError userInfo:@{NSLocalizedDescriptionKey: failure}];
            }
            return NO;
        }
        if (TGUseExternalInstallerAgent || ![TGLocalInstallerAgent isApplicationReopenedAtBundlePath:_host.bundlePath]) { break; }
        if (!TGInstallationRelaunches || ![TGLocalInstallerAgent quitReopenedApplicationAtBundlePath:_host.bundlePath timeout:30]) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUInstallationError userInfo:@{NSLocalizedDescriptionKey: @"The application was opened again before it could be replaced"}];
            }
            return NO;
        }
    }
    return [self startInstallationToURL:''')
    write_if_changed(output.joinpath("SUPlainInstaller.m"), plain)

    for name, owner, direct, indirect in (("SPUUpdater", "self", 1, 3), ("SPUInstallerDriver", "_updater", 0, 2)):
        text = (FORK / "Sparkle" / (name + ".m")).read_text()
        if direct:
            text = patch(text, "self->_host.bundle.bundleIdentifier", "TGInstallationIdentifier(self, self->_host.bundle.bundleIdentifier)", count=direct)
        text = patch_pattern(text, r"(?<!self->)_host\.bundle\.bundleIdentifier", "TGInstallationIdentifier(" + owner + ", _host.bundle.bundleIdentifier)", indirect)
        if name == "SPUInstallerDriver":
            method = '- (void)installWithToolAndRelaunch:(BOOL)relaunch displayingUserInterface:(BOOL)showUI\n{'
            text = patch(text, method, method + '\n    showUI = NO;')
            text = patch(text, "    [installerLauncher launchInstallerWithHostBundlePath:", "    TGSetInstallationIdentifier(installerLauncher, hostBundleIdentifier);\n    [installerLauncher launchInstallerWithHostBundlePath:")
            text = patch(text, "    _relaunch = relaunch;", "    relaunch = TGInstallationRelaunch(_updater, relaunch);\n    _relaunch = relaunch;")
            text = patch(text, "installerDidFinishPreparationAndWillInstallImmediately:hasTargetTerminated", "installerDidFinishPreparationAndWillInstallImmediately:NO")
        write_if_changed(output.joinpath(name + ".m"), session_header + text)

    launcher = (FORK / "InstallerLauncher/SUInstallerLauncher.m").read_text()
    launcher = patch(launcher, "hostBundle.bundleIdentifier", "TGInstallationIdentifier(self, hostBundle.bundleIdentifier)", count=3)
    launcher = patch(launcher, "@[executablePath, hostBundlePath, @(inSystemDomainForInstaller).stringValue]", "@[executablePath, hostBundlePath, @(inSystemDomainForInstaller).stringValue, hostBundleIdentifier]")
    launcher = patch(launcher, "@[installerPath, hostBundleIdentifier, homeDirectory, userName, @(restrictHostBundleToContainingBundle).stringValue]", "@[installerPath, hostBundleIdentifier, homeDirectory, userName, @(restrictHostBundleToContainingBundle).stringValue, @(systemDomain || rootUser).stringValue]")
    submission = "        SUInstallerLauncherStatus installerStatus = [self submitInstallerAtPath:installerPath withHostBundle:hostBundle iconBundlePath:mainBundle.bundlePath updaterIdentifier:updaterIdentifier userName:userName homeDirectory:homeDirectory mainBundleName:mainBundleName inSystemDomain:inSystemDomain rootUser:rootUser restrictHostBundleToContainingBundle:self->_restrictHostBundleToContainingBundle];"
    launcher = patch(launcher, submission, '''        if (!(inSystemDomain || rootUser)) {
            SUInstallerLauncherStatus status = [self submitInstallerAtPath:installerPath withHostBundle:hostBundle iconBundlePath:mainBundle.bundlePath updaterIdentifier:updaterIdentifier userName:userName homeDirectory:homeDirectory mainBundleName:mainBundleName inSystemDomain:NO rootUser:NO restrictHostBundleToContainingBundle:self->_restrictHostBundleToContainingBundle];
            completionHandler(status, NO);
            return;
        }
''' + submission)
    wrapper = (ROOT / "buildbox/sparkle2/Launcher.m").read_text()
    wrapper = patch(wrapper, '#import "../../submodules/Sparkle/InstallerLauncher/SUInstallerLauncher.m"', launcher, origin="Launcher.m")
    write_if_changed(output.joinpath("SUInstallerLauncher.m"), session_header + wrapper)

    main = (FORK / "Autoupdate/main.m").read_text()
    main = patch(main, "int main(", "extern BOOL TGUseExternalInstallerAgent;\n\nint main(")
    main = patch(main, "args.count != 5", "args.count != 6")
    main = patch(main, "        NSString *hostBundleIdentifier = args[1];", "        TGUseExternalInstallerAgent = [args[5] boolValue];\n        if (!TGUseExternalInstallerAgent && geteuid() == 0) { return EXIT_FAILURE; }\n        NSString *hostBundleIdentifier = args[1];")
    write_if_changed(output.joinpath("AutoupdateMain.m"), main)

    connection = (FORK / "Autoupdate/AgentConnection.m").read_text()
    connection = agent_header + 'BOOL TGUseExternalInstallerAgent = YES;\n' + connection
    connection = patch(connection, "    if (self != nil) {", '''    if (self != nil && !TGUseExternalInstallerAgent) {
        _delegate = delegate;
        __weak AgentConnection *weakSelf = self;
        _agent = [[TGLocalInstallerAgent alloc] initWithFailure:^(NSError *error) {
            AgentConnection *owner = weakSelf;
            if (owner == nil) { return; }
            owner->_invalidationError = error;
            [owner->_delegate agentConnectionDidInvalidate];
        }];
        return self;
    }
    if (self != nil) {''')
    connection = patch(connection, "    [_xpcListener resume];", "    if (!TGUseExternalInstallerAgent) {\n        _connected = YES;\n        [_delegate agentConnectionDidInitiate];\n        return;\n    }\n    [_xpcListener resume];")
    connection = patch(connection, "    _delegate = nil;", "    _delegate = nil;\n    if (!TGUseExternalInstallerAgent) {\n        [(TGLocalInstallerAgent *)_agent invalidate];\n        _agent = nil;\n        return;\n    }")
    write_if_changed(output.joinpath("AgentConnection.m"), connection)

    progress = (FORK / "Sparkle/InstallerProgress/InstallerProgressAppController.m").read_text()
    progress = patch(progress, "arguments.count != 3", "arguments.count != 4")
    progress = patch(progress, "NSString *hostBundleIdentifier = hostBundle.bundleIdentifier;", "NSString *hostBundleIdentifier = arguments[3];")
    progress = patch(progress, declaration(progress, r"^- \(void\)showProgress$"), '- (void)showProgress\n{\n}')
    write_if_changed(output.joinpath("InstallerProgressAppController.m"), progress)
    write_if_changed(output.joinpath("InstallerAgentMain.m"), (ROOT / "buildbox/sparkle2/InstallerAgentMain.m").read_text())

    download = (FORK / "Sparkle/SPUDownloadDriver.m").read_text()
    download = patch(download, '[NSString stringWithFormat:@"%@ %@", [_host name], [_updateItem versionString]]', '_updateItem.fileURL.lastPathComponent')
    write_if_changed(output.joinpath("SPUDownloadDriver.m"), download)
    downloader = (FORK / "Downloader/SPUDownloader.m").read_text()
    downloader = patch(downloader, "_sessionTask.response.suggestedFilename", "_desiredFilename.lastPathComponent")
    write_if_changed(output.joinpath("SPUDownloader.m"), downloader)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    prepare(parser.parse_args().output)

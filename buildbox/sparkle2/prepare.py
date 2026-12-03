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


def write_if_changed(path, content):
    if path.exists() and path.read_text() == content:
        return
    path.write_text(content)


def prepare(output):
    output.mkdir(parents=True, exist_ok=True)
    source = (ROOT / "Telegram-Mac/updater/AppUpdateViewController.swift").read_text()
    archive = declaration(source, r"^enum UpdateArchive \{")
    archive = archive.replace("SUAppcastItem", "TelegramArchiveItem").replace("Bundle.main.bundleURL", "installationHost.bundleURL")
    feed = declaration(source, r"^enum SignedUpdateFeed \{")
    host = declaration(source, r"^final class UpdateHost ")
    hash_method = declaration(source, r"^    static func codeDirectoryHash\(")
    architecture = 'enum UpdateArchitecture {\n    static let baseCodeDirectoryHashKey = "telegramBaseCDHash"\n' + hash_method + '\n}'
    write_if_changed(output.joinpath("TelegramExtraction.swift"), (ROOT / "buildbox/sparkle2/Extraction.swift.inc").read_text() + "\n" + "\n\n".join([host, feed, architecture, archive]))
    installer = (FORK / "Autoupdate/AppInstaller.m").read_text()
    needle = '    id<SUUnarchiverProtocol> unarchiver = [SUUnarchiver unarchiverForPath:archivePath extractionDirectory:_extractionDirectory updatingHostBundlePath:_host.bundlePath decryptionPassword:_decryptionPassword expectingInstallationType:_installationType];'
    if installer.count(needle) != 1:
        raise ValueError("Sparkle installer extraction entry point changed")
    session_header = '#import "' + str(ROOT / "buildbox/sparkle2/Sessions.h") + '"\n'
    installer = session_header + installer
    installer = installer.replace('[bundleIdentifier isEqualToString:self->_hostBundleIdentifier]', '[bundleIdentifier isEqualToString:TGOriginalBundleIdentifier(self->_hostBundleIdentifier)]')
    installer = installer.replace('    BOOL _targetTerminated;', '    BOOL _targetTerminated;\n    BOOL _telegramInstallRequested;')
    installer = installer.replace('            self->_shouldRelaunch = (BOOL)relaunch;', '            self->_shouldRelaunch = (BOOL)relaunch;\n            self->_telegramInstallRequested = YES;\n            if (self->_targetTerminated && self->_performedStage1Installation) {\n                [self finishInstallationAfterHostTermination];\n                return;\n            }')
    installer = installer.replace('strongSelf->_activeConnection != nil && !strongSelf->_willCompleteInstallation', 'strongSelf->_activeConnection != nil && !strongSelf->_telegramInstallRequested')
    installer = installer.replace('    assert(self->_targetTerminated);', '    assert(self->_targetTerminated);\n    if (!_telegramInstallRequested) { return; }')
    installer = installer.replace(needle, '''    TGUpdateUnarchiver *unarchiver = [TGUpdateUnarchiver new];
    unarchiver.archive = archivePath;
    unarchiver.destination = _extractionDirectory;
    unarchiver.host = _host.bundlePath;
    unarchiver.signature = _signatures.ed25519SignatureStatus == SUSigningInputStatusPresent ? [[NSData dataWithBytes:_signatures.ed25519Signature length:64] base64EncodedStringWithOptions:0] : @"";''')
    marker = '@implementation AppInstaller'
    installer = installer.replace(marker, (ROOT / "buildbox/sparkle2/Unarchiver.m.inc").read_text() + '\n' + marker)
    write_if_changed(output.joinpath("AppInstaller.m"), installer)
    plain = (FORK / "Autoupdate/SUPlainInstaller.m").read_text()
    plain = plain.replace("@implementation SUPlainInstaller", "extern char *TGVerifyUpdate(const char *, const char *);\n\n@implementation SUPlainInstaller")
    marker = "    return [self startInstallationToURL:"
    if plain.count(marker) != 1:
        raise ValueError("Sparkle final installation entry point changed")
    plain = plain.replace(marker, '''    char *failure = TGVerifyUpdate(_bundlePath.fileSystemRepresentation, _host.bundlePath.fileSystemRepresentation);
    if (failure != NULL) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUSignatureError userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithUTF8String:failure]}];
        }
        free(failure);
        return NO;
    }
''' + marker)
    write_if_changed(output.joinpath("SUPlainInstaller.m"), plain)
    for name in ("SPUUpdater", "SPUInstallerDriver"):
        text = (FORK / "Sparkle" / (name + ".m")).read_text()
        owner = "self" if name == "SPUUpdater" else "_updater"
        text = text.replace("self->_host.bundle.bundleIdentifier", "TGInstallationIdentifier(self, self->_host.bundle.bundleIdentifier)")
        text = re.sub(r"(?<!self->)_host\.bundle\.bundleIdentifier", "TGInstallationIdentifier(" + owner + ", _host.bundle.bundleIdentifier)", text)
        if name == "SPUInstallerDriver":
            method = '- (void)installWithToolAndRelaunch:(BOOL)relaunch displayingUserInterface:(BOOL)showUI\n{'
            if text.count(method) != 1:
                raise ValueError("Sparkle installation UI entry point changed")
            text = text.replace(method, method + '\n    showUI = NO;')
            text = text.replace("    [installerLauncher launchInstallerWithHostBundlePath:", "    TGSetInstallationIdentifier(installerLauncher, hostBundleIdentifier);\n    [installerLauncher launchInstallerWithHostBundlePath:")
            text = text.replace("    _relaunch = relaunch;", "    relaunch = TGInstallationRelaunch(_updater, relaunch);\n    _relaunch = relaunch;")
            text = text.replace("installerDidFinishPreparationAndWillInstallImmediately:hasTargetTerminated", "installerDidFinishPreparationAndWillInstallImmediately:NO")
        write_if_changed(output.joinpath(name + ".m"), session_header + text)
    launcher = (FORK / "InstallerLauncher/SUInstallerLauncher.m").read_text()
    launcher = launcher.replace("hostBundle.bundleIdentifier", "TGInstallationIdentifier(self, hostBundle.bundleIdentifier)")
    launcher = launcher.replace("@(copiedApplication).stringValue];", "@(copiedApplication).stringValue, hostBundleIdentifier];")
    launcher = launcher.replace("@[installerPath, hostBundleIdentifier, homeDirectory, userName]", "@[installerPath, hostBundleIdentifier, homeDirectory, userName, @(systemDomain || rootUser).stringValue]")
    launcher = launcher.replace('        BOOL copyProgressTool = !rootUser;', '''        if (!(inSystemDomain || rootUser)) {
            SUInstallerLauncherStatus status = [self submitInstallerAtPath:installerPath withHostBundle:hostBundle iconBundlePath:mainBundle.bundlePath updaterIdentifier:updaterIdentifier userName:userName homeDirectory:homeDirectory mainBundleName:mainBundleName inSystemDomain:NO rootUser:NO];
            completionHandler(status, NO);
            return;
        }
        BOOL copyProgressTool = !rootUser;''')

    wrapper = (ROOT / "buildbox/sparkle2/Launcher.m").read_text()
    wrapper = wrapper.replace('#import "../../submodules/Sparkle/InstallerLauncher/SUInstallerLauncher.m"', launcher)
    write_if_changed(output.joinpath("SUInstallerLauncher.m"), session_header + wrapper)
    main = (FORK / "Autoupdate/main.m").read_text()
    main = main.replace("int main(", "extern BOOL TGUseExternalInstallerAgent;\n\nint main(")
    main = main.replace("args.count != 4", "args.count != 5")
    main = main.replace("        NSString *hostBundleIdentifier = args[1];", "        TGUseExternalInstallerAgent = [args[4] boolValue];\n        if (!TGUseExternalInstallerAgent && geteuid() == 0) { return EXIT_FAILURE; }\n        NSString *hostBundleIdentifier = args[1];")
    write_if_changed(output.joinpath("AutoupdateMain.m"), main)
    connection = (FORK / "Autoupdate/AgentConnection.m").read_text()
    connection = '#import "' + str(ROOT / "buildbox/sparkle2/LocalInstallerAgent.h") + '"\nBOOL TGUseExternalInstallerAgent = YES;\n' + connection
    connection = connection.replace("    if (self != nil) {", '''    if (self != nil && !TGUseExternalInstallerAgent) {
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
    if (self != nil) {''', 1)
    connection = connection.replace("    [_xpcListener resume];", "    if (!TGUseExternalInstallerAgent) {\n        _connected = YES;\n        [_delegate agentConnectionDidInitiate];\n        return;\n    }\n    [_xpcListener resume];")
    connection = connection.replace("    _delegate = nil;", "    _delegate = nil;\n    if (!TGUseExternalInstallerAgent) {\n        [(TGLocalInstallerAgent *)_agent invalidate];\n        _agent = nil;\n        return;\n    }")
    write_if_changed(output.joinpath("AgentConnection.m"), connection)

    progress = (FORK / "Sparkle/InstallerProgress/InstallerProgressAppController.m").read_text()
    progress = progress.replace("arguments.count != 4", "arguments.count != 5")
    progress = progress.replace("NSString *hostBundleIdentifier = hostBundle.bundleIdentifier;", "NSString *hostBundleIdentifier = arguments[4];")
    progress = progress.replace(declaration(progress, r"^- \(void\)showProgress$"), '- (void)showProgress\n{\n}')
    write_if_changed(output.joinpath("InstallerProgressAppController.m"), progress)
    write_if_changed(output.joinpath("InstallerAgentMain.m"), (ROOT / "buildbox/sparkle2/InstallerAgentMain.m").read_text())
    download = (FORK / "Sparkle/SPUDownloadDriver.m").read_text()
    download = download.replace('[NSString stringWithFormat:@"%@ %@", [_host name], [_updateItem versionString]]', '_updateItem.fileURL.lastPathComponent')
    write_if_changed(output.joinpath("SPUDownloadDriver.m"), download)
    downloader = (FORK / "Downloader/SPUDownloader.m").read_text()
    downloader = downloader.replace("_sessionTask.response.suggestedFilename", "_desiredFilename.lastPathComponent")
    write_if_changed(output.joinpath("SPUDownloader.m"), downloader)




if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    prepare(parser.parse_args().output)

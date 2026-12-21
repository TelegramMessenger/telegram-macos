from pathlib import Path
import plistlib
import subprocess

ROOT = Path(__file__).resolve().parents[2]


def make_project():
    path = ROOT / "submodules/Sparkle/Sparkle.xcodeproj/project.pbxproj"
    project = plistlib.loads(subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", str(path)]))
    objects = project["objects"]
    project_object = objects[project["rootObject"]]
    project_object["projectDirPath"] = "../../submodules/Sparkle"
    removed = {key for key, value in objects.items() if value.get("isa") in ("XCRemoteSwiftPackageReference", "XCLocalSwiftPackageReference", "XCSwiftPackageProductDependency") or value.get("productRef")}
    for key in removed:
        del objects[key]
    for value in objects.values():
        for field in ("packageReferences", "packageProductDependencies", "files"):
            if field in value:
                value[field] = [key for key in value[field] if key not in removed]
    targets = {value.get("name"): value for value in objects.values() if value.get("isa") == "PBXNativeTarget"}
    installer = targets["Autoupdate"]
    targets["Sparkle"]["buildPhases"] = [key for key in targets["Sparkle"]["buildPhases"] if "Set Git Version Info" not in objects[key].get("name", "")]
    targets["Sparkle"]["buildPhases"] = [key for key in targets["Sparkle"]["buildPhases"] if "XPCServices" not in objects[key].get("dstPath", "")]
    targets["Sparkle"]["dependencies"] = [key for key in targets["Sparkle"]["dependencies"] if objects[objects[key]["target"]]["name"] in ("Autoupdate", "Installer Progress")]
    ed25519 = next(key for key, value in objects.items() if value is targets["ed25519"])
    proxy = "F26000000000000000000701"
    dependency = "F26000000000000000000702"
    objects[proxy] = dict(isa="PBXContainerItemProxy", containerPortal=project["rootObject"], proxyType="1", remoteGlobalIDString=ed25519, remoteInfo="ed25519")
    objects[dependency] = dict(isa="PBXTargetDependency", target=ed25519, targetProxy=proxy)
    targets["Sparkle"]["dependencies"].append(dependency)
    for value in objects.values():
        if value.get("isa") == "PBXFileReference" and Path(value.get("path", "")).name in ("AppInstaller.m", "SUPlainInstaller.m", "SPUUpdater.m", "SPUInstallerDriver.m", "SUInstallerLauncher.m", "InstallerProgressAppController.m", "SPUDownloadDriver.m", "SPUDownloader.m", "AgentConnection.m"):
            value.update(path=Path(value["path"]).name, sourceTree="DERIVED_FILE_DIR")
    for phase in installer["buildPhases"]:
        if objects[phase]["isa"] == "PBXSourcesBuildPhase":
            for key in objects[phase]["files"]:
                reference = objects[objects[key]["fileRef"]]
                if Path(reference.get("path", "")).name == "main.m":
                    reference.update(path="AutoupdateMain.m", sourceTree="DERIVED_FILE_DIR")
    progress = targets["Installer Progress"]
    for phase in progress["buildPhases"]:
        if objects[phase]["isa"] == "PBXSourcesBuildPhase":
            objects[phase]["files"] = [key for key in objects[phase]["files"] if Path(objects[objects[key]["fileRef"]].get("path", "")).name not in ("ShowInstallerProgress.m", "SUStatusController.m", "SUTouchBarButtonGroup.m")]
            for key in objects[phase]["files"]:
                reference = objects[objects[key]["fileRef"]]
                if Path(reference.get("path", "")).name == "main.m":
                    reference.update(path="InstallerAgentMain.m", sourceTree="DERIVED_FILE_DIR")
    for target in (targets["Sparkle"], progress):
        for phase in target["buildPhases"]:
            if objects[phase]["isa"] == "PBXResourcesBuildPhase":
                objects[phase]["files"] = []
    group = objects[project_object["mainGroup"]]

    def source(identifier, name, path, tree, targets):
        reference = identifier + "01"
        objects[reference] = dict(isa="PBXFileReference", lastKnownFileType="sourcecode.swift" if path.endswith(".swift") else "sourcecode.c.objc", path=path, sourceTree=tree, name=name)
        group["children"].append(reference)
        for index, target in enumerate(targets):
            build = identifier + f"{index+2:02d}"
            objects[build] = dict(isa="PBXBuildFile", fileRef=reference)
            phase = next(objects[key] for key in target["buildPhases"] if objects[key]["isa"] == "PBXSourcesBuildPhase")
            phase["files"].append(build)

    source("F260000000000000000001", "TelegramExtraction.swift", "../../buildbox/sparkle2/Extraction.swift", "SOURCE_ROOT", [installer])
    source("F260000000000000000006", "UpdateVerification.swift", "../../Telegram-Mac/updater/UpdateVerification.swift", "SOURCE_ROOT", [installer])
    source("F260000000000000000002", "TelegramBridge.m", "../../buildbox/sparkle2/Bridge.m", "SOURCE_ROOT", [installer, targets["Sparkle"]])
    source("F260000000000000000004", "TelegramFactory.m", "../../buildbox/sparkle2/Factory.m", "SOURCE_ROOT", [targets["Sparkle"]])
    source("F260000000000000000005", "LocalInstallerAgent.m", "../../buildbox/sparkle2/LocalInstallerAgent.m", "SOURCE_ROOT", [installer])
    prepare_inputs = [
        "$(SRCROOT)/../../buildbox/sparkle2/prepare.py",
        "$(SRCROOT)/../../buildbox/sparkle2/Extraction.h",
        "$(SRCROOT)/../../buildbox/sparkle2/Unarchiver.m.inc",
        "$(SRCROOT)/../../buildbox/sparkle2/Launcher.m",
        "$(SRCROOT)/../../buildbox/sparkle2/InstallerAgentMain.m",
        "$(SRCROOT)/Autoupdate/AppInstaller.m",
        "$(SRCROOT)/Autoupdate/SUPlainInstaller.m",
        "$(SRCROOT)/Sparkle/SPUUpdater.m",
        "$(SRCROOT)/Sparkle/SPUInstallerDriver.m",
        "$(SRCROOT)/InstallerLauncher/SUInstallerLauncher.m",
        "$(SRCROOT)/Autoupdate/main.m",
        "$(SRCROOT)/Autoupdate/AgentConnection.m",
        "$(SRCROOT)/Sparkle/InstallerProgress/InstallerProgressAppController.m",
        "$(SRCROOT)/Sparkle/SPUDownloadDriver.m",
        "$(SRCROOT)/Downloader/SPUDownloader.m",
    ]
    phase = "F26000000000000000000300"
    objects[phase] = dict(isa="PBXShellScriptBuildPhase", name="Prepare Telegram extraction", buildActionMask=2147483647, files=[], inputPaths=prepare_inputs, outputPaths=["$(DERIVED_FILE_DIR)/AppInstaller.m", "$(DERIVED_FILE_DIR)/SUPlainInstaller.m"], shellPath="/bin/bash", shellScript='set -euo pipefail\npython3 "$SRCROOT/../../buildbox/sparkle2/prepare.py" "$DERIVED_FILE_DIR"\n', runOnlyForDeploymentPostprocessing=0)
    for index, target in enumerate((installer, targets["Sparkle"], targets["Installer Progress"])):
        identifier = phase[:-1] + str(index)
        objects[identifier] = dict(objects[phase], outputPaths=["$(DERIVED_FILE_DIR)/" + name for name in ("AppInstaller.m", "SUPlainInstaller.m", "SPUUpdater.m", "SPUInstallerDriver.m", "SUInstallerLauncher.m", "InstallerProgressAppController.m", "SPUDownloadDriver.m", "SPUDownloader.m", "AgentConnection.m", "AutoupdateMain.m", "InstallerAgentMain.m")])
        target["buildPhases"].insert(0, identifier)
    for key in targets["Sparkle"]["buildPhases"]:
        phase_object = objects[key]
        if phase_object.get("isa") != "PBXShellScriptBuildPhase":
            continue
        if phase_object.get("name") == "Strip Framework":
            phase_object.pop("alwaysOutOfDate", None)
            phase_object["inputPaths"] = [
                "$(PROJECT_DIR)/Configurations/strip-framework.sh",
                "$(SRCROOT)/Sparkle/Sparkle-Info.plist",
            ]
            phase_object["outputPaths"] = ["$(DERIVED_FILE_DIR)/strip-framework.stamp"]
            phase_object["shellScript"] = '"$PROJECT_DIR/Configurations/strip-framework.sh"\ntouch "$DERIVED_FILE_DIR/strip-framework.stamp"\n'
        elif phase_object.get("name") == "Run Script: Link Tools":
            phase_object.pop("alwaysOutOfDate", None)
            phase_object["inputPaths"] = [
                "$(PROJECT_DIR)/Configurations/link-tools.sh",
            ]
            phase_object["outputPaths"] = ["$(DERIVED_FILE_DIR)/link-tools.stamp"]
            phase_object["shellScript"] = '"$PROJECT_DIR/Configurations/link-tools.sh"\ntouch "$DERIVED_FILE_DIR/link-tools.stamp"\n'
    for target in (installer, targets["Sparkle"]):
        for configuration in objects[target["buildConfigurationList"]]["buildConfigurations"]:
            settings = objects[configuration]["buildSettings"]
            if target is installer:
                settings["OTHER_LDFLAGS"] = ["$(inherited)", "-framework", "ApplicationServices"]
                settings["CLANG_MODULES_AUTOLINK"] = "NO"
            elif objects[configuration].get("name") == "Debug":
                settings["ENABLE_MODULE_VERIFIER"] = "NO"
            settings["LD_RUNPATH_SEARCH_PATHS"] = ["$(inherited)", "@executable_path/../../..", "/usr/lib/swift"]
            settings.update(SWIFT_VERSION="5.0", CLANG_ENABLE_MODULES="YES", SWIFT_OPTIMIZATION_LEVEL="-O", SWIFT_INSTALL_OBJC_HEADER="NO")
            settings["HEADER_SEARCH_PATHS"] = ["$(inherited)", "$(SRCROOT)/Sparkle", "$(SRCROOT)/Autoupdate", "$(SRCROOT)/Sparkle/InstallerProgress", "$(SRCROOT)/Vendor/ed25519/src"]
    for value in objects.values():
        if value.get("isa") == "XCBuildConfiguration":
            settings = value.setdefault("buildSettings", {})
            settings["SPARKLE_BUILD_LEGACY_SUUPDATER"] = "0"
            settings["SPARKLE_BUILD_UI_BITS"] = "0"
            settings["TELEGRAM_UPDATE_LAB"] = "0"
            definitions = settings.get("GCC_PREPROCESSOR_DEFINITIONS", ["$(inherited)"])
            if isinstance(definitions, str):
                definitions = [definitions]
            settings["GCC_PREPROCESSOR_DEFINITIONS"] = definitions + ["TELEGRAM_UPDATE_LAB=$(TELEGRAM_UPDATE_LAB)"]
    return project


if __name__ == "__main__":
    output = ROOT / "core-xprojects/Sparkle2/Sparkle.xcodeproj/project.pbxproj"
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(plistlib.dumps(make_project()))

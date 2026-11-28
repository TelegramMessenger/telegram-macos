import XCTest
@testable import HarnessCore

final class DesktopTests: XCTestCase {
    func testDesktopPluginSetsUpAutologinKernelAndComputerUse() throws {
        let plugin = try XCTUnwrap(HarnessPlugins.plugin(id: HarnessPlugins.desktopId))
        XCTAssertTrue(plugin.installScript.contains("autologin-user=hermes"))
        XCTAssertTrue(plugin.installScript.contains("linux-image-arm64"), "the cloud kernel has no screen or USB input drivers")
        XCTAssertTrue(plugin.installScript.contains("GRUB_DEFAULT="))
        XCTAssertTrue(plugin.installScript.contains("Environment=DISPLAY=:0"))
        XCTAssertTrue(plugin.installScript.contains("touch \(HarnessPlugins.computerUseMarker)"))
        XCTAssertTrue(plugin.installScript.hasSuffix("report \"plugin desktop: ready with kernel $generic\""))
        let script = HarnessPlugins.maintenanceScript(for: plugin)
        XCTAssertTrue(script.contains("PROVISION_OK desktop"))
    }

    func testBootstrapTurnsOnComputerUseOnlyWhenTheDesktopHasIt() {
        let bootstrap = GuestScripts.bootstrap(config: .default, agentAPIKey: "k")
        XCTAssertTrue(bootstrap.contains("[ -f \(HarnessPlugins.computerUseMarker) ] && extra=\"$extra, computer_use\""))
        XCTAssertTrue(bootstrap.contains("hermes config set platform_toolsets.api_server \"[terminal"))
        XCTAssertTrue(bootstrap.contains("$extra]\" || hermes config set platform_toolsets.api_server '[terminal"), "extras the agent refuses fall back to the base toolsets")
        XCTAssertTrue(bootstrap.contains("if [ -f \(HarnessPlugins.desktopMarker) ]; then curl -fsS --max-time 10 \(GuestScripts.guestProxyURL)/harness/files/DESKTOP.md >> \"$HOME/.hermes/SOUL.md\""))
        let guide = GuestFiles.file(named: "DESKTOP.md", config: .default) ?? ""
        XCTAssertTrue(guide.contains("computer_use"))
        XCTAssertTrue(guide.contains("DISPLAY=:0"))
        XCTAssertFalse(GuestFiles.soul(config: .default).contains("Your desktop:"), "only VMs with the desktop hear about it")
    }

    func testBootScriptChecksTheScreenOnlyWithTheDesktop() {
        XCTAssertTrue(HarnessPlugins.bootScript(internet: true, whisper: false, desktop: true)?.contains("/dev/dri/card0") == true)
        XCTAssertFalse(HarnessPlugins.bootScript(internet: true, whisper: false)?.contains("/dev/dri/card0") == true)
    }
}

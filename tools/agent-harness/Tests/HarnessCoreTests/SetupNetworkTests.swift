import XCTest
@testable import HarnessCore

final class SetupNetworkTests: XCTestCase {
    private let noVPNConnections = """
    Available network connection services in the current set (*=enabled):
    * (Disconnected)   2B4F6E8C-1111-2222-3333-444455556666 VPN (com.wireguard.macos) "Office" [VPN/com.wireguard.macos]
    """

    private let physicalDefault = """
       route to: default
    destination: default
           mask: default
        gateway: 192.168.1.1
      interface: en0
          flags: <UP,GATEWAY,DONE,STATIC,PRCLONING,GLOBAL>
    """

    private let plainRoutes = """
    Routing tables

    Internet:
    Destination        Gateway            Flags               Netif Expire
    default            192.168.1.1        UGScg                 en0
    127                127.0.0.1          UCS                   lo0
    192.168.1          link#11            UCS                   en0      !
    192.168.64         link#25            UC               bridge100      !
    """

    func testCurlExitCodesBecomeFailureKinds() {
        XCTAssertEqual(SetupNetwork.curlKind(exitCode: 6), .dns)
        XCTAssertEqual(SetupNetwork.curlKind(exitCode: 7), .connect)
        XCTAssertEqual(SetupNetwork.curlKind(exitCode: 28), .timeout)
        XCTAssertEqual(SetupNetwork.curlKind(exitCode: 60), .tls)
        XCTAssertEqual(SetupNetwork.curlKind(exitCode: 35), .tls)
        XCTAssertEqual(SetupNetwork.curlKind(exitCode: 22), .http)
        XCTAssertEqual(SetupNetwork.curlKind(exitCode: 1), .unknown)
    }

    func testGuestConsoleAndAptLinesAreParsed() {
        XCTAssertEqual(SetupNetwork.failure(fromLine: "provision: network deb.debian.org timeout"), .init(host: "deb.debian.org", kind: .timeout))
        XCTAssertEqual(SetupNetwork.failure(fromLine: "[  42.1] cloud-init[812]: provision: network raw.githubusercontent.com tls"), .init(host: "raw.githubusercontent.com", kind: .tls))
        XCTAssertEqual(SetupNetwork.failure(fromLine: "HARNESS_NET fail github.com connect"), .init(host: "github.com", kind: .connect))
        XCTAssertNil(SetupNetwork.failure(fromLine: "HARNESS_NET ok pypi.org"))
        XCTAssertEqual(SetupNetwork.failure(fromLine: "  Temporary failure resolving 'deb.debian.org'"), .init(host: "deb.debian.org", kind: .dns))
        XCTAssertEqual(SetupNetwork.failure(fromLine: "  Could not connect to deb.debian.org:80 (151.101.2.132), connection timed out"), .init(host: "deb.debian.org", kind: .timeout))
        XCTAssertEqual(SetupNetwork.failure(fromLine: "E: Failed to fetch http://deb.debian.org/debian/dists/trixie/InRelease  Could not connect to deb.debian.org:80 (151.101.2.132). - connect (113: No route to host)"), .init(host: "deb.debian.org", kind: .connect))
        XCTAssertEqual(SetupNetwork.failure(fromLine: "curl: (7) Failed to connect to opencode.ai port 443 after 3 ms: Couldn't connect to server"), .init(host: "opencode.ai", kind: .connect))
        XCTAssertNil(SetupNetwork.failure(fromLine: "provision: packages ready, kernel 6.12"))
        XCTAssertNil(SetupNetwork.failure(fromLine: "provision: network ; rm -rf / dns"), "only host names are accepted")
    }

    func testConsoleFailuresAreCollectedOncePerHost() {
        let console = """
        HARNESS_NET ok pypi.org
        HARNESS_NET fail deb.debian.org timeout
        Err:1 http://deb.debian.org/debian trixie InRelease
          Could not connect to deb.debian.org:80 (151.101.2.132), connection timed out
        HARNESS_NET fail github.com dns
        """
        XCTAssertEqual(SetupNetwork.failures(inConsole: console), [.init(host: "deb.debian.org", kind: .timeout), .init(host: "github.com", kind: .dns)])
        XCTAssertTrue(Harness.blocksPackages(SetupNetwork.failures(inConsole: console)))
        XCTAssertFalse(Harness.blocksPackages([.init(host: "github.com", kind: .dns)]))
    }

    func testNoVPNIsNotAVPN() {
        XCTAssertEqual(SetupNetwork.vpn(connections: noVPNConnections, routes: plainRoutes, defaultRoute: physicalDefault), .none)
        XCTAssertEqual(SetupNetwork.vpn(connections: "", routes: "", defaultRoute: ""), .none)
    }

    func testAWireGuardTunnelThatTakesTheDefaultRouteIsAFullTunnel() {
        let defaultRoute = physicalDefault.replacingOccurrences(of: "interface: en0", with: "interface: utun4")
        XCTAssertEqual(SetupNetwork.vpn(connections: noVPNConnections, routes: plainRoutes, defaultRoute: defaultRoute), .fullTunnel("utun4"))
        let halves = plainRoutes + """

        0/1                10.66.0.1          UGScg                utun5
        128.0/1            10.66.0.1          UGSc                 utun5
        10.66              10.66.0.1          UGSc                 utun5
        """
        XCTAssertEqual(SetupNetwork.vpn(connections: noVPNConnections, routes: halves, defaultRoute: physicalDefault), .fullTunnel("utun5"), "OpenVPN and WireGuard cover the default route with two halves")
        let express = """
        Available network connection services in the current set (*=enabled):
        * (Connected)      0F60973B-1787-41A1-82BD-553AA7ACE5D9 VPN (com.expressvpn.iosvpn) "ExpressVPN Lightway"            [VPN:com.expressvpn.iosvpn]
        """
        let expressRoutes = plainRoutes + """

        default            link#45            UCSg                utun6
        17.57.146.26       link#45            UHWIig              utun6
        """
        let expressDefault = physicalDefault.replacingOccurrences(of: "interface: en0", with: "interface: utun6")
        XCTAssertEqual(SetupNetwork.vpn(connections: express, routes: expressRoutes, defaultRoute: expressDefault), .fullTunnel("ExpressVPN Lightway"), "the VPN's own name is used when macOS lists it")
        XCTAssertTrue(SetupNetwork.vpnHint(.fullTunnel("ExpressVPN Lightway")).hasPrefix("ExpressVPN Lightway on this Mac can block the agent's VM."))
        XCTAssertTrue(SetupNetwork.vpnHint(.fullTunnel("utun4")).hasPrefix("A VPN on this Mac can block the agent's VM."))
    }

    func testASplitTunnelOrAConnectedServiceIsAVPN() {
        let split = plainRoutes + """

        10.8               10.8.0.1           UGSc                 utun6
        """
        XCTAssertEqual(SetupNetwork.vpn(connections: noVPNConnections, routes: split, defaultRoute: physicalDefault), .splitTunnel("utun6"))
        let connected = noVPNConnections.replacingOccurrences(of: "(Disconnected)", with: "(Connected)")
        XCTAssertEqual(SetupNetwork.vpn(connections: connected, routes: plainRoutes, defaultRoute: physicalDefault), .splitTunnel("Office"))
        XCTAssertTrue(SetupNetwork.VPN.splitTunnel("Office").isActive)
    }

    func testPreflightSaysOfflineOrNamesTheBlockedHosts() {
        let hosts = SetupNetwork.hosts
        XCTAssertNil(SetupNetwork.issue(probes: hosts.map { ($0, nil) }, vpn: .fullTunnel("utun4")))
        XCTAssertEqual(SetupNetwork.issue(probes: hosts.map { ($0, .dns) }, vpn: .none), .offline)
        let partial = hosts.map { host -> (host: SetupNetwork.Host, failure: SetupNetwork.Kind?) in (host, host.isGitHub ? .timeout : nil) }
        guard case let .blocked(failures, vpn)? = SetupNetwork.issue(probes: partial, vpn: .none) else {
            return XCTFail("GitHub hosts failing is a block")
        }
        XCTAssertEqual(vpn, .none)
        XCTAssertEqual(failures.map(\.host), hosts.filter(\.isGitHub).map(\.name))
        let probed = SetupNetwork.probe(hosts, timeout: 1) { url, _ in url.host == "deb.debian.org" ? .timeout : nil }
        XCTAssertEqual(probed.map(\.host.name), hosts.map(\.name), "results keep the host order")
        XCTAssertEqual(probed.compactMap(\.failure), [.timeout])
        XCTAssertEqual(SetupNetwork.preflight(probe: { probed }, vpn: { .fullTunnel("utun4") }), .blocked([.init(host: "deb.debian.org", kind: .timeout)], vpn: .fullTunnel("utun4")))
    }

    func testMessagesReadPlainlyWithTheRightHint() {
        let blocked = SetupNetwork.message([.init(host: "deb.debian.org", kind: .timeout)], vpn: .fullTunnel("utun4"), guest: true)
        XCTAssertTrue(blocked.hasPrefix("Setup couldn't download Debian packages: deb.debian.org timed out."), blocked)
        XCTAssertTrue(blocked.contains("A VPN on this Mac can block the agent's VM. Turn it off during setup, or allow local network (LAN) traffic in the VPN's settings"), blocked)
        let gitHub = SetupNetwork.message([.init(host: "raw.githubusercontent.com", kind: .timeout), .init(host: "github.com", kind: .connect)], vpn: .none, guest: true)
        XCTAssertTrue(gitHub.contains("raw.githubusercontent.com timed out, github.com refused the connection"), gitHub)
        XCTAssertTrue(gitHub.contains(SetupNetwork.gitHubHint))
        XCTAssertTrue(SetupNetwork.message([.init(host: "pypi.org", kind: .tls)], vpn: .none, guest: false).contains(SetupNetwork.proxyHint))
        XCTAssertEqual(SetupNetwork.message(.offline), SetupNetwork.offlineMessage)
        XCTAssertTrue(SetupNetwork.message(.blocked([.init(host: "deb.debian.org", kind: .dns)], vpn: .splitTunnel("Office"))).contains("Office on this Mac can block the agent's VM."))
        XCTAssertFalse(SetupNetwork.message([.init(host: "deb.debian.org", kind: .timeout)], vpn: .none, guest: true).contains("VPN on this Mac can block"), "no VPN, no VPN blame")
    }

    func testTheGuestChecksTheNetworkFromCloudInitAndReportsDownloadFailures() {
        let userData = GuestScripts.userData(config: .default)
        XCTAssertTrue(userData.contains("  - |\n    cat > /run/harness-netcheck.py <<'HARNESS_NETCHECK'\n    import socket, ssl, threading, time\n"), "the check is a block scalar item under bootcmd")
        XCTAssertTrue(userData.contains("    HARNESS_NETCHECK\n    nohup python3 /run/harness-netcheck.py"))
        XCTAssertLessThan(userData.range(of: "harness-netcheck.py")!.lowerBound, userData.range(of: "package_update: true")!.lowerBound, "the check starts before the packages are fetched")
        XCTAssertFalse(GuestScripts.networkCheckScript.contains("\t"))
        XCTAssertTrue(userData.contains("netfail \"$code\" raw.githubusercontent.com"))
        XCTAssertTrue(userData.contains("reach github.com; reach pypi.org"))
        XCTAssertTrue(userData.contains("\(GuestScripts.provisionFailed) packages: the Debian packages didn't install"))
    }
}

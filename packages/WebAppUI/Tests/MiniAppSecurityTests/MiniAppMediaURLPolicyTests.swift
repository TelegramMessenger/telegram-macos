import XCTest
@testable import MiniAppSecurity

final class MiniAppMediaURLPolicyTests: XCTestCase {
    func testAcceptsPublicHTTPSUrlsAndAddresses() {
        for url in [
            "https://cdn.example.com/file.png",
            "https://files.example.org:8443/My%20report.pdf?X-Amz-Credential=key%2F20260101%2Faws4_request&name=a%26b%3Dc",
            "https://files.example.org/hello world.png",
            "https://sub-1.cdn-2.example.co.uk/video.mp4",
            "https://8.8.8.8/image.jpg", "https://172.15.0.1/a", "https://172.32.0.1/a",
            "https://100.63.255.255/a", "https://100.128.0.1/a",
            "https://[2606:4700:4700::1111]/a", "https://[2001:4860:4860::8888]/a",
            "https://[::ffff:8.8.8.8]/a", "https://[64:ff9b::8.8.8.8]/a",
        ] {
            XCTAssertTrue(MiniAppMediaURLPolicy.isAllowed(url), url)
        }
    }

    func testRejectsNonHTTPSUnsafeAndPrivateIPv4AndLocalHosts() {
        for url in [
            "", "http://cdn.example.com/a", "file:///etc/passwd", "javascript:alert(1)", "data:text/plain,a",
            "https://user:pass@cdn.example.com/a", "https://cdn.example.com/a\n", "https://cdn.example.com/a\u{00}",
            "https://evil.com\\@127.0.0.1/a", "https://intranet/a", "https://-bad.example.com/a",
            "https://bad-.example.com/a", "https://example.com../a", "https://example.123/a",
            "https://0.0.0.0/a", "https://10.0.0.1/a", "https://127.0.0.1/a", "https://169.254.169.254/a",
            "https://172.16.0.1/a", "https://172.31.255.255/a", "https://192.168.1.1/a",
            "https://100.64.0.1/a", "https://100.127.255.255/a", "https://224.0.0.1/a", "https://255.255.255.255/a",
            "https://0177.0.0.1/a", "https://2130706433/a", "https://0x7f.0.0.1/a", "https://0x7f000001/a",
            "https://127.1/a", "https://8.8.8.08/a",
            "https://localhost/a", "https://localhost./a", "https://api.localhost/a", "https://api.localhost./a",
            "https://printer.local/a", "https://printer.local./a",
        ] {
            XCTAssertFalse(MiniAppMediaURLPolicy.isAllowed(url), url)
        }
    }

    func testRejectsNonPublicAndMalformedIPv6() {
        for url in [
            "https://[::]/a", "https://[::1]/a", "https://[0:0:0:0:0:0:0:1]/a",
            "https://[fe80::1]/a", "https://[fc00::1]/a", "https://[fd12:3456::1]/a", "https://[ff02::1]/a",
            "https://[::ffff:127.0.0.1]/a", "https://[::ffff:7f00:1]/a", "https://[::ffff:10.0.0.1]/a",
            "https://[::127.0.0.1]/a", "https://[::ffff:0:127.0.0.1]/a",
            "https://[64:ff9b::127.0.0.1]/a", "https://[64:ff9b::192.168.0.1]/a",
            "https://[fe80::1%25en0]/a", "https://[:::]/a", "https://[1::2::3]/a",
            "https://[2001:db8:1:2:3:4:5:6::]/a", "https://[127.0.0.1::]/a",
        ] {
            XCTAssertFalse(MiniAppMediaURLPolicy.isAllowed(url), url)
        }
        XCTAssertEqual(MiniAppMediaURLPolicy.parseIPv6("2606:4700:4700::1111"), [0x26, 0x06, 0x47, 0x00, 0x47, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0x11, 0x11])
        XCTAssertEqual(MiniAppMediaURLPolicy.parseIPv6("0:0:0:0:0:ffff:127.0.0.1"), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 127, 0, 0, 1])
        for bad in [":1", "1:", "12345::1", "1:2:3:4:5:6:7:8:9"] { XCTAssertNil(MiniAppMediaURLPolicy.parseIPv6(bad), bad) }
    }
}

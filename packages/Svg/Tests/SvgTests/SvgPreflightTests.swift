import Foundation
import Svg
import XCTest

final class SvgPreflightTests: XCTestCase {
    private func accepts(_ xml: String, allowsDoctype: Bool = false) -> Bool { SvgPreflight.isAcceptable(Data(xml.utf8), allowsDoctype: allowsDoctype) }

    func testTextInUTF8PassesWithAndWithoutAHeader() {
        for header in ["", "<?xml version=\"1.0\"?>", "<?xml version=\"1.0\" encoding=\"UTF-8\"?>", "\u{feff}<?xml version=\"1.0\" encoding='utf-8'?>",
                       " \r\n<?xml version=\"1.0\" encoding = 'utf8'?>", "<?xml version=\"1.0\" encoding=\"US-ASCII\"?>"] { XCTAssertTrue(accepts(header + "<svg/>"), header) }
    }

    func testOtherEncodingsBrokenHeadersAndEntitiesAreRefused() {
        for xml in ["<?xml", "<?xml encoding='utf-16'?><svg/>", " \r\n<?xml version=\"1.0\" encoding=\"UTF-7\"?><svg/>", "<?xml encoding utf-8?><svg/>",
                    "<?xml encoding='utf-8?><svg/>", "<!ENTITY x 'y'>", "<!DOCTYPE svg [<!ENTITY x 'y'>]><svg/>", "<sv\0g/>"] {
            XCTAssertFalse(accepts(xml), xml)
            XCTAssertFalse(accepts(xml, allowsDoctype: true), xml)
        }
        XCTAssertFalse(SvgPreflight.isAcceptable(Data([0xff])))
    }

    func testADocumentTypePassesOnlyWhereItIsAllowed() {
        XCTAssertFalse(accepts("<!DOCTYPE svg><svg/>"))
        XCTAssertTrue(accepts("<!DOCTYPE svg><svg/>", allowsDoctype: true))
    }
}

@testable import ClientApp
import PlatformServices
import XCTest

final class ClientLanguageTests: XCTestCase {
    func testDatesFollowTheLanguageAndTheRegion() throws {
        let summer: Int32 = 1_594_987_200
        for (language, formats, heading, brief) in [("en-US", "en-US", "July 17, 2020", "7/17/20"), ("en-US", "en-GB", "17 July 2020", "17/07/20"), ("en-US", "ru-RU", "17 July 2020", "17.07.20"),
                                                    ("de-DE", "de-DE", "17. Juli 2020", "17.07.20"), ("de-DE", "", "17. Juli 2020", "17.07.20")] {
            let labels = try SamplePeers.labels(SystemLanguage(preferred: [language], formats: formats).formatsIdentifier)
            XCTAssertEqual(labels.heading(summer), heading, language + " " + formats)
            XCTAssertEqual(labels.brief(summer), brief, language + " " + formats)
        }
    }
}

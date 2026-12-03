import XCTest
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentPassportDateTests: XCTestCase {
    private let mrz = "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nL898902C36UTO7408122F1204159ZE184226B<<<<<10"

    private func inTimeZone<T>(_ name: String, _ action: () throws -> T) rethrows -> T {
        let previous = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: name)!
        defer { NSTimeZone.default = previous }
        return try action()
    }

    func testHelperDatesMatchUnchangedParserInHostTimeZone() throws {
        for helperZone in ["GMT", "Asia/Kolkata"] {
            let data = try inTimeZone(helperZone) {
                let passport = try XCTUnwrap(DocumentNativeParser.parsePassportText(mrz))
                return try XCTUnwrap(DocumentWire.encode(DocumentPassportResult(passport: passport)))
            }
            for hostZone in ["GMT", "Asia/Dubai", "America/Los_Angeles", "Pacific/Chatham", "Pacific/Apia"] {
                try inTimeZone(hostZone) {
                    let baseline = try XCTUnwrap(DocumentNativeParser.parsePassportText(mrz))
                    let reply = try XCTUnwrap(DocumentWire.decode(DocumentPassportResult.self, data: data))
                    XCTAssertTrue(reply.isValid)
                    let actual = try XCTUnwrap(reply.passport)
                    XCTAssertEqual(actual.birthDate, baseline.birthDate, "\(helperZone) → \(hostZone)")
                    XCTAssertEqual(actual.expiryDate, baseline.expiryDate, "\(helperZone) → \(hostZone)")
                    XCTAssertEqual(actual.firstName, baseline.firstName)
                    XCTAssertEqual(actual.documentNumber, baseline.documentNumber)
                }
            }
        }
    }

    func testDateOnlyWireDoesNotDependOnHelperZone() throws {
        func wire(_ zone: String) throws -> Data {
            try inTimeZone(zone) {
                let passport = try XCTUnwrap(DocumentNativeParser.parsePassportText(mrz))
                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                return try encoder.encode(DocumentPassportResult(passport: passport))
            }
        }
        XCTAssertEqual(try wire("GMT"), try wire("Asia/Dubai"))
        XCTAssertEqual(try wire("GMT"), try wire("America/Los_Angeles"))
    }

    func testMissingPassportRemainsSuccessfulEmptyRecognition() throws {
        let data = try XCTUnwrap(DocumentWire.encode(DocumentPassportResult(passport: nil)))
        let reply = try XCTUnwrap(DocumentWire.decode(DocumentPassportResult.self, data: data))
        XCTAssertTrue(reply.isValid)
        XCTAssertNil(reply.passport)
    }

    func testSkippedAndRepeatedMidnightsMatchNativeDateFormatter() throws {
        func date(_ text: String) -> Date? {
            let formatter = DateFormatter()
            formatter.dateFormat = "YYMMdd"
            formatter.locale = Locale(identifier: "en_US_POSIX")
            return formatter.date(from: text)
        }
        for (zone, text) in [("Pacific/Apia", "111230"), ("America/Sao_Paulo", "181104"), ("America/Havana", "201101")] {
            let data = try inTimeZone("GMT") {
                let day = try XCTUnwrap(date(text))
                let passport = DocumentPassport(documentType: "P", issuingCountry: "UTO", firstName: "ANNA", lastName: "ERIKSSON", documentNumber: "999999999", nationality: "UTO", birthDate: day, gender: "F", expiryDate: day)
                return try XCTUnwrap(DocumentWire.encode(DocumentPassportResult(passport: passport)))
            }
            try inTimeZone(zone) {
                let reply = try XCTUnwrap(DocumentWire.decode(DocumentPassportResult.self, data: data))
                XCTAssertTrue(reply.isValid)
                XCTAssertEqual(reply.passport?.birthDate, date(text), zone)
                XCTAssertEqual(reply.passport?.expiryDate, date(text), zone)
            }
        }
    }

    func testReplyRejectsNonMidnightOrOutOfRangeDates() throws {
        let data = try inTimeZone("GMT") {
            try XCTUnwrap(DocumentWire.encode(DocumentPassportResult(passport: DocumentNativeParser.parsePassportText(mrz))))
        }
        for date in [633916801.0, 300000000000.0] {
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            var passport = try XCTUnwrap(json["passport"] as? [String: Any])
            passport["birthDate"] = date
            json["passport"] = passport
            let reply = try XCTUnwrap(DocumentWire.decode(DocumentPassportResult.self, data: JSONSerialization.data(withJSONObject: json)))
            XCTAssertFalse(reply.isValid)
            XCTAssertNil(reply.passport)
        }
    }
}

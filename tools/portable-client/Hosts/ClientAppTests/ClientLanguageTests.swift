@testable import ClientApp
import Postbox
import TelegramCore
import XCTest

final class ClientLanguageTests: XCTestCase {
    private func identifier(_ environment: [String: String]) -> String { ClientLanguage(environment: environment).identifier }

    func testTheEnvironmentNamesTheLanguage() {
        XCTAssertEqual(identifier(["LANG": "de_DE.UTF-8"]), "de-DE")
        XCTAssertEqual(identifier(["LANG": "de_DE.UTF-8", "LC_MESSAGES": "pt_BR.UTF-8"]), "pt-BR")
        XCTAssertEqual(identifier(["LANG": "de_DE.UTF-8", "LC_MESSAGES": "pt_BR.UTF-8", "LC_ALL": "uk_UA"]), "uk-UA")
        XCTAssertEqual(identifier(["LANG": "de_DE.UTF-8", "LC_ALL": ""]), "de-DE")
        XCTAssertEqual(identifier(["LANG": "sr_RS.UTF-8@latin"]), "sr-Latn-RS")
    }

    func testTheLanguageListComesFirst() {
        XCTAssertEqual(identifier(["LANG": "de_DE.UTF-8", "LANGUAGE": "gsw:de"]), "gsw")
        XCTAssertEqual(identifier(["LANG": "C.UTF-8", "LANGUAGE": "de"]), "en")
    }

    func testUnknownNamesFallBackToEnglish() {
        for name in ["", "C", "C.UTF-8", "POSIX", "../../etc", "d e", "_DE"] { XCTAssertEqual(identifier(["LANG": name]), "en", name) }
        XCTAssertEqual(identifier([:]), "en")
        XCTAssertEqual(ClientLanguage(preferred: []).identifier, "en")
    }

    func testTheFirstPreferredLanguageIsUsed() {
        let language = ClientLanguage(preferred: ["uk-UA", "en-US"])
        XCTAssertEqual(language.identifier, "uk-UA")
        XCTAssertEqual(language.code, "uk")
    }

    func testDatesFollowTheLanguage() throws {
        let summer: Int32 = 1_594_987_200, account = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))
        func heading(_ name: String) throws -> String { ClientLabels(try Environment(nil), account: account, locale: ClientLanguage(preferred: [name]).locale).heading(summer) }
        XCTAssertEqual(try heading("en-US"), "July 17, 2020")
        XCTAssertEqual(try heading("de-DE"), "17. Juli 2020")
    }
}

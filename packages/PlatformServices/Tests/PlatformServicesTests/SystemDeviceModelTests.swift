import Foundation
@testable import PlatformServices
import XCTest

final class SystemDeviceModelTests: XCTestCase {
    private func name(_ vendor: String, _ product: String, _ version: String = "", board: (vendor: String, name: String) = ("", "")) -> String {
        SystemDeviceModel(vendor: vendor, product: product, version: version, boardVendor: board.vendor, board: board.name).name
    }

    func testAComputerIsNamedAsItIsSold() {
        XCTAssertEqual(name("Dell Inc.", "XPS 13 9310"), "Dell XPS 13 9310")
        XCTAssertEqual(name("HP", "HP EliteBook 840 G8 Notebook PC"), "HP EliteBook 840 G8 Notebook PC")
        XCTAssertEqual(name("LENOVO", "20XW004AUS", "ThinkPad X1 Carbon Gen 9"), "LENOVO ThinkPad X1 Carbon Gen 9")
        XCTAssertEqual(name("LENOVO", "82B1", "Lenovo Legion 5 15ARH05H"), "Lenovo Legion 5 15ARH05H")
        XCTAssertEqual(name("LENOVO", "82JU", "INVALID"), "LENOVO 82JU")
        XCTAssertEqual(name("LENOVO", "82JU", "1.0"), "LENOVO 82JU")
        XCTAssertEqual(name("ASUSTeK COMPUTER INC.", "ASUS TUF Gaming A15 FA506IU_FA506IU", "1.0"), "ASUS TUF Gaming A15 FA506IU")
        XCTAssertEqual(name("Micro-Star International Co.,Ltd.", "GS65 Stealth Thin 8RF", "REV:1.0"), "Micro-Star GS65 Stealth Thin 8RF")
        XCTAssertEqual(name("QEMU", "Standard PC (Q35 + ICH9, 2009)", "pc-q35-8.2"), "QEMU Standard PC (Q35 + ICH9, 2009)")
    }

    func testAComputerBuiltFromPartsIsNamedAfterItsBoard() {
        let unset = "To Be Filled By O.E.M."
        XCTAssertEqual(name(unset, unset, unset, board: ("ASRock", "B450M Pro4")), "ASRock B450M Pro4")
        XCTAssertEqual(name("System manufacturer", "System Product Name", "System Version", board: ("ASUSTeK COMPUTER INC.", "PRIME B450M-A")), "ASUSTeK PRIME B450M-A")
        XCTAssertEqual(name("ASUS", "All Series", board: ("ASUSTeK COMPUTER INC.", "Z97-A")), "ASUSTeK Z97-A")
    }

    func testFirmwareWithoutANameStillGivesOne() {
        for text in ["", "\n", "\0", "Default string", "To be filled by O.E.M.", "O.E.M.", "N/A", "Not Applicable", "0123456789"] {
            XCTAssertEqual(name(text, text, text, board: (text, text)), "PC", text)
        }
    }

    func testTheRegistryNamesTheComputer() {
        let values = ["SystemManufacturer": "LENOVO", "SystemProductName": "20XW004AUS", "SystemVersion": "ThinkPad X1 Carbon Gen 9"]
        XCTAssertEqual(SystemDeviceModel(registryValue: { values[$0] }).name, "LENOVO ThinkPad X1 Carbon Gen 9")
        let board = ["SystemProductName": "System Product Name", "BaseBoardManufacturer": "ASRock", "BaseBoardProduct": "B450M Pro4"]
        XCTAssertEqual(SystemDeviceModel(registryValue: { board[$0] }).name, "ASRock B450M Pro4")
        XCTAssertEqual(SystemDeviceModel(registryValue: { _ in nil }).name, "PC")
    }

    func testWindowsNamesThisComputer() {
        #if os(Windows)
        XCTAssertFalse(Platform.headless().application.deviceModelName.isEmpty)
        XCTAssertNotEqual(SystemDeviceModel.current, SystemDeviceModel())
        #else
        XCTAssertNil(SystemDeviceModel.current)
        #endif
    }
}

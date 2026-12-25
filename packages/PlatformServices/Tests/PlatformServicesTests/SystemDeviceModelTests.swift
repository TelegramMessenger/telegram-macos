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

    func testLinuxNamesTheComputerFromItsFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("computer-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func name(_ files: [String: String]) throws -> String {
            try? FileManager.default.removeItem(at: root)
            for (path, text) in files {
                let file = root.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: file)
            }
            return SystemDeviceModel(linuxRoot: root, userNames: ["maria", "Maria Petrova"]).name
        }
        let dmi = "sys/class/dmi/id/", info = "etc/machine-info"
        XCTAssertEqual(try name([dmi + "sys_vendor": "Dell Inc.\n", dmi + "product_name": "XPS 13 9310\n", dmi + "product_serial": "SN12345\n"]), "Dell XPS 13 9310")
        XCTAssertEqual(try name([dmi + "sys_vendor": "LENOVO\n", dmi + "product_name": "20XW004AUS\n", dmi + "product_version": "ThinkPad X1 Carbon Gen 9\n"]), "LENOVO ThinkPad X1 Carbon Gen 9")
        XCTAssertEqual(try name([dmi + "product_name": "System Product Name\n", dmi + "board_vendor": "ASRock\n", dmi + "board_name": "B450M Pro4\n"]), "ASRock B450M Pro4")
        XCTAssertEqual(try name([dmi + "sys_vendor": "QEMU\n", dmi + "product_name": "Standard PC (Q35 + ICH9, 2009)\n"]), "QEMU Standard PC (Q35 + ICH9, 2009)")
        XCTAssertEqual(try name(["proc/device-tree/model": "Raspberry Pi 5 Model B Rev 1.0\0"]), "Raspberry Pi 5 Model B Rev 1.0")
        XCTAssertEqual(try name([info: "CHASSIS=laptop\nPRETTY_HOSTNAME=\"Living Room PC\"\n"]), "Living Room PC")
        for personal in ["Maria's ThinkPad", "Petrova laptop", "maria-desktop", "Ann\u{2019}s machine"] {
            XCTAssertEqual(try name([info: "PRETTY_HOSTNAME=\"\(personal)\"\n"]), "PC", personal)
        }
        XCTAssertEqual(try name([:]), "PC")
        XCTAssertLessThanOrEqual(try name([dmi + "product_name": String(repeating: "Very Long Model ", count: 40)]).count, 128)
    }

    func testThisComputerIsNamed() {
        #if os(Windows)
        XCTAssertFalse(Platform.headless().application.deviceModelName.isEmpty)
        XCTAssertNotEqual(SystemDeviceModel.current, SystemDeviceModel())
        #elseif os(Linux)
        XCTAssertFalse(Platform.headless().application.deviceModelName.isEmpty)
        #else
        XCTAssertNil(SystemDeviceModel.current)
        #endif
    }
}

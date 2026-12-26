import Foundation
import LoomCore
import XCTest
@testable import LoomPluginsCore

final class PluginTextsTests: XCTestCase {
    private let english = ["Files_one": "%d file", "Files_other": "%d files"]

    private func shown(_ counts: [Int], _ language: String, _ files: [String: [String: String]]) -> [String?] {
        let texts = LoomPluginTexts(Dictionary(uniqueKeysWithValues: files.map { ("l10n/\($0.key).json", $0.value) }), locale: Locale(identifier: language))
        return counts.map { texts.plural("Files_other", [.int($0)]) }
    }

    func testEveryLanguageCountsByItsOwnRules() {
        let polish = ["Files_one": "%d plik", "Files_few": "%d pliki", "Files_many": "%d plików", "Files_other": "%d pliku"]
        XCTAssertEqual(shown([1, 2, 5, 12, 22, 25], "pl_PL", ["en": english, "pl": polish]), ["1 plik", "2 pliki", "5 plików", "12 plików", "22 pliki", "25 plików"])
        let czech = ["Files_one": "%d soubor", "Files_few": "%d soubory", "Files_other": "%d souborů"]
        XCTAssertEqual(shown([1, 4, 5, 22], "cs", ["en": english, "cs": czech]), ["1 soubor", "4 soubory", "5 souborů", "22 souborů"])
        let arabic = ["Files_zero": "z%d", "Files_one": "o%d", "Files_two": "t%d", "Files_few": "f%d", "Files_many": "m%d", "Files_other": "x%d"]
        XCTAssertEqual(shown([0, 1, 2, 3, 11, 100], "ar", ["ar": arabic]), ["z0", "o1", "t2", "f3", "m11", "x100"])
        let french = ["Files_one": "%d fichier", "Files_other": "%d fichiers"]
        XCTAssertEqual(shown([0, 1, 2], "fr-CA", ["en": english, "fr": french]), ["0 fichier", "1 fichier", "2 fichiers"])
        let portuguese = ["Files_one": "%d ficheiro", "Files_other": "%d ficheiros"]
        XCTAssertEqual(shown([0, 1], "pt_PT", ["pt": portuguese]), ["0 ficheiros", "1 ficheiro"])
        XCTAssertEqual(shown([0, 1], "pt_BR", ["pt": portuguese]), ["0 ficheiro", "1 ficheiro"])
        let russian = ["Files_one": "%d файл", "Files_few": "%d файла", "Files_many": "%d файлов", "Files_other": "%d файла"]
        XCTAssertEqual(shown([1, 2, 5, 11, 21, -2], "ru", ["en": english, "ru": russian]), ["1 файл", "2 файла", "5 файлов", "11 файлов", "21 файл", "-2 файла"])
    }

    func testEnglishTextsKeepTheEnglishRules() {
        XCTAssertEqual(shown([0, 1, 2, 21, 101], "ru", ["en": english]), ["0 files", "1 file", "2 files", "21 files", "101 files"])
        XCTAssertEqual(shown([0, 1], "fr", ["en": english]), ["0 files", "1 file"])
        XCTAssertEqual(shown([1, 21], "ru", ["en": english, "ru": ["Files_other": "файлов: %d"]]), ["файлов: 1", "файлов: 21"])
    }

    func testATextForZeroIsUsedOnlyForZero() {
        let files = ["en": english.merging(["Files_zero": "No files"]) { $1 }]
        XCTAssertEqual(shown([0, 10], "en", files), ["No files", "10 files"])
        XCTAssertEqual(shown([0, 5], "ru", files), ["No files", "5 files"])
    }

    func testTheLargestCounts() {
        let russian = ["Files_one": "o", "Files_few": "f", "Files_many": "m"], spanish = ["Files_many": "%d de archivos", "Files_other": "%d archivos"]
        XCTAssertEqual(shown([1_000_001, 1_000_003, 1_000_011, 1_000_000, .max, .min], "ru", ["ru": russian]), ["o", "f", "m", "m", "m", "m"])
        XCTAssertEqual(shown([999_999, 1_000_000, 3_000_000, 3_000_001], "es", ["es": spanish]),
                       ["999999 archivos", "1000000 de archivos", "3000000 de archivos", "3000001 archivos"])
    }

    func testPlaceholdersWithPositions() {
        let texts = LoomPluginTexts(["l10n/en.json": ["Read_one": "%2$@: %1$d page", "Read_other": "%2$@: %1$d pages, 100%% of {1}"]], locale: Locale(identifier: "en"))
        XCTAssertEqual(texts.plural("Read_other", [.int(1), .string("Dune")]), "Dune: 1 page")
        XCTAssertEqual(texts.plural("Read_other", [.int(7), .string("Dune")]), "Dune: 7 pages, 100% of Dune")
        XCTAssertNil(texts.plural("Read_title", [.int(7)]))
        XCTAssertNil(texts.plural("Read_other", []))
        XCTAssertNil(texts.plural("Missing_other", [.int(7)]))
    }

    func testTheFileOfTheClosestLanguageWins() {
        func title(_ language: String, _ files: [String]) -> String? {
            LoomPluginTexts(Dictionary(uniqueKeysWithValues: files.map { ("l10n/\($0).json", ["Title": $0]) }), locale: Locale(identifier: language))["Title"]
        }
        XCTAssertEqual(title("pt_BR", ["en", "pt", "pt-br"]), "pt-br")
        XCTAssertEqual(title("pt_PT", ["en", "pt", "pt-br"]), "pt")
        XCTAssertEqual(title("zh-Hans_CN", ["en", "zh-Hans", "zh-Hant"]), "zh-Hans")
        XCTAssertEqual(title("zh-hans-raw", ["en", "zh-Hans"]), "zh-Hans")
        XCTAssertEqual(title("zh_CN", ["en", "zh-Hans", "zh-Hant"]), "zh-Hans")
        XCTAssertEqual(title("zh_TW", ["en", "zh-Hans", "zh-Hant"]), "zh-Hant")
        XCTAssertEqual(title("zh-Hant_HK", ["en", "zh-Hans", "zh-Hant"]), "zh-Hant")
        XCTAssertEqual(title("zh_HK", ["en", "zh-Hant", "zh-HK"]), "zh-HK")
        XCTAssertEqual(title("en_US@calendar=buddhist", ["en", "en-US"]), "en-US")
        XCTAssertEqual(title("de", ["en", "fr"]), "en")
        XCTAssertNil(title("de", ["fr"]))
    }

    func testTooLongTextsAreLeftOut() {
        let files = ["l10n/en.json": ["Title": "Books"], "l10n/de.json": ["Title": String(repeating: "ä", count: 2049), "Note": String(repeating: "ä", count: 2048), String(repeating: "k", count: 129): "x"]]
        let texts = LoomPluginTexts(files, locale: Locale(identifier: "de"))
        XCTAssertEqual(texts["Title"], "Books")
        XCTAssertEqual(texts["Note"]?.count, 2048)
        XCTAssertNil(texts[String(repeating: "k", count: 129)])
    }
}

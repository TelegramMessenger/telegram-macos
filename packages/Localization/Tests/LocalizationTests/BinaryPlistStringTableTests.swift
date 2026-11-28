import XCTest
@testable import Localization

final class BinaryPlistStringTableTests: XCTestCase {
    private func binary(_ object: Any) -> NSData {
        return try! PropertyListSerialization.data(fromPropertyList: object, format: .binary, options: 0) as NSData
    }

    private func sample() -> [String: String] {
        var strings: [String: String] = [
            "": "empty key",
            "A": "a",
            "Short.Key": "Value",
            "Empty.Value": "",
            "Exactly.15.Char": "fifteen",
            "Sixteen.Chars.XY": "sixteen",
            "Cyrillic.Value": "Привет, мир",
            "Emoji.Value": "Dice 🎲 and 👨‍👩‍👧 family",
            "Long.Value": String(repeating: "Длинное значение ", count: 40),
            "Format.Value": "%1$@ sent %2$d messages",
            "Пример": "non-ascii key",
            "Ключ.\u{1F3B2}": "emoji key",
            String(repeating: "Very.Long.Key.", count: 30): "long key",
            "Same": "Same",
        ]
        for index in 0 ..< 40_000 {
            strings["Generated.Key.\(index)"] = index % 3 == 0 ? "Значение \(index)" : "Value \(index)"
        }
        return strings
    }

    func testMatchesDictionary() {
        let strings = sample()
        let table = BinaryPlistStringTable(data: binary(strings))!
        XCTAssertEqual(table.count, strings.count)
        for (key, value) in strings {
            XCTAssertEqual(table[key], value, key)
        }
        for key in ["Short.Ke", "Short.Key.", "short.key", "Missing", "Generated.Key.40000", "Пример.", "Ключ"] {
            XCTAssertNil(table[key], key)
        }
    }

    func testBridgedKeys() {
        let strings = sample()
        let table = BinaryPlistStringTable(data: binary(strings))!
        for key in ["Short.Key", "Cyrillic.Value", "Пример", "Generated.Key.17"] {
            let bridged = NSString(string: key) as String
            XCTAssertEqual(table[bridged], strings[key], key)
        }
    }

    func testRejectsMalformedData() {
        let valid = binary(["Key": "Value"])
        XCTAssertNotNil(BinaryPlistStringTable(data: valid))
        for length in [0, 8, 40, valid.length - 1] {
            let truncated = valid.subdata(with: NSRange(location: 0, length: min(length, valid.length))) as NSData
            XCTAssertNil(BinaryPlistStringTable(data: truncated))
        }
        let xml = try! PropertyListSerialization.data(fromPropertyList: ["Key": "Value"], format: .xml, options: 0) as NSData
        XCTAssertNil(BinaryPlistStringTable(data: xml))
        XCTAssertNil(BinaryPlistStringTable(data: binary(["Key": 1])))
        XCTAssertNil(BinaryPlistStringTable(data: binary(["Key", "Value"])))
        var corrupted = Data(referencing: valid)
        for index in 8 ..< corrupted.count {
            var copy = corrupted
            copy[index] = 0xFF
            if let table = BinaryPlistStringTable(data: copy as NSData) {
                _ = table["Key"]
            }
        }
        corrupted[corrupted.count - 1] = 0xFF
        XCTAssertNil(BinaryPlistStringTable(data: corrupted as NSData))
    }

    func testConcurrentLookups() {
        let strings = sample()
        let table = BinaryPlistStringTable(data: binary(strings))!
        let keys = Array(strings.keys)
        let lock = NSLock()
        var failures = 0
        DispatchQueue.concurrentPerform(iterations: 8) { worker in
            var local = 0
            for index in stride(from: worker, to: keys.count, by: 8) {
                if table[keys[index]] != strings[keys[index]] {
                    local += 1
                }
            }
            lock.lock()
            failures += local
            lock.unlock()
        }
        XCTAssertEqual(failures, 0)
    }
}

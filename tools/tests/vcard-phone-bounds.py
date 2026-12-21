from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parents[2]
output = Path(sys.argv[1]).resolve()
output.mkdir(parents=True, exist_ok=True)
source = (root / 'packages/TelegramHelpers/Sources/TelegramHelpers/PhoneNumberUtils/PhoneNumberUtils.swift').read_text()
formatting = source[source.index('private let phoneNumberUtil'):source.index('private func removePlus')]
parsing = source[source.index('public func isViablePhoneNumber'):]
stubs = '''import Foundation
enum NumberFormat { case INTERNATIONAL }
enum NumberMatch { case NO_MATCH, NOT_A_NUMBER, MATCH }
let NB_UNKNOWN_REGION = "ZZ"
public final class NBPhoneNumber { let value: String; init(_ value: String) { self.value = value } }
final class NBPhoneNumberUtil {
    static var calls = 0
    func parse(_ value: String, defaultRegion: String?) throws -> NBPhoneNumber { Self.calls += 1; return NBPhoneNumber(value) }
    func format(_ value: NBPhoneNumber, numberFormat: NumberFormat) throws -> String { value.value }
    func isViablePhoneNumber(_ value: String) -> Bool { Self.calls += 1; return true }
    func isNumberMatch(_ first: NBPhoneNumber?, second: NBPhoneNumber?, error: inout NSError?) -> NumberMatch { .MATCH }
}
'''
checks = '''
let rejected = [String(repeating: "1", count: 4097), String(repeating: "😀", count: 2049), String(repeating: "(.-)", count: 2000), "1" + String(repeating: "\\u{301}", count: 4096)]
for number in rejected {
    NBPhoneNumberUtil.calls = 0
    precondition(formatPhoneNumber(number) == number)
    precondition(ParsedPhoneNumber(string: number) == nil)
    precondition(!isViablePhoneNumber(number))
    precondition(NBPhoneNumberUtil.calls == 0, "Oversized received phone entered a native parser")
}
for number in ["14155552671", String(repeating: "1", count: 4096), String(repeating: "😀", count: 2048), "++(.-)١٢٣"] {
    NBPhoneNumberUtil.calls = 0
    precondition(formatPhoneNumber(number) == "+" + number)
    precondition(ParsedPhoneNumber(string: number) != nil)
    precondition(isViablePhoneNumber(number))
    precondition(NBPhoneNumberUtil.calls == 3, "Bounded formatting and matching changed")
}
print("8 phone bounds checks passed")
'''
path = output / 'main.swift'
path.write_text(stubs + formatting + parsing + checks)
base = ['xcrun', 'swiftc', '-swift-version', '5', '-module-cache-path', str(output / 'cache')]
subprocess.run(base + ['-typecheck', '-target', 'x86_64-apple-macos10.13', str(path)], check=True)
subprocess.run(base + [str(path), '-o', str(output / 'checks')], check=True)
subprocess.run([str(output / 'checks')], check=True)

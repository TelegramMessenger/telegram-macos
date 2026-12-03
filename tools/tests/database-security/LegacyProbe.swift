import Foundation
import LegacyDatabaseFixture

let arguments = CommandLine.arguments
let password = arguments.count > 2 ? arguments[2] : nil
if let data = LegacyDatabaseOpen(arguments[1], password) {
    print(data.base64EncodedString())
} else {
    print("locked")
}

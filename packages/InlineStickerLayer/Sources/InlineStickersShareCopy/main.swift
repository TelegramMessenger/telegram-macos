import Foundation
let arguments = CommandLine.arguments
precondition(arguments.count == 3)
try Data(contentsOf: URL(fileURLWithPath: arguments[1])).write(to: URL(fileURLWithPath: arguments[2]))

import UpdateDelta

private let usage = "usage: TelegramUpdateDelta --apply <delta sha256> <app name>, with the delta on descriptor 3, the source folder on 4 and an empty output folder on 5"

do {
    let arguments = CommandLine.arguments
    guard arguments.count == 4, arguments[1] == "--apply" else { throw DeltaFailure(usage) }
    let name = Array(arguments[3].utf8)
    guard DeltaPaths.isSafeName(name) else { throw DeltaFailure("the app name is not a single safe name") }
    try Applier(name: name).run(digest: Array(arguments[2].utf8))
} catch let failure as DeltaFailure {
    deltaFail(failure.message + [0])
} catch {
    deltaFail("the delta can't be applied")
}

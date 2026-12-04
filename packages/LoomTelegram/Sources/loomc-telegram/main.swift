import LoomCommandLine
import LoomCore
import LoomTelegram

LoomCommandLine.main(host: LoomCommandLine.Host(profile: .telegram, command: "loomc-telegram", overridesFolderName: "Telegram Loom Screens", stringsPath: "Telegram-Mac/en.lproj/Localizable.strings", preludeFlags: ["--prelude-telegram", "--host-prelude"]))

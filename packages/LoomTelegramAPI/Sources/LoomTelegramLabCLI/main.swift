import AppKit
import LoomTelegramLab

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let args = Array(CommandLine.arguments.dropFirst())
let filtered = args.first == "--telegram-shot" ? Array(args.dropFirst()) : args
let ok = TelegramShowcaseLab.runCLI(arguments: filtered)
exit(ok ? 0 : 1)

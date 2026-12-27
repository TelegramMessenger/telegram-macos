
func hexText(_ value: String) -> String { value.utf8.map { String(format: "%02x", $0) }.joined() }
func describe(_ color: PlatformColor) -> String {
    color.components.map { " " + String(format: "%016llx", Double($0).bitPattern) }.joined() + ";"
}
while let line = readLine() {
    let isPatch = line.hasPrefix("p")
    let digits = Array(line.utf8.dropFirst(isPatch ? 1 : 0))
    var data = Data(capacity: digits.count / 2)
    var at = 0
    while at + 1 < digits.count {
        data.append(UInt8(String(decoding: digits[at ..< at + 2], as: UTF8.self), radix: 16)!)
        at += 2
    }
    if isPatch {
        let parsed = PaletteFile.parsed(["k": String(decoding: data, as: UTF8.self)])
        print("ok" + parsed.values.map(describe).joined())
        continue
    }
    do {
        let file = try PaletteFile(json: data)
        var out = "ok " + hexText(file.name) + " \(file.parent) \(file.isDark) \(file.tinted) "
        switch file.wallpaper {
        case nil: out += "-"
        case .some(.none): out += "none"
        case .some(.builtin): out += "builtin"
        case let .some(.url(url)): out += "url " + hexText(url)
        case let .some(.color(value)): out += describe(value)
        }
        out += " " + hexText(file.copyright) + " A"
        for accent in file.accentList {
            out += "[" + describe(accent.accent)
            if let messages = accent.messages { out += messages.map(describe).joined() } else { out += "-" }
            out += "]"
        }
        out += " E"
        for entry in file.entries { out += hexText(entry.name) + describe(entry.color) }
        out += " O" + file.outgoing.map(describe).joined() + " B"
        do {
            try file.builtinPalette()
            out += "ok"
        } catch let PaletteFile.Error.invalid(text) {
            out += hexText(text)
        }
        print(out)
    } catch let PaletteFile.Error.invalid(text) {
        print("error " + hexText(text))
    }
}

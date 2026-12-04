from textwrap import dedent, indent

extra_paths = ["packages/WalletUI/Sources/WalletUI/WalletFormat.swift"]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()

    def section(text, start, *ends):
        begin = text.index(start)
        stop = min(text.index(end, begin) for end in ends if end in text[begin:])
        return text[begin:stop]

    state = section(library, "            state: [", "            libraries:", "            images:")
    fields = dedent(state).strip().removeprefix("state: ").removesuffix(",")
    if 'libraries.implement("walletReceive.artwork")' in library:
        helpers = "\n".join(section(library, "private let " + p + " =", "\n") for p in ("receiveRingPrefix", "receiveQrPrefix"))
        helpers += """
private final class Images {
    var ringTexts: [String: String] = [:]
    var qrPayloads: [String: String] = [:]
}
"""
        binding = section(library, '        libraries.implement("walletReceive.artwork")', '\n        libraries.', '\n        return Configuration(')
        prepare = "    let images = Images()\n" + indent(dedent(binding), "    ")
        ring = 'images.ringTexts["walletReceive:ring:" + address]'
        payload = 'images.qrPayloads["walletReceive:qr:" + address]'
    else:
        formatting = (repo / extra_paths[0]).read_text()
        helpers = section(formatting, "public func walletAddressGroups(", "\n}") + "\n}\n"
        grouped = section(library, "    let groupedAddress =", "    guard", "    let baseFontSize")
        unit = section(library, "    let unitText =", "    guard", "    let glyphScale")
        qr = section(library, "qrCode(string: ", ", color:", ", backgroundColor:", ", icon:")
        prepare = (grouped + unit).rstrip()
        ring = 'address.isEmpty ? "" : unitText'
        payload = 'address.isEmpty ? "" : ' + qr.removeprefix("qrCode(string: ")
    destination.mkdir(exist_ok=True)
    path = destination / files[0]
    path.write_text(f'''import LoomCore
import LoomTelegram

{helpers}
public func receiveInitialState(address: String, isOwnWallet: Bool) -> [String: Value] {{
    return {indent(fields, "    ").lstrip()}
}}

public func receiveArtworkFixture(address: String, observe: @escaping (String?, String?) -> Void) -> LoomLibraries {{
    let libraries = LoomLibraries([LoomTelegramLibraries.walletReceive, LoomTelegramLibraries.ui])
{prepare}
    libraries.implementAction("ui.done") {{ _, _ in
        observe({ring}, {payload})
    }}
    return libraries
}}
''')
    return [path]

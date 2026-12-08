extra_paths = ["packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift"]


def fixture_sources(repo, source, files, destination):
    code = (source / files[0]).read_text()
    start = code.index("\n", code.index('libraries.implement("auctionBid.countdown")'))
    end = code.index('        libraries.implementAction("auctionBid.balanceHaptic")', start)
    extensions = (repo / extra_paths[0]).read_text()
    formatter = extensions[extensions.index("public extension Formatter {\n    static let withSeparator"):
                           extensions.index("public extension String {", extensions.index("var formattedWithSeparator:"))]
    fixture = "import Foundation\nimport LoomCore\nimport LoomTelegram\n" + formatter + """
func auctionBidLabels() -> LoomLibraries {
    let libraries = LoomTelegramLibraries.registry()
""" + code[start:end] + "    return libraries\n}\n"
    destination.mkdir(exist_ok=True)
    result = destination / files[0]
    result.write_text(fixture)
    return [result, source / "Strings+StarsUI.swift"]

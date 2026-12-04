def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    code = path.read_text()
    start = code.index("\n", code.index("let starsText: String = walletFormattedNumber"))
    end = code.index("        let gramsValue:", start)
    fields = code[code.index('            "stars": .string(starsText)', end):code.index('            "timeOffset":', end)]
    fixture = """import Foundation
import LoomCore

func marketplaceBalance(starsText: String, gramsValue: Value) -> [String: Value] {
""" + code[start:end] + "    return [\n" + fields + "    ]\n}\n"
    destination.mkdir(exist_ok=True)
    result = destination / path.name
    result.write_text(fixture)
    return [result, source / "Strings+StarsUI.swift"]

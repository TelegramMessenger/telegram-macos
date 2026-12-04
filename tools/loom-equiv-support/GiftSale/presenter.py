def fixture_sources(repo, source, files, destination):
    code = (source / files[0]).read_text()
    quote = code[code.index("    static func quote(_ raw:"):].replace("any AccountContextProtocol", "SaleContext")
    destination.mkdir(exist_ok=True)
    path = destination / "GiftSaleFixture.swift"
    path.write_text("import Foundation\nimport LoomCore\nenum Sale {\n" + quote)
    return [path, source / "Strings+StarsUI.swift"]

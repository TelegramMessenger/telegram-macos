extra_paths = ["packages/StarsUI/Sources/StarsUI/StarGiftNftHelpers.swift"]


def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    swift = path.read_text()
    helpers = (repo / extra_paths[0]).read_text()
    attributes = swift[swift.index("public extension StarGift.UniqueGift.Attribute"):swift.index("struct StarGiftModelBuilderBindings")]
    rarity = helpers[helpers.index("extension StarGift.UniqueGift.Attribute.Rarity"):helpers.index("extension ProfileGiftsContext")]
    layer = swift.index("    func makeLayer(")
    records = swift[swift.index("\n    }", layer) + len("\n    }"):swift.index("private final class GiftModelBuilderHeaderBackgroundHost")]
    start = swift.index("    func start(update:")
    preloaded = swift[start:swift.index("\n        }", start) + len("\n        }")]
    destination.mkdir(exist_ok=True)
    result = destination / path.name
    result.write_text("import AppKit\nimport LoomCore\n" + attributes + rarity + "extension GiftBuilderInput {\n"
                      + preloaded + "\n        preconditionFailure()\n    }\n" + records)
    return [result, source / "Strings+StarsUI.swift"]

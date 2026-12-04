def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    source = path.read_text()
    prompt = source[source.index("enum StoryAlbumNamePrompt"):source.index("    static func controller(")]
    destination.mkdir(exist_ok=True)
    output = destination / path.name
    output.write_text("import LoomCore\n" + prompt + "}\n")
    return [output, path.with_name("Strings+StoriesUI.swift")]

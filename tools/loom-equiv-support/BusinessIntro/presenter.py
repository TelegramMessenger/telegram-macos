def section(text, start, *ends):
    begin = text.index(start) + len(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    snapshot = section(library, '    libraries.implementSource("businessIntro.state")',
                       '        libraries.implementSource("businessIntro.thumbnail")',
                       '        var picker:', '        libraries.implementAction("businessIntro.openStickers")')
    publish = section(snapshot, 'start(next: { intro, random in\n', '\n            })', '\n            }).')
    destination.mkdir(exist_ok=True)
    path = destination / files[0]
    path.write_text('''import LoomCore
import LoomTelegram

private struct FixtureStickerFiles {
    func register(_ key: String) -> String { key }
}

public func introFixture(intro: (title: String, text: String, stickerFile: String?)?, random: String?,
                         titleLimit: Int, messageLimit: Int, ready: Bool, loadedThumbnail: Bool) -> LoomLibraries {
    let files = FixtureStickerFiles()
    let libraries = LoomLibraries([LoomTelegramLibraries.businessIntro])
    libraries.implementSource("businessIntro.state") { _, _, update in
        if ready {
''' + publish + '''
        }
        return {}
    }
    libraries.implementSource("businessIntro.thumbnail") { args, _, update in
        let sticker = args[0].text
        update(loadedThumbnail && sticker != "" ? .record([
            "sticker": .string(sticker), "name": .string("business-intro-thumbnail:" + sticker),
            "width": .double(24), "height": .double(21),
        ]) : .null)
        return {}
    }
    return libraries
}
''')
    return [path]

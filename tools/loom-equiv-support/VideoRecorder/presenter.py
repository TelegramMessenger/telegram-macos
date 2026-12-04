def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def fixture_sources(repo, source, files, destination):
    library, model = ((source / file).read_text() for file in files)
    sources = section(library, '        libraries.implementSource("videoRecorder.status")',
                      '        libraries.implementAction("videoRecorder.start")',
                      '        return Screen(')
    helpers = "\n".join(
        section(library, marker, "    private final class Capture", "\n}")
        for marker in ("    private static func kind(", "    private static func statusCase(")
        if marker in library
    )
    destination.mkdir(exist_ok=True)
    output = destination / "RecorderSources.swift"
    models = model[model.index("public struct VideoRecorderPreviewCommand"):]
    output.write_text(f"""import CoreGraphics
import LoomCore
import LoomTelegram
import SwiftSignalKit

{models}
extension RecorderFixture {{
    public static func libraries(for fixture: RecorderFixture) -> LoomLibraries {{
        let libraries = LoomLibraries([LoomTelegramLibraries.videoRecorder])
        let pipeline = fixture
        let state = fixture
        let capture = fixture
{sources}        return libraries
    }}
{helpers}}}
""")
    return [output]

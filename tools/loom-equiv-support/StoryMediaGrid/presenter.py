factories = {"stories.select": "storyMediaPickerExamples"}
extra_paths = ["packages/StoriesUI/Sources/StoriesUI/SelectStoryLoomLibrary.swift"]


def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    grid = path.read_text()
    picker = path.with_name("SelectStoryLoomLibrary.swift").read_text()

    def fields(source, start, end):
        body = source.split(start, 1)[1].split(end, 1)[0]
        return "\n".join(line for line in body.splitlines() if line.strip().startswith('"'))

    helpers = grid[grid.index("    static func accessibility"):grid.index("\n}\n\nfinal class StoryMediaHostedView")]
    tile = fields(grid, '"br": .double(br),', "])")
    selection = fields(picker, '"views": .string', '"selected":')
    header = next(line.strip() for line in grid.splitlines() if line.strip().startswith(("var header =", "var showArchiveHeader =")))
    condition = grid.split("            if input.standalone {", 1)[1].split("        } else {\n            if input.standalone", 1)[0]
    header_field = next(line.strip() for line in grid.splitlines() if line.strip().startswith(('"header":', '"showArchiveHeader":')))
    source = f"""
import Foundation
import LoomCore

enum StoryMediaGrid {{
{helpers}

    static func gridFields(_ story: EngineStoryItem) -> [String: Value] {{
        [
{tile}
        ]
    }}

    static func pickerFields(_ story: EngineStoryItem) -> [String: Value] {{
        [
{selection}
        ]
    }}

    static func header(archive: Bool, isMy: Bool, standalone: Bool) -> [String: Value] {{
        let input = (archive: archive, isMy: isMy)
        var top = 0
        var bottom = 0
        {header}
        if standalone {{{condition}
        return [{header_field} "top": .int(top), "bottom": .int(bottom)]
    }}
}}
"""
    destination.mkdir(exist_ok=True)
    output = destination / path.name
    output.write_text(source)
    return [output, path.with_name("Strings+StoriesUI.swift")]

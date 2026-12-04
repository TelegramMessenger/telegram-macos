extra_paths = [
    "packages/InstantPageUI/Sources/InstantPageUI/InstantPageStack.swift",
    "packages/InstantPageUI/Sources/InstantPageUI/InstantPageLoomLibrary.swift",
]


def section(source, start, *ends):
    beginning = source.index(start)
    end = min(source.index(marker, beginning) for marker in ends if marker in source[beginning:])
    return source[beginning:end]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    stack = (repo / extra_paths[0]).read_text()
    article = (repo / extra_paths[1]).read_text()
    title = section(article, "    public var defaultBarTitle:", "    public var isScrolled:", "    public var currentState:")
    stack_title = ""
    if "    var stackTitle: String {\n" in stack:
        stack_title = section(stack, "    var stackTitle: String {\n", "    var stackURL:", "    var stackIsScrolled:")
    stack_url = section(stack, "    var stackURL: String? {\n", "    var stackIsScrolled:", "    var stackProgress:")
    libraries = section(library, "    static func libraries(", "\n}", "\n    static func actions(")
    reader = section(stack, "    private func observeActivePage()", "\n}", "\n    private func publishReader(")
    reader = reader.replace("    private func ", "    func ", 1)
    output = f"""import Foundation
import LoomCore
import LoomTelegram
import SwiftSignalKit

enum InstantViewLoomLibrary {{
{libraries}
}}

extension InstantPageArticle {{
{title}
{stack_title}
{stack_url}
}}

extension InstantPageStack {{
{section(stack, "    var current: Page?", "    var rootReady:", "    func page(forWebPage")}
{section(stack, "    func update(_ changes:", "    func control(forKey", "    func viewWillAppear")}
{reader}
}}
"""
    destination.mkdir(exist_ok=True)
    path = destination / "InstantViewPresenter.swift"
    path.write_text(output)
    return [path]

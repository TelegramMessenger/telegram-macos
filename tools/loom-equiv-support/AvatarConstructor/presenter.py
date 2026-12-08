factories = {"avatar.constructor": "avatarConstructorExamples", "avatar.constructor.monogram": "monogramExamples"}
extra_paths = ["packages/AvatarEditorUI/Sources/AvatarEditorUI/AvatarPatternLoomImages.swift"]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()

    def section(start, *ends, text=library):
        begin = text.index(start)
        return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]

    images = (repo / extra_paths[0]).read_text()
    presenter = (
        "import AppKit\nimport LoomCore\nimport LoomTelegram\nimport SwiftSignalKit\n\n"
        + section("enum AvatarConstructorBackground", "final class AvatarConstructorLoomLibrary")
        + "final class AvatarConstructorLoomLibrary {\n"
        + section("    private var backgrounds:", "    private var pickers:", "    private var pickerChanged:")
        + """
    let context: FixtureContext
    let target = FixtureTarget.avatar
    let wallpapers: Signal<[TelegramWallpaper], NoError>
    let emojies: Signal<LoadedStickerPack, NoError>
    let images = FixtureImages()

    init(_ input: FixtureInput) {
        context = FixtureContext(input)
        wallpapers = .single(input.wallpapers)
        emojies = .single(input.pack)
"""
        + section("        self.images =", "    static func make(", "    var libraries:").split("\n", 1)[1]
        + section("    var libraries: LoomLibraries", '        libraries.implementAction("avatarConstructor.set")', '        libraries.implementAction("avatarConstructor.premiumBoarding")')
        + "        return libraries\n    }\n"
        + section("    func background(", "    private func picker(", "    private func send(")
        + section("    private func observe(", "    private func set(", "\n}\n\nprivate final class AvatarConstructorPickerView")
        + "}\nfinal class FixtureImages {\n"
        + section("    public static let prefix", "    private let account:", text=images)
        + section("    private var patterns:", "    public init(account:", text=images)
        + section("    public func register(", "    public func handles(", "    public func loadImage(", text=images)
        + "}\n"
    )
    monogram = section("private final class AvatarConstructorMonogramView", "private final class AvatarConstructorPreviewView")
    registration = monogram.index("let generation = hostText.register(")
    after_registration = monogram.index("\n", registration)
    frame = monogram.index("        let frame =", after_registration)
    state = section("initialState: ", ", frame: frame", text=monogram).removeprefix("initialState: ")
    presenter += (
        "func monogramState(text: String, generation: Int, scale: CGFloat) -> [String: Value] {"
        + monogram[after_registration:frame]
        + "        return " + state.replace("System.backingScale", "scale") + "\n}\n"
    )
    for event in ("viewDidMoveToWindow", "viewDidChangeBackingProperties"):
        method = section("    override func " + event, "\n    }", text=monogram)
        write = method[method.index("loom.runtime.set("):].replace("loom.runtime.set(", "set(")
        presenter += (
            "func " + event + "(scale backingScaleFactor: CGFloat) -> [String: Value] {\n"
            "    var fields: [String: Value] = [:]\n"
            "    func set(_ name: String, _ value: Value) { fields[name] = value }\n"
            "    " + write + "\n    return fields\n}\n"
        )
    destination.mkdir(exist_ok=True)
    path = destination / files[0]
    path.write_text(presenter)
    return [path]

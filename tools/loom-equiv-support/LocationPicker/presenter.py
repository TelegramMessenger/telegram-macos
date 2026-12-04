import re

location_sources = "packages/LocationUI/Sources/LocationUI/"
color_source = "packages/LoomNative/Sources/LoomNative/Graphics/TGColor.swift"
image_source = "packages/TelegramMediaUtils/Sources/TelegramMediaUtils/LoomMediaImages.swift"
extra_paths = [
    location_sources + "LocationModalController.swift",
    location_sources + "StoryLocationChoices.swift",
    location_sources + "Geocoding.swift",
    location_sources + "VenueIconColor.swift",
    color_source,
    image_source,
]


def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    controller = (source / "LocationModalController.swift").read_text()
    choices = (source / "StoryLocationChoices.swift").read_text()
    geocoding = (source / "Geocoding.swift").read_text()
    colors = (source / "VenueIconColor.swift").read_text()
    rgb = (repo / color_source).read_text()
    images = (repo / image_source).read_text()
    helpers = section(library, "    static func coordinate(", "\n}\n")
    helpers = re.sub(r"let resource = HttpReferenceMediaResource\(.*?\n *}\)", "images[key] = true", helpers, flags=re.S)
    state = section(library, "        var state: [String: Value]", "        let onResult:")
    address = section(library, '        libraries.implementSource("locationPicker.address")',
                      '        libraries.implementSource("locationPicker.height")', '        libraries.implement("locationPicker.distance")',
                      '        libraries.implementAction("locationPicker.focus")')
    query_argument = "searching: !query.isEmpty" if "loading: Bool, searching: Bool" in helpers else "query: query"
    parts = [
        "import AppKit\nimport MapKit\nimport LoomCore\nimport LoomUI\nimport LoomTelegram\nimport SwiftSignalKit",
        section(controller, "public enum SelectLocationDestination", "public func LocationModalController"),
        geocoding[geocoding.index("public struct ReverseGeocodedPlacemark"):].split("public func reverseGeocodeLocation")[0],
        section(choices, "struct StoryLocationChoice:", "struct StoryLocationChoices:"),
        section(choices, "struct StoryLocationChoices:", "    static func resolve("), "}",
        "extension LocationPickerSession {",
        section(library, "    func choice(_ id:", "    func resolveStory(", "    func focus("), "}",
        colors[colors.index("private let randomColors"):],
        "extension NSColor {", section(rgb, "    convenience init(rgb: UInt32)", "    convenience init(rgb: UInt32,"), "}",
        "enum LoomMediaImages {", "    typealias Item = Bool",
        next(line for line in images.splitlines() if "static let prefix =" in line),
        section(images, "    public static func name(", "    public static func key(", "    public var activeLoads:"), "}",
        section(library, "extension SelectLocationDestination {", "final class LocationPickerMap:"),
        "enum LocationPickerLoomLibrary {", helpers,
        "    static func finishChoice(_ fields: LoomRecord, session: LocationPickerSession, view: LoomView?, storySelection: ((MediaArea.Venue, String, String?) -> Void)?) {",
        section(library, '            case "choice":', "            default:").split("\n", 1)[1]
            .replace("session.modal?.screen.loomView?", "view?"),
        "    }",
        "    static func initialState(_ destination: SelectLocationDestination) -> [String: Value] {",
        state, "        return state\n    }",
        "    static func addressLibrary(_ placemark: ReverseGeocodedPlacemark?) -> LoomLibraries {",
        "        func reverseGeocodeLocation(latitude: Double, longitude: Double) -> Signal<ReverseGeocodedPlacemark?, NoError> { .single(placemark) }",
        "        let libraries = LoomLibraries([LoomTelegramLibraries.locationPicker])", address, "        return libraries\n    }",
        "    static func page(_ results: [ChatContextResult], loading: Bool, query: String, session: LocationPickerSession) -> Value {",
        f"        venuesRecord(.init(results: results), loading: loading, {query_argument}, session: session)\n    }}", "}",
    ]
    destination.mkdir(exist_ok=True)
    path = destination / files[0]
    path.write_text("\n".join(parts) + "\n")
    return [path, source / "Strings+LocationUI.swift"]

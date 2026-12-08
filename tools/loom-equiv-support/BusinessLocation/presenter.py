def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    sources = section(library, '        libraries.implementSource("business.location")',
                      '        libraries.implementAction("business.pickLocation")',
                      '        libraries.implementAction("business.geocode")',
                      '        libraries.implementAction("business.saveLocation")')
    read = '''guard let context = account(call) else { return {} }
            let disposable = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BusinessLocation(id: context.peerId)) |> deliverOnMainQueue).start(next: { location in'''
    sources = sources.replace(read, 'if ready {').replace('            })\n            return { disposable.dispose() }', '            }\n            return {}')
    legacy_record = '    public static func record('
    record = section(library, legacy_record, '    private static func coordinate(', '    private static func account(', '\n}\n') if legacy_record in library else ''
    record = record.replace('    public static func record', 'private func record')
    destination.mkdir(exist_ok=True)
    path = destination / files[0]
    path.write_text('''import CoreLocation
import LoomCore
import LoomTelegram

''' + record + '''
public func locationFixture(address: String?, coordinates: (latitude: Double, longitude: Double)?, ready: Bool) -> LoomLibraries {
    let libraries = LoomLibraries([LoomTelegramLibraries.business])
    let location = address.map { (address: $0, coordinates: coordinates) }
''' + sources + '''    return libraries
}
''')
    return [path]

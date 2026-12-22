import Foundation
import ImageIO
import LoomCore
import LoomTelegram
import LoomTools
@_spi(LoomTools) import LoomUI

extension LoomDesignReview {
    public static func offlineLibraries() -> LoomLibraries {
        LoomTelegramLibraries.registry()
    }

    public static func scenario(beside screen: URL?) -> LoomScenario? {
        guard let screen, let file = try? LoomScenarioFile.loadIfPresent(beside: screen) else { return nil }
        return try? file.resolve(nil)
    }

    public static func mockState(_ document: Document, scenario: LoomScenario) -> [String: Value] {
        var state = scenario.state
        for source in document.sources {
            let slot = Int(source.slot)
            let function = Int(source.function)
            guard document.state.indices.contains(slot), document.functions.indices.contains(function) else { continue }
            let name = document.state[slot].name
            guard state[name] == nil, let script = scenario.libraries[document.functions[function]], let value = firstValue(script) else { continue }
            state[name] = value
        }
        return state
    }

    static func firstValue(_ script: Value) -> Value? {
        var script = script
        if case let .record(record) = script, let sequence = record["sequence"] {
            guard let first = sequence.asList?.first else { return nil }
            script = first
        }
        guard case let .record(fields) = script else { return script }
        let scripted = ["value", "error", "reply", "replies", "publish"].contains { fields[$0] != nil }
        guard scripted else { return script }
        if let value = fields["value"] { return value }
        if case let .record(publication)? = fields["publish"]?.asList?.first { return publication["value"] }
        return nil
    }

    public static func isBlank(_ png: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.bitsPerPixel >= 8, image.bitsPerPixel % 8 == 0,
              let pixels = image.dataProvider?.data as Data? else { return false }
        let bytesPerPixel = image.bitsPerPixel / 8
        let pad = image.bitsPerComponent % 8 == 0 ? image.bitsPerComponent / 8 : 0
        let compareRange: Range<Int>
        switch image.alphaInfo {
        case .noneSkipLast: compareRange = 0..<max(1, bytesPerPixel - pad)
        case .noneSkipFirst: compareRange = min(pad, bytesPerPixel - 1)..<bytesPerPixel
        default: compareRange = 0..<bytesPerPixel
        }
        return DesignReviewBlankGrid.isBlank(
            width: image.width,
            height: image.height,
            bytesPerRow: image.bytesPerRow,
            bytesPerPixel: bytesPerPixel,
            compareRange: compareRange,
            pixels: pixels
        )
    }

    public static func render(source: String, prelude: String?, context: LoomUIContext, themes: [(name: String, theme: LoomTheme)],
                              modules: LoomModuleResolver? = nil, sourceID: String? = nil, scenario: LoomScenario? = nil,
                              height: Int = 760, scale: CGFloat = 2) -> (renders: [Render], errors: [String]) {
        let libraries = offlineLibraries()
        let document: Document
        do {
            document = try LoomCompilation.document(source, prelude: prelude, libraries: libraries, trust: .app, modules: modules, sourceID: sourceID)
        } catch {
            return ([], ["The screen does not compile offline: \(error)"])
        }
        let initialState = scenario.map { mockState(document, scenario: $0) } ?? [:]
        let strings = scenario?.strings ?? [:]
        var renders: [Render] = []
        var errors: [String] = []
        for name in renderThemes {
            guard let theme = themes.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?.theme else {
                errors.append("No \(name) theme in this build")
                continue
            }
            for width in renderWidths {
                var offline = context
                offline.theme = theme
                offline.libraries = libraries
                offline.nativeControls = []
                if !strings.isEmpty {
                    let localize = context.localize
                    offline.localize = { strings[$0]?.asString ?? localize($0) }
                }
                let view = LoomView(document: document, context: offline, initialState: initialState,
                                    frame: CGRect(x: 0, y: 0, width: width, height: height), trust: .app)
                view.updateNow()
                guard let png = LoomView.withSoftwareSnapshot({ view.snapshotPNG(scale: scale) }) else {
                    errors.append("\(name) \(width) pt could not be captured")
                    continue
                }
                renders.append(Render(theme: name, width: width, height: height, png: png, layout: Array(view.layoutFindings().prefix(40))))
            }
        }
        return (renders, errors)
    }
}

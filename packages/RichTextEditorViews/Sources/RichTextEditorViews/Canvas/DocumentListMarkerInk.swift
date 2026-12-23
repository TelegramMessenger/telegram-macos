import Foundation
import LoomCore
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
final class DocumentListMarkerInk {
    private static let document: LoomCore.Document = {
        guard let url = Bundle.module.url(forResource: "rich.editor.list-markers", withExtension: "loomb", subdirectory: "Loom"),
              let data = try? Data(contentsOf: url), let document = try? LoomCore.Document(data: data, limits: .bundled) else {
            preconditionFailure("Missing bundled rich editor list markers")
        }
        return document
    }()

    private struct Input: Equatable {
        let markers: [DocumentCanvasSession.ListMarkerDraw]
        let orderedLabels: [BlockID: DocumentListLabel]
        let size: CGSize
        let accent: LoomColor
        let label: LoomColor
        let outline: LoomColor
    }

    private static let batchSize = 64
    private var inks: [LoomContextInk] = []
    private var input: Input?

    func paint(_ markers: [DocumentCanvasSession.ListMarkerDraw], orderedLabels: [BlockID: DocumentListLabel],
               size: CGSize, accent: LoomColor, label: LoomColor, outline: LoomColor) -> [LoomContextPaint] {
        let input = Input(markers: markers, orderedLabels: orderedLabels, size: size, accent: accent, label: label, outline: outline)
        if input != self.input {
            prepare(input)
            self.input = input
        }
        return inks.map(LoomContextPaint.prepared)
    }

    private func prepare(_ input: Input) {
        var theme = LoomTheme.light
        theme.colors["accent"] = input.accent
        theme.colors["text"] = input.label
        theme.colors["separator"] = input.outline.copy(alpha: 1)
        var count = 0
        for start in stride(from: 0, to: input.markers.count, by: Self.batchSize) {
            if count == inks.count { inks.append(LoomContextInk(document: Self.document)) }
            let end = min(start + Self.batchSize, input.markers.count)
            prepare(ink: inks[count], markers: input.markers[start..<end], orderedLabels: input.orderedLabels,
                    size: input.size, theme: theme)
            count += 1
        }
        inks.removeLast(inks.count - count)
    }

    private func prepare(ink: LoomContextInk, markers: ArraySlice<DocumentCanvasSession.ListMarkerDraw>,
                         orderedLabels: [BlockID: DocumentListLabel], size: CGSize, theme: LoomTheme) {
        let fonts = Dictionary(uniqueKeysWithValues: markers.enumerated().map { index, marker in (Self.fontName(index), marker.font.native) })
        let values: [Value] = markers.enumerated().map { index, marker in
            let fontName = Self.fontName(index)
            let checkbox = marker.checkboxRect
            let label: Value = orderedLabels[marker.id].map {
                .record(["kind": .string($0.marker.rawValue), "level": .int($0.level),
                         "ordinal": .int($0.ordinal), "checked": .bool($0.checked)])
            } ?? .null
            return .record([
                "id": .int(index), "kind": .string(marker.marker.rawValue), "level": .int(marker.level),
                "label": label, "font": .string(fontName), "checked": .bool(marker.checked),
                "x": .double(marker.origin.x), "y": .double(marker.origin.y),
                "boxY": .double(Double(checkbox?.minY ?? 0)), "boxSize": .double(Double(checkbox?.width ?? 0)),
            ])
        }
        ink.prepare(state: ["markers": .list(values)], size: size, theme: theme, fonts: fonts)
    }

    private static func fontName(_ index: Int) -> String {
        "markerFont\(index)"
    }
}

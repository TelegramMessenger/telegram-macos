import CoreGraphics
import Foundation
import LoomCore
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
final class DocumentTableFrameInk {
    private static let document = RichEditorLoom.requiredDocument("rich.editor.table-frame")

    struct Cell: Equatable {
        let rect: CGRect
        let color: RGBAColor
    }

    struct Geometry: Equatable {
        let width: CGFloat
        let height: CGFloat
        let border: CGFloat
        let headerHeight: CGFloat
        let cells: [Cell]
        let verticals: [CGFloat]
        let horizontals: [CGFloat]
        let dark: Bool
    }

    private var geometry: Geometry?
    private lazy var under = LoomContextInk(document: Self.document)
    private lazy var over = LoomContextInk(document: Self.document)

    func paint(_ next: Geometry) -> (under: LoomContextPaint, over: LoomContextPaint) {
        if next != geometry {
            geometry = next
            func hex(_ color: RGBAColor) -> String {
                let channels = [color.red, color.green, color.blue, color.alpha].map { Int((min(1, max(0, $0)) * 255).rounded()) }
                return "#" + channels.map { String(format: "%02X", $0) }.joined()
            }
            let table: Value = .record([
                "width": .double(next.width), "height": .double(next.height), "border": .double(next.border),
                "headerHeight": .double(next.headerHeight),
                "cells": .list(next.cells.enumerated().map { index, cell in
                    .record(["id": .int(index), "x": .double(cell.rect.minX), "y": .double(cell.rect.minY),
                             "w": .double(cell.rect.width), "h": .double(cell.rect.height), "color": .string(hex(cell.color))])
                }),
                "verticals": .list(next.verticals.enumerated().map { .record(["id": .int($0), "x": .double($1)]) }),
                "horizontals": .list(next.horizontals.enumerated().map { .record(["id": .int($0), "y": .double($1)]) }),
            ])
            let size = CGSize(width: ceil(next.width) + 1, height: ceil(next.height) + 1)
            let theme = next.dark ? LoomTheme.dark : LoomTheme.light
            under.prepare(state: ["over": .bool(false), "table": table], size: size, theme: theme)
            over.prepare(state: ["over": .bool(true), "table": table], size: size, theme: theme)
        }
        return (.prepared(under), .prepared(over))
    }
}

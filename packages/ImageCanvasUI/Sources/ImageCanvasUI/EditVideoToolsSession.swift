import AppAnalytics
import Foundation
import CoreImage
import InputDataUI
import LoomCore
import LoomUI

final class EditVideoToolsSession {
    private let still: CGImage
    private let spec: EditVideoRenderSpec
    private let enhance: [CIFilter]
    private(set) var currentImage: CGImage?

    init(still: CGImage, spec: EditVideoRenderSpec) {
        self.still = Self.downscaled(still, maxSide: 1280)
        self.spec = spec
        self.enhance = CIImage(cgImage: self.still).autoAdjustmentFilters(options: [.redEye: false])
        render(tools: spec.tools, tint: spec.tint, original: false)
    }

    private static func downscaled(_ image: CGImage, maxSide: CGFloat) -> CGImage {
        let side = CGFloat(max(image.width, image.height))
        guard side > maxSide else { return image }
        let scale = maxSide / side
        let scaled = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return EditVideoRenderer.context.createCGImage(scaled, from: scaled.extent) ?? image
    }

    func render(tools: [EditVideoTool: Int], tint: EditVideoTint, original: Bool) {
        var current = spec
        current.tools = original ? [:] : tools
        current.tint = original ? EditVideoTint() : tint
        let output = EditVideoRenderer.render(CIImage(cgImage: still), spec: current, enhance: enhance, outputSize: nil)
        if let image = EditVideoRenderer.context.createCGImage(output, from: output.extent) {
            currentImage = image
        }
    }

    static func color(_ value: Value?) -> UInt32? {
        value?.asString.flatMap { $0 == "none" ? nil : UInt32($0, radix: 16) }
    }

    static func tools(_ value: Value?) -> [EditVideoTool: Int] {
        guard case let .record(record)? = value else { return [:] }
        return Dictionary(uniqueKeysWithValues: EditVideoTool.allCases.compactMap { tool in
            record[tool.rawValue]?.asInt.map { (tool, $0) }
        })
    }

    static func tint(_ value: Value?) -> EditVideoTint {
        var tint = EditVideoTint()
        guard case let .record(record)? = value else { return tint }
        tint.shadowsColor = color(record["shadowsColor"])
        tint.shadowsIntensity = record["shadowsIntensity"]?.asInt ?? tint.shadowsIntensity
        tint.highlightsColor = color(record["highlightsColor"])
        tint.highlightsIntensity = record["highlightsIntensity"]?.asInt ?? tint.highlightsIntensity
        return tint
    }

    static func value(_ tools: [EditVideoTool: Int]) -> Value {
        .record(Dictionary(uniqueKeysWithValues: EditVideoTool.allCases.map { ($0.rawValue, .int(tools[$0] ?? 0)) }))
    }

    static func value(_ tint: EditVideoTint) -> Value {
        func hex(_ color: UInt32?) -> Value { .string(color.map { String(format: "%06x", $0) } ?? "none") }
        return ["shadowsColor": hex(tint.shadowsColor), "shadowsIntensity": .int(tint.shadowsIntensity),
                "highlightsColor": hex(tint.highlightsColor), "highlightsIntensity": .int(tint.highlightsIntensity)]
    }

    static func make(still: CGImage, spec: EditVideoRenderSpec, analyticsContext: AnalyticsContext?, size: NSSize? = nil, completion: @escaping ([EditVideoTool: Int], EditVideoTint) -> Void) -> LoomScreenConfiguration {
        let session = EditVideoToolsSession(still: still, spec: spec)
        let preview = session.currentImage ?? still
        return EditVideoWindowAttachment.preview(
            images: LoomClosureImageSource(prefix: "videoTools:preview") { _ in session.currentImage }, size: size, analyticsContext: analyticsContext,
            state: ["previewWidth": .int(preview.width), "previewHeight": .int(preview.height),
                    "tools": value(spec.tools), "tint": value(spec.tint)],
            render: { value in
                guard case let .record(r) = value else { return }
                session.render(tools: tools(r["tools"]), tint: tint(r["tint"]), original: r["original"]?.isTruthy == true)
            },
            onResult: { result in
                guard case let .record(r) = result else { return }
                completion(tools(r["tools"]).filter { $0.value != 0 }, tint(r["tint"]))
            }
        )
    }
}

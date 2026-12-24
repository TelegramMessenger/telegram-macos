import Foundation; import PlatformServices
import InputDataUI
import LoomCore
import LoomUI

final class EditVideoToolsSession {
    private let still: LoomPixelImage
    private let spec: EditVideoRenderSpec
    private let enhance: PlatformPictureEnhancer?
    private(set) var currentImage: LoomPixelImage?

    init(still: LoomPixelImage, spec: EditVideoRenderSpec) {
        self.still = Self.downscaled(still, maxSide: 1280)
        self.spec = spec
        self.enhance = EditVideoRenderer.picture(self.still).enhancer()
        render(tools: spec.tools, tint: spec.tint, original: false)
    }

    private static func downscaled(_ image: LoomPixelImage, maxSide: CGFloat) -> LoomPixelImage {
        let side = CGFloat(max(image.width, image.height))
        guard side > maxSide else { return image }
        let scale = maxSide / side
        let scaled = EditVideoRenderer.picture(image).transformed(by: AffineTransform(scale: scale))
        return EditVideoRenderer.renderer.image(scaled, in: scaled.extent)?.cgImage ?? image
    }

    func render(tools: [EditVideoTool: Int], tint: EditVideoTint, original: Bool) {
        var current = spec
        current.tools = original ? [:] : tools
        current.tint = original ? EditVideoTint() : tint
        let output = EditVideoRenderer.render(EditVideoRenderer.picture(still), spec: current, enhance: enhance, outputSize: nil)
        if let image = EditVideoRenderer.renderer.image(output, in: output.extent)?.cgImage {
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

    static func preview(_ still: LoomPixelImage, spec: EditVideoRenderSpec, completion: @escaping ([EditVideoTool: Int], EditVideoTint) -> Void) -> EditVideoPreview {
        let session = EditVideoToolsSession(still: still, spec: spec)
        let preview = session.currentImage ?? still
        return EditVideoPreview(images: LoomClosureImageSource(prefix: "videoTools:preview") { _ in session.currentImage },
            state: ["previewWidth": .int(preview.width), "previewHeight": .int(preview.height), "tools": value(spec.tools), "tint": value(spec.tint)],
            render: { value in
                guard case let .record(r) = value else { return }
                session.render(tools: tools(r["tools"]), tint: tint(r["tint"]), original: r["original"]?.isTruthy == true)
            }) { result in
            guard case let .record(r) = result else { return }
            completion(tools(r["tools"]).filter { $0.value != 0 }, tint(r["tint"]))
        }
    }
}

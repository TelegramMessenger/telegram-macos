import AppKit
import CoreText

precondition(CommandLine.arguments.count == 2)
let width = 1400
let height = 900
let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.setFillColor(CGColor(gray: 1, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: width, height: height))
context.setFillColor(CGColor(gray: 0.88, alpha: 1))
context.fill(CGRect(x: 60, y: 410, width: 280, height: 360))
context.setFillColor(CGColor(gray: 0.65, alpha: 1))
context.fillEllipse(in: CGRect(x: 145, y: 590, width: 110, height: 130))
context.fillEllipse(in: CGRect(x: 100, y: 420, width: 200, height: 190))
for (text, size, x, y) in [("PASSPORT SPECIMEN", 44.0, 390, 750), ("NOT A VALID DOCUMENT", 26.0, 390, 690), ("ERIKSSON", 32.0, 390, 610), ("ANNA MARIA", 32.0, 390, 550), ("UTOPIA   999999999", 28.0, 390, 480), ("DATE OF BIRTH 02 FEB 1990", 26.0, 60, 350)] {
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black]))
    context.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(line, context)
}
let font = NSFont(name: "Menlo-Regular", size: 36)!
let lines = ["P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<", "9999999997UTO9002029F2902027<<<<<<<<<<<<<<00"]
for (row, line) in lines.enumerated() {
    for (column, character) in line.enumerated() {
        let glyph = CTLineCreateWithAttributedString(NSAttributedString(string: String(character), attributes: [.font: font, .foregroundColor: NSColor.black]))
        context.textPosition = CGPoint(x: 60 + column * 28, y: 180 - row * 70)
        CTLineDraw(glyph, context)
    }
}
let image = context.makeImage()!
let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

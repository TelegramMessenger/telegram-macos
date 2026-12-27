import Foundation

func number(_ word: Substring) -> CGFloat { CGFloat(Double(bitPattern: UInt64(word, radix: 16)!)) }
func bits(_ value: CGFloat) -> String { value.isNaN ? "nan" : String(Double(value).bitPattern, radix: 16) }

while let line = readLine() {
    var words = line.split(separator: " ")[...]
    func next() -> Substring { words.removeFirst() }
    if next() == "n" {
        let count = Int(next())!
        let point = CGPoint(x: number(next()), y: number(next()))
        var frames: [CGRect] = []
        for _ in 0..<count {
            let origin = CGPoint(x: number(next()), y: number(next()))
            frames.append(CGRect(origin: origin, size: CGSize(width: number(next()), height: number(next()))))
        }
        print(ButtonRowLayout.nearestIndex(to: point, in: frames) ?? -1)
        continue
    }
    let count = Int(next())!
    let alignments: [ButtonRowLayout.Alignment] = [.justify, .left, .center, .right]
    let alignment = alignments[Int(next())!]
    let isRTL = next() == "1"
    let limit = Int(next())!
    let width = number(next()), height = number(next()), spacing = number(next()), padding = number(next()), minimum = number(next())
    var buttons: [(Bool, CGFloat, CGFloat)] = []
    for _ in 0..<count { buttons.append((next() == "1", number(next()), number(next()))) }
    let layout = ButtonRowLayout(height: height, spacing: spacing, limit: limit, padding: padding, minimumPadding: minimum)
    let result = layout.pack(count: count, alignment: alignment, width: width, isRTL: isRTL,
        style: { (buttons[$0].0, buttons[$0].1) },
        measure: { index, available, inset in
            let wanted = buttons[index].2 + 2 * inset
            return ("\(index):\(bits(available)):\(bits(inset))", available < wanted ? available : wanted, wanted > available)
        })
    var out = bits(result.totalHeight)
    for attachment in result.attachments { out += " " + attachment }
    for frame in result.frames { out += " \(bits(frame.origin.x)) \(bits(frame.origin.y)) \(bits(frame.size.width)) \(bits(frame.size.height))" }
    print(out)
}

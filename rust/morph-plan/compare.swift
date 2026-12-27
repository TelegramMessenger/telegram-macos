import Foundation

func bits(_ values: [Double]) -> String {
    values.map { $0.isNaN ? " nan" : " " + String($0.bitPattern, radix: 16) }.joined()
}

while let line = readLine() {
    let words = line.split(separator: " ")
    let kind = words[0]
    let numbers: [Double] = words.dropFirst().map { Double(bitPattern: UInt64($0, radix: 16)!) }
    if kind == "s" {
        let spring = MorphSpring(omega: numbers[0], damping: numbers[1])
        let solved = spring.solve(numbers[2], displacement: numbers[3], velocity: numbers[4])
        let settled: Double = spring.settlingTime(displacement: numbers[3], velocity: numbers[4], tolerance: numbers[5])
        print(bits([solved.x, solved.v, settled]))
        continue
    }
    func part(_ at: Int) -> MorphState {
        MorphState(center: CGPoint(x: numbers[at], y: numbers[at + 1]), size: CGSize(width: numbers[at + 2], height: numbers[at + 3]),
                   roundness: numbers[at + 4], openness: numbers[at + 5])
    }
    let rect = CGRect(origin: CGPoint(x: numbers[0], y: numbers[1]), size: CGSize(width: numbers[2], height: numbers[3]))
    let from: MorphState = kind == "r" ? MorphState(rect: rect, cornerRadius: numbers[4], openness: numbers[5]) : part(0)
    let plan = MorphPlan(from: from, to: part(6), velocity: part(12), expanding: numbers[18] > 0)
    let t: Double = numbers[19]
    var out = bits(from.values)
    out += bits([plan.duration])
    out += bits(plan.state(at: t).values)
    out += bits(plan.velocity(at: t).values)
    let shape = plan.state(at: t).rect
    let radius: Double = Double(plan.state(at: t).cornerRadius)
    out += bits([Double(shape.origin.x), Double(shape.origin.y), Double(shape.size.width), Double(shape.size.height), radius])
    let times = plan.times
    out += bits([Double(times.count), times[times.count - 1], times[times.count / 2]])
    print(out)
}

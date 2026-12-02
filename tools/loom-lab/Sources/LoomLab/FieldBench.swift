import AppKit
import LoomCompiler
import LoomCore

enum FieldBench {
    static func time(_ reps: Int, _ body: () -> Void) -> Double {
        var samples: [Double] = []
        for _ in 0..<reps {
            let t0 = CACurrentMediaTime()
            body()
            samples.append((CACurrentMediaTime() - t0) * 1000)
        }
        return Bench.median(samples)
    }

    static func hostOnly(rows: Int) {
        let dict = time(9) {
            _ = (0..<rows).map { i -> Value in .record(["id": .int(i), "name": .string("Contact number \(i)"), "online": .bool(i % 2 == 0), "letter": .string(i % 26 == 0 ? "A" : "U"), "tint": .int(i % 3), "status": .string("x")]) }
        }
        let literal = time(9) {
            _ = (0..<rows).map { i -> Value in ["id": .int(i), "name": .string("Contact number \(i)"), "online": .bool(i % 2 == 0), "letter": .string(i % 26 == 0 ? "A" : "U"), "tint": .int(i % 3), "status": .string("x")] }
        }
        let unsorted = LoomShape.builder(["id", "name", "online", "letter", "tint", "status"])
        let sorted = LoomShape.builder(["id", "letter", "name", "online", "status", "tint"])
        let b1 = time(9) {
            _ = (0..<rows).map { i -> Value in unsorted.make(.int(i), .string("Contact number \(i)"), .bool(i % 2 == 0), .string(i % 26 == 0 ? "A" : "U"), .int(i % 3), .string("x")) }
        }
        let b2 = time(9) {
            _ = (0..<rows).map { i -> Value in sorted.make(.int(i), .string(i % 26 == 0 ? "A" : "U"), .string("Contact number \(i)"), .bool(i % 2 == 0), .string("x"), .int(i % 3)) }
        }
        print(String(format: "host %d records: dictionary %.2f ms, literal %.2f ms, builder %.2f ms, sorted builder %.2f ms", rows, dict, literal, b1, b2))
    }

    static func run(rows: Int) {
        let m0 = footprintMB()
        let items: [Value] = (0..<rows).map { i in
            .record(["id": .int(i), "name": .string("Contact number \(i)"), "online": .bool(i % 2 == 0), "letter": .string(i % 26 == 0 ? "A" : "U"), "tint": .int(i % 3), "n": .int(i % 7)])
        }
        let extra: [Value] = (0..<100_000).map { i in .record(["a": .int(i), "b": .int(i * 2), "c": .bool(i % 2 == 0)]) }
        let memory = footprintMB() - m0
        let fast = Expr(code: [.local(0), .field("name")])
        let full = Expr(code: [.local(0), .field("n"), .local(0), .field("tint"), .binary(.add), .push(.int(1)), .binary(.add)])
        var sink = 0
        let fastMs = time(15) {
            for item in items { if case .string = VM.eval(fast, slots: [], locals: [item], env: nil) { sink += 1 } }
        }
        let fullMs = time(15) {
            for item in items { if case let .int(n) = VM.eval(full, slots: [], locals: [item], env: nil) { sink += n } }
        }
        let doc = try! LoomCompiler.compile("""
        state items = []
        state total = 0
        on calc() { total = sum(map(filter(items, it => it.online), it => it.n * 2)) + count(sortBy(items, it => it.tint)) }
        Text("\\(total)")
        """)
        let runtime = LoomRuntime(document: doc, initialState: ["items": .list(items)])
        _ = runtime.root
        let lambdaMs = time(9) { runtime.handle("calc") }
        var changed = items
        changed[rows / 2] = .record(["id": .int(rows / 2), "name": .string("changed"), "online": .bool(true), "letter": .string("U"), "tint": .int(0), "n": .int(1)])
        let copy = items.map { v -> Value in
            guard case let .record(r) = v else { return v }
            return .record(r)
        }
        let fresh: [Value] = (0..<rows).map { i in
            .record(["id": .int(i), "name": .string("Contact number \(i)"), "online": .bool(i % 2 == 0), "letter": .string(i % 26 == 0 ? "A" : "U"), "tint": .int(i % 3), "n": .int(i % 7)])
        }
        let freshMs = time(15) { sink += Value.list(items) == Value.list(fresh) ? 1 : 0 }
        let equalMs = time(15) { sink += (Value.list(items) == Value.list(copy) ? 1 : 0) + (Value.list(items) == Value.list(changed) ? 1 : 0) }
        let hashMs = time(9) { sink += Set(items).count }
        print(String(format: "rows %d: field fast %.3f ms, VM 2 fields %.3f ms, map/filter/sortBy %.3f ms, fresh list equality %.3f ms, shared list equality x2 %.3f ms, hash set %.3f ms, memory %.1f MB for %d + 100000 records (sink %d, extra %d)", rows, fastMs, fullMs, lambdaMs, freshMs, equalMs, hashMs, memory, rows, sink & 1, extra.count))
    }
}

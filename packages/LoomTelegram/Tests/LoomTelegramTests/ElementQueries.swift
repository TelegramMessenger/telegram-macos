import XCTest
@testable import LoomCore

func find(_ runtime: LoomRustSession, _ id: String) -> Element? {
    var found: Element?
    func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
    visit(runtime.root)
    return found
}

extension Value {
    func field(_ name: String) -> Value? {
        if case let .record(fields) = self { return fields[name] }
        return nil
    }
}

func texts(_ runtime: LoomRustSession) -> [String] {
    var out: [String] = []
    func visit(_ e: Element) { if !e.style.text.isEmpty { out.append(e.style.text) }; e.children.forEach(visit) }
    visit(runtime.root)
    return out
}

func tap(_ runtime: LoomRustSession, _ id: String) throws {
    let element = try XCTUnwrap(find(runtime, id), id)
    runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
    _ = runtime.flush()
}

func absolute(_ e: Element) -> CGRect {
    var r = e.frame
    var p = e.parent
    while let x = p { r = r.offsetBy(dx: x.frame.minX, dy: x.frame.minY); p = x.parent }
    return r
}

import XCTest
@testable import LoomCore

func find(_ runtime: LoomRustSession, _ id: String) -> Element? {
    var found: Element?
    func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
    visit(runtime.root)
    return found
}

func tap(_ runtime: LoomRustSession, _ id: String) throws {
    let element = try XCTUnwrap(find(runtime, id), id)
    runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
    _ = runtime.flush()
}

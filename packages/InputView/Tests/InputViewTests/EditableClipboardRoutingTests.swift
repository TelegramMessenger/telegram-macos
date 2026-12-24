import XCTest
@testable import InputView
@testable import ChatInputText

final class EditableClipboardRoutingTests: XCTestCase {
    func testRoutingMatchesNativeCallbackOrderForAllTypeAndImporterFacts() throws {
        let routing = try XCTUnwrap(EditableClipboardRouting())

        for pasteCommand in [false, true] {
            for hasRichType in [false, true] {
                for hasImage in [false, true] {
                    for importerReply: Bool? in [nil, false, true] {
                        var calls: [String] = []
                        let offer: (() -> Bool)? = importerReply.map { reply in
                            {
                                calls.append("import")
                                return reply
                            }
                        }
                        let outcome = routing.handle(pasteCommand: pasteCommand, hasRichType: hasRichType, offerImport: offer, checkImage: {
                            calls.append("image")
                            return hasImage
                        }, insertPlain: {
                            calls.append("plain")
                        })

                        let expected: (Bool?, [String])
                        if hasRichType {
                            let importCalls = importerReply == nil ? [] : ["import"]
                            expected = (true, importerReply == true ? importCalls : importCalls + ["plain"])
                        } else if let importerReply {
                            if pasteCommand {
                                expected = (importerReply ? true : nil, ["import"])
                            } else {
                                expected = hasImage ? (importerReply, ["image", "import"]) : (nil, ["image"])
                            }
                        } else {
                            expected = (nil, [])
                        }
                        XCTAssertEqual(calls, expected.1)
                        XCTAssertEqual(outcome, expected.0)
                    }
                }
            }
        }
    }

    func testReentrantImporterDoesNotChangeOuterRichFallback() throws {
        let routing = try XCTUnwrap(EditableClipboardRouting())
        var calls: [String] = []
        let outer = routing.handle(pasteCommand: true, hasRichType: true, offerImport: {
            calls.append("outer import")
            let nested = routing.handle(pasteCommand: false, hasRichType: false, offerImport: {
                calls.append("nested import")
                return false
            }, checkImage: {
                calls.append("nested image")
                return true
            }, insertPlain: {
                XCTFail("A rejected image read must finish without reading plain text")
            })
            XCTAssertEqual(nested, false)
            return false
        }, checkImage: {
            XCTFail("A rich paste must reach import before any other type check")
            return true
        }, insertPlain: {
            calls.append("outer plain")
        })
        XCTAssertEqual(outer, true)
        XCTAssertEqual(calls, ["outer import", "nested image", "nested import", "outer plain"])
    }
}

import XCTest
import AppKit
import TGUIKit
import TelegramTheme
@testable import ChatUI

final class ChatActivityToolStepTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    static let input = "{\n  \"background\" : false,\n  \"command\" : \"uname -sr; ls /etc | head -3\",\n  \"timeout\" : 10,\n  \"workdir\" : \"/home/hermes\"\n}"
    static let output = "{\"output\": \"Linux 6.12.113+deb13-arm64\\nX11\\nadduser.conf\\nalternatives\", \"exit_code\": 0, \"error\": null}"

    private func step(expanded: Bool, width: CGFloat, output: String = ChatActivityToolStepTests.output) -> ChatActivityRowItem.StepLayout {
        let title = TextViewLayout(.initialize(string: "Terminal  uname -sr; ls /etc", color: theme.colors.text, font: .normal(.short)), maximumNumberOfLines: 1, truncationType: .end)
        title.measure(width: width - ChatActivityRowItem.textInset - 22 - ChatActivityRowItem.stepTrailing - 14)
        let input = expanded ? ChatActivityRowItem.ioLayout(ChatActivityToolStepTests.input, theme: theme) : nil
        let result = expanded ? ChatActivityRowItem.ioLayout(output, theme: theme) : nil
        input?.measure(width: ChatActivityRowItem.ioWidth(width))
        result?.measure(width: ChatActivityRowItem.ioWidth(width))
        return ChatActivityRowItem.StepLayout(title: title, icon: "⌨️", key: "1|Terminal", hasIO: true, expanded: expanded, input: input, output: result)
    }

    private func render(_ layout: ChatActivityRowItem.StepLayout, width: CGFloat) -> ChatActivityStepView {
        let view = ChatActivityStepView(frame: NSMakeRect(0, 0, width - ChatActivityRowItem.textInset, ChatActivityRowItem.height(of: layout)))
        view.update(icon: layout.icon, step: layout, time: "2s", finished: true, animated: false)
        view.layout()
        view.input?.layout()
        view.output?.layout()
        return view
    }

    func testExpandedStepShowsInputAndOutputWithoutOverlap() throws {
        let width: CGFloat = 440
        let collapsed = render(step(expanded: false, width: width), width: width)
        XCTAssertNil(collapsed.input)
        XCTAssertNil(collapsed.output)
        XCTAssertEqual(collapsed.frame.height, ChatActivityRowItem.stepHeight)

        let layout = step(expanded: true, width: width)
        let view = render(layout, width: width)
        let input = try XCTUnwrap(view.input)
        let output = try XCTUnwrap(view.output)
        XCTAssertGreaterThanOrEqual(input.frame.minY, ChatActivityRowItem.stepHeight, "details start below the step title")
        XCTAssertLessThanOrEqual(input.frame.maxY, output.frame.minY, "input and output never overlap")
        XCTAssertLessThanOrEqual(output.frame.maxY, view.frame.height, "the row is tall enough for both blocks")
        XCTAssertLessThanOrEqual(input.frame.maxX, view.frame.width)
        for block in [input, output] {
            XCTAssertLessThanOrEqual(block.text.frame.maxX, block.box.frame.maxX, "code fits inside its box")
            XCTAssertLessThanOrEqual(block.text.frame.maxY, block.box.frame.maxY + 0.5)
        }
        XCTAssertTrue(layout.input?.attributedString.string.contains("uname -sr") == true)
        XCTAssertTrue(layout.output?.attributedString.string.contains("Linux 6.12") == true)

        let huge = step(expanded: true, width: width, output: (1...200).map { "line \($0)" }.joined(separator: "\n"))
        XCTAssertLessThanOrEqual(huge.output?.layoutSize.height ?? 0, CGFloat(ChatActivityRowItem.ioMaxLines + 1) * 16, "long outputs are clipped to a readable height")

        let pane = View(frame: NSMakeRect(0, 0, view.frame.width + 24, view.frame.height + 24))
        pane.backgroundColor = theme.colors.background
        view.setFrameOrigin(NSMakePoint(12, 12))
        pane.addSubview(view)
        let rep = try XCTUnwrap(pane.bitmapImageRepForCachingDisplay(in: pane.bounds))
        pane.cacheDisplay(in: pane.bounds, to: rep)
        if let path = ProcessInfo.processInfo.environment["ACTIVITY_SNAPSHOT"], let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: path))
        }
    }
}

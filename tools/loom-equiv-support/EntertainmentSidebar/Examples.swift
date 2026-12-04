import LoomCore
@testable import EntertainmentSidebarFixture

func entertainmentSidebarExamples() -> [ScreenExample] {
    func example(_ name: String, permission: Value, eligible: Bool, macOS26: Bool) -> ScreenExample {
        ScreenExample(name: name, state: sidebarState(macOS26: macOS26), functions: ["entertainmentSidebar.canSendMessages": permission],
                      events: ["checkAvailability": [.bool(eligible)], "paneWillAppear": [false], "paneDidAppear": [true],
                               "paneWillDisappear": [true], "paneDidDisappear": [false]], observedSlots: ["canShow"])
    }

    return [
        example("Permission pending", permission: .null, eligible: true, macOS26: true),
        example("Permission denied on earlier macOS", permission: false, eligible: true, macOS26: false),
        example("Eligible chat or topic", permission: true, eligible: true, macOS26: true),
        example("Ineligible chat mode", permission: true, eligible: false, macOS26: true),
        example("Eligible chat on earlier macOS", permission: true, eligible: true, macOS26: false),
    ]
}

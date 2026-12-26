import AppKit
import XCTest

final class SystemSettingsTests: XCTestCase {
    private let host = XCUIApplication(bundleIdentifier: "org.telegram.FocusSettingsCI")
    private let settings = XCUIApplication(bundleIdentifier: "com.apple.systempreferences")
    private var activeParameter = ""
    private let parameters = ["Accounts", "Folders", "Chats"]
    private let titles = ["Accounts": "Focus CI Account", "Folders": "Focus CI Folder", "Chats": "Focus CI Chat"]

    override func setUpWithError() throws {
        continueAfterFailure = false
        addUIInterruptionMonitor(withDescription: "Fixture App Group consent") { alert in
            let text = alert.debugDescription
            guard (text.contains("Telegram Focus CI") || text.contains("Telegram Focus Filters")),
                  text.localizedCaseInsensitiveContains("access data from other apps") else { return false }
            let allow = alert.buttons["Allow"]
            guard allow.exists else { return false }
            allow.click()
            return true
        }
        host.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        host.launch()
        XCTAssertTrue(host.buttons["unlock"].waitForExistence(timeout: 30), host.debugDescription)
        assertHostState("Locked")
        settings.terminate()
    }

    override func tearDownWithError() throws {
        record(settings, name: "System Settings final state")
        record(host, name: "Fixture final state")
        settings.terminate()
        host.terminate()
    }

    func testUnlockedCatalogQueries() throws {
        executionTimeAllowance = 180
        unlock()
        try openEditor()
        for parameter in parameters {
            try openPicker(parameter)
            let title = try XCTUnwrap(titles[parameter])
            XCTAssertTrue(catalogItem(title).waitForExistence(timeout: 20), settings.debugDescription)
            try search("No matching Focus fixture")
            let absent = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: catalogItem(title))
            XCTAssertEqual(XCTWaiter.wait(for: [absent], timeout: 10), .completed, settings.debugDescription)
            let field = try pickerSearchField()
            field.typeKey("a", modifierFlags: .command)
            field.typeKey(.delete, modifierFlags: [])
            XCTAssertTrue(catalogItem(title).waitForExistence(timeout: 10), settings.debugDescription)
            try search(title)
            XCTAssertTrue(catalogItem(title).waitForExistence(timeout: 10), settings.debugDescription)
            selectItem(title, for: parameter)
        }
        record(settings, name: "Selected account folder and chat")
    }

    func testLockedCatalogAndUnlockRecovery() throws {
        try openEditor()
        try openPicker("Accounts")
        assertLockedPicker()
        let dismiss = settings.buttons["action-button-1"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10), settings.debugDescription)
        dismiss.click()
        unlock()
        settings.activate()
        try openPicker("Accounts")
        XCTAssertTrue(catalogItem("Focus CI Account").waitForExistence(timeout: 20), settings.debugDescription)
    }

    func testLockingWithAccountPickerAlreadyOpen() throws {
        try assertLockWithOpenPicker("Accounts")
    }

    func testLockingWithFolderPickerAlreadyOpen() throws {
        try assertLockWithOpenPicker("Folders")
    }

    func testLockingWithChatPickerAlreadyOpen() throws {
        try assertLockWithOpenPicker("Chats")
    }

    func testLockingWithSelectedEntitiesInOpenEditor() throws {
        executionTimeAllowance = 180
        unlock()
        try openEditor()
        try selectAllFixtureItems()
        record(settings, name: "Selected catalog items before lock")
        lockWhileEditing()
        let editor = settings.scrollViews.containing(.group, identifier: parameterGroup("Accounts").identifier).firstMatch
        XCTAssertTrue(editor.exists, settings.debugDescription)
        let details = privateDetails(in: editor)
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: details)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 10), .completed, "The open editor retained a selected name or ID.\n\(settings.debugDescription)")
        for parameter in parameters {
            assertOneSelectedItem(in: parameter)
        }
    }

    func testSavedFilterRestoresSelectionsAfterRelaunch() throws {
        executionTimeAllowance = 300
        let name = try saveFixtureFilter()
        print("FOCUS_UI_STEP Relaunching System Settings for \(name)")
        settings.terminate()
        host.activate()
        host.buttons["lock"].click()
        assertHostState("Locked")
        unlock()
        try reopenSavedFilter(name, traceRestore: true)
        for parameter in parameters {
            assertSelectedItem(try XCTUnwrap(titles[parameter]), for: parameter)
        }
        record(settings, name: "Restored system filter selections")
        print("FOCUS_UI_STEP Verified restored account, folder and chat")
    }

    func testSavedFilterReopensLockedAndRecoversAfterUnlock() throws {
        executionTimeAllowance = 300
        let name = try saveFixtureFilter()
        settings.terminate()
        host.activate()
        host.buttons["lock"].click()
        assertHostState("Locked")
        try reopenSavedFilter(name)
        let accounts = parameterGroup("Accounts")
        XCTAssertTrue(accounts.waitForExistence(timeout: 15), settings.debugDescription)
        let editor = settings.scrollViews.containing(.group, identifier: accounts.identifier).firstMatch
        XCTAssertTrue(editor.exists, settings.debugDescription)
        let details = privateDetails(in: editor)
        XCTAssertFalse(details.waitForExistence(timeout: 5), "The reopened locked editor disclosed a name or ID.\n\(settings.debugDescription)")
        for parameter in parameters {
            assertOneSelectedItem(in: parameter)
        }
        record(settings, name: "Saved selections reopened while locked")
        settings.terminate()
        unlock()
        try reopenSavedFilter(name)
        for parameter in parameters {
            assertSelectedItem(try XCTUnwrap(titles[parameter]), for: parameter)
        }
        record(settings, name: "Saved selections recovered after unlock")
    }

    func testSavedFilterSummaryAfterLock() throws {
        executionTimeAllowance = 240
        let name = try saveFixtureFilter()
        record(settings, name: "Saved system filter summary before lock")
        lockWhileEditing()
        defer { unlock() }
        print("FOCUS_UI_STEP Waiting ten seconds with the saved summary open in \(name)")
        Thread.sleep(forTimeInterval: 10)
        print("FOCUS_UI_STEP Reading locked Focus window snapshot")
        let window = try settings.windows["main"].snapshot()
        XCTAssertEqual(window.title, name)
        var elements: [any XCUIElementSnapshot] = [window]
        var foundFilter = false
        var disclosed: [String] = []
        while let element = elements.popLast() {
            if element.elementType == .button && element.label.hasPrefix("Filter Telegram") {
                foundFilter = true
            }
            let value = element.value as? String ?? (element.value as? NSNumber)?.stringValue ?? ""
            for text in [element.label, value] where privateDetailsText.contains(where: { text.contains($0) }) {
                disclosed.append(text)
            }
            elements.append(contentsOf: element.children)
        }
        XCTAssertTrue(foundFilter, "The saved filter row disappeared while its summary was being checked.")
        XCTAssertTrue(disclosed.isEmpty, "The saved filter summary retained a catalog name or ID: \(disclosed)")
        print("FOCUS_UI_STEP Inspected the saved summary after lock")
    }

    private func reopenSavedFilter(_ name: String, traceRestore: Bool = false) throws {
        try openFocusSettings()
        openFixtureFocus(name)
        XCTAssertTrue(savedFilterButton.waitForExistence(timeout: 15), settings.debugDescription)
        print("FOCUS_UI_STEP Reopening saved filter in \(name)")
        if traceRestore {
            print("FOCUS_UI_RESTORE_EPOCH \(Int(Date().timeIntervalSince1970))")
        }
        savedFilterButton.click()
    }

    private func saveFixtureFilter() throws -> String {
        unlock()
        let name = "Telegram CI " + String(UUID().uuidString.prefix(8))
        try openFocusSettings()
        XCTAssertFalse(element(name, in: settings).exists, settings.debugDescription)
        clickContaining("Add Focus", in: settings)
        clickContaining("Custom", in: settings)
        let nameField = settings.sheets.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 10), settings.debugDescription)
        XCTAssertEqual(settings.sheets.textFields.count, 1, settings.debugDescription)
        nameField.click()
        nameField.typeKey("a", modifierFlags: .command)
        nameField.typeText(name)
        click("OK", in: settings)
        waitForSheetsToClose()
        openFixtureFocus(name)
        openFilterEditor()
        try selectAllFixtureItems()
        let add = settings.sheets.buttons.matching(textPredicate("Add")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10) && add.isEnabled, settings.debugDescription)
        print("FOCUS_UI_STEP Saving all three selections in \(name)")
        add.click()
        waitForSheetsToClose()
        XCTAssertTrue(savedFilterButton.waitForExistence(timeout: 15), settings.debugDescription)
        print("FOCUS_UI_STEP Filter saved in \(name)")
        return name
    }

    private var savedFilterButton: XCUIElement {
        settings.windows["main"].buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Filter Telegram")).firstMatch
    }

    private func openFixtureFocus(_ name: String) {
        let detailWindow = settings.windows.matching(NSPredicate(format: "title == %@", name)).firstMatch
        if !detailWindow.exists {
            click(name, in: settings)
        }
        XCTAssertTrue(detailWindow.waitForExistence(timeout: 15), settings.debugDescription)
    }

    private func waitForSheetsToClose() {
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: settings.sheets.firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 15), .completed, settings.debugDescription)
    }

    private func selectAllFixtureItems() throws {
        for parameter in parameters {
            try openPicker(parameter)
            let title = try XCTUnwrap(titles[parameter])
            XCTAssertTrue(catalogItem(title).waitForExistence(timeout: 20), settings.debugDescription)
            selectItem(title, for: parameter)
        }
    }

    private func assertLockWithOpenPicker(_ parameter: String) throws {
        unlock()
        try openEditor()
        try openPicker(parameter)
        let title = try XCTUnwrap(titles[parameter])
        XCTAssertTrue(catalogItem(title).waitForExistence(timeout: 20), settings.debugDescription)
        record(settings, name: "\(parameter) before lock")
        let searchField = try pickerSearchField()
        XCTAssertTrue(searchField.isHittable, settings.debugDescription)
        lockWhileEditing()
        XCTAssertTrue(searchField.exists && searchField.isHittable, "The existing picker closed instead of redacting its content")
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: privateDetails(in: picker))
        let result = XCTWaiter.wait(for: [hidden], timeout: 10)
        continueAfterFailure = true
        XCTAssertEqual(result, .completed, "System Settings retained a catalog name or ID after Telegram locked.\n\(settings.debugDescription)")
        continueAfterFailure = false
        XCTAssertTrue(searchField.exists && searchField.isHittable, "The picker closed before the locked search")
        try search("Focus CI")
        assertLockedPicker()
    }

    private func selectItem(_ title: String, for parameter: String) {
        catalogItem(title).click()
        closePicker()
        assertSelectedItem(title, for: parameter)
    }

    private func assertSelectedItem(_ title: String, for parameter: String) {
        let selected = parameterGroup(parameter).descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@ OR value BEGINSWITH %@", title, title
        )).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 10), settings.debugDescription)
        assertOneSelectedItem(in: parameter)
    }

    private func assertOneSelectedItem(in parameter: String) {
        XCTAssertTrue(parameterGroup(parameter).staticTexts.matching(textPredicate("1 item")).firstMatch.exists, settings.debugDescription)
    }

    private func lockWhileEditing() {
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("org.telegram.FocusSettingsCI.lock"), object: nil, userInfo: nil, deliverImmediately: true)
        assertHostState("Locked")
        XCTAssertEqual(settings.state, .runningForeground)
    }

    private func unlock() {
        host.activate()
        host.buttons["unlock"].click()
        assertHostState("Unlocked")
    }

    private func assertHostState(_ value: String) {
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: host.staticTexts["status"])
        XCTAssertEqual(XCTWaiter.wait(for: [expected], timeout: 10), .completed, host.debugDescription)
    }

    private func openEditor() throws {
        try openFocusSettings()
        click("Do Not Disturb", in: settings, timeout: 30)
        openFilterEditor()
    }

    private func openFocusSettings() throws {
        settings.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        settings.launch()
        let url = try XCTUnwrap(URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension"))
        XCTAssertTrue(NSWorkspace.shared.open(url))
        settings.activate()
    }

    private func openFilterEditor() {
        clickContaining("Add Filter", in: settings)
        clickContaining("Telegram Focus CI", in: settings)
        XCTAssertTrue(element("Accounts", in: settings).waitForExistence(timeout: 20), settings.debugDescription)
        record(settings, name: "Focus filter editor")
    }

    private func openPicker(_ parameter: String) throws {
        activeParameter = parameter
        let group = parameterGroup(parameter)
        let add = group.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Add New Item")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 15), settings.debugDescription)
        let editor = settings.scrollViews.containing(.group, identifier: group.identifier).firstMatch
        XCTAssertTrue(editor.exists, settings.debugDescription)
        if !editor.frame.contains(add.frame) {
            let margin = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.5))
            margin.scroll(byDeltaX: 0, deltaY: editor.frame.midY - add.frame.midY)
        }
        XCTAssertTrue(editor.frame.contains(add.frame) && add.isHittable, settings.debugDescription)
        add.click()
        record(settings, name: "\(parameter) picker")
    }

    private func search(_ text: String) throws {
        let field = try pickerSearchField()
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
    }

    private var picker: XCUIElement {
        parameterGroup(activeParameter).popovers.firstMatch
    }

    private func pickerSearchField() throws -> XCUIElement {
        let field = picker.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), settings.debugDescription)
        XCTAssertEqual(picker.searchFields.count, 1, settings.debugDescription)
        XCTAssertTrue(field.isHittable, settings.debugDescription)
        return field
    }

    private func closePicker() {
        if picker.exists {
            settings.typeKey(.escape, modifierFlags: [])
        }
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: picker)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 10), .completed, settings.debugDescription)
    }

    private func parameterGroup(_ parameter: String) -> XCUIElement {
        settings.groups["focusConfiguration." + parameter.lowercased()]
    }

    private func catalogItem(_ title: String) -> XCUIElement {
        picker.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func textPredicate(_ title: String) -> NSPredicate {
        NSPredicate(format: "label == %@ OR value == %@", title, title)
    }

    private var privateDetailsText: [String] { Array(titles.values) + ["1042", "1043", "1044"] }

    private func privateDetails(in container: XCUIElement) -> XCUIElement {
        let predicates = privateDetailsText.map { NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", $0, $0) }
        return container.descendants(matching: .any).matching(NSCompoundPredicate(orPredicateWithSubpredicates: predicates)).firstMatch
    }

    private func assertLockedPicker() {
        let locked = settings.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", "Open and unlock Telegram", "Open and unlock Telegram")).firstMatch
        XCTAssertTrue(locked.waitForExistence(timeout: 15), settings.debugDescription)
        XCTAssertFalse(privateDetails(in: picker).exists, "Locked picker disclosed a catalog name or ID")
        record(settings, name: "Locked picker")
    }

    private func element(_ title: String, in application: XCUIApplication) -> XCUIElement {
        application.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ OR identifier == %@ OR value == %@", title, title, title
        )).firstMatch
    }

    private func click(_ title: String, in application: XCUIApplication, timeout: TimeInterval = 20) {
        let target = element(title, in: application)
        XCTAssertTrue(target.waitForExistence(timeout: timeout), application.debugDescription)
        target.click()
    }

    private func clickContaining(_ title: String, in application: XCUIApplication) {
        let target = application.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", title)).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 20), application.debugDescription)
        target.click()
    }

    private func record(_ application: XCUIApplication, name: String) {
        let tree = XCTAttachment(string: application.debugDescription)
        tree.name = name + " accessibility tree"
        tree.lifetime = .keepAlways
        add(tree)
        guard application.state != .notRunning else { return }
        let screenshot = XCTAttachment(screenshot: application.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
        print("FOCUS_UI_STATE \(name)\n\(application.debugDescription)")
    }
}

import XCTest

/// Drives the running app on its synthetic demo vault. These tests take over the keyboard while they run.
@MainActor
final class MarginUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--demo"]
        app.launch()
        XCTAssertTrue(note.waitForExistence(timeout: 10))
    }

    override func tearDown() async throws { app.terminate() }

    private var note: XCUIElement { app.textViews["Note text"] }

    func testTypingWithoutAClickReachesTheNoteAndSaves() {
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("Typed first")
        XCTAssertTrue((note.value as? String ?? "").hasSuffix("Typed first"))
        app.typeKey("s", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
    }

    func testCreatesANoteFromTheKeyboard() {
        app.typeKey("n", modifierFlags: .command)
        app.typeKey("a", modifierFlags: .command)
        app.typeText("From the keyboard\r")
        app.typeText("Body")
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, "Body")
    }

    func testEscapeClosesActionsBeforeThePanel() {
        app.typeKey("k", modifierFlags: .command)
        app.typeText("wiki")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(note.exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
    }
}

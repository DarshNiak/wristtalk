import XCTest

/// Needs the test server that .github/workflows/simulator.yml starts.
final class WristTalkUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(token: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_SERVER"] = env["SERVER"]
        if let token { app.launchEnvironment["TEST_TOKEN"] = token }
        app.launch()
        return app
    }

    /// Accepts permission prompts, which belong to the system and not the app.
    @MainActor
    private func allowPrompts(_ app: XCUIApplication, wait: TimeInterval = 5) {
        let system = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
        for owner in [system, app] {
            let allow = owner.buttons["Allow"].firstMatch
            if allow.waitForExistence(timeout: wait) {
                // Long prompts need scrolling before the button can be tapped.
                for _ in 0..<4 where !allow.isHittable { owner.swipeUp() }
                allow.tap()
                return
            }
        }
    }

    @MainActor
    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    @MainActor
    func testFriendsAndTalk() throws {
        let app = launch(token: try XCTUnwrap(env["ANN"]))
        allowPrompts(app)
        let friend = app.buttons["Bo"]
        XCTAssertTrue(friend.waitForExistence(timeout: 20), app.debugDescription)
        shot("friends")

        app.buttons["Add friend"].tap()
        XCTAssertTrue(app.staticTexts["Your code"].waitForExistence(timeout: 10))
        shot("add-friend")
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(friend.waitForExistence(timeout: 10))
        friend.tap()
        allowPrompts(app)
        let talk = app.descendants(matching: .any)["Hold to talk"].firstMatch
        XCTAssertTrue(talk.waitForExistence(timeout: 10), app.debugDescription)
        shot("talk")
        talk.press(forDuration: 3)
        let sent = app.staticTexts["Sent"].waitForExistence(timeout: 10)
        shot("after-talking")
        XCTAssertTrue(sent, app.debugDescription)
    }

    @MainActor
    func testSignUp() {
        let app = launch(token: nil)
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 20), app.debugDescription)
        shot("sign-up")
        name.tap()
        sleep(2)
        shot("keyboard")
        app.typeText("Cy")
        let done = app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 5) { done.tap() }
        shot("name-typed")
        app.buttons["Start"].tap()
        allowPrompts(app)
        XCTAssertTrue(app.buttons["Add friend"].waitForExistence(timeout: 15), app.debugDescription)
        shot("signed-up")
    }
}

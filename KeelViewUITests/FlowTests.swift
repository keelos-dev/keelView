import XCTest

/// Run by tools/test.sh, which starts the test servers (tools/testserver.sh) and passes the pairing code.
@MainActor
final class FlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment = [
            "KV_HOST": "127.0.0.1:4450", "KV_SHARE": "photos", "KV_FOLDER": "album",
            "KV_USER": "test", "KV_PASS": "test123", "KV_SLIDE": "3", "KV_IDLE": "8",
            "KV_NIGHT": "off", "KV_STYLE": "pages",
        ]
    }

    private var slideshow: XCUIElement { app.otherElements["slideshow"] }

    /// The name of the photo on screen once exactly one is shown (not in the middle of a change).
    private func shown(in root: XCUIElement, timeout: TimeInterval = 10) -> String {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            let photos = root.descendants(matching: .any).matching(identifier: "photo")
            if photos.count == 1 { return photos.firstMatch.label }
            usleep(200_000)
        }
        XCTFail("no single photo on screen")
        return ""
    }

    private func waitForChange(from name: String, in root: XCUIElement, timeout: TimeInterval = 12) -> String {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            let now = shown(in: root)
            if now != name { return now }
            usleep(200_000)
        }
        XCTFail("the photo did not change from \(name)")
        return name
    }

    /// Over SMB, typed in.
    func testFlowOverSMB() {
        flow()
    }

    /// With the keelNAS photo service, set up by nothing but the pairing code (whose first address does not
    /// answer): the app asks, shows the number to compare while it waits, and goes on once the NAS accepts it.
    func testFlowPairedWithCode() throws {
        let code = try XCTUnwrap(ProcessInfo.processInfo.environment["KV_PAIRCODE"], "run tools/test.sh")
        app.launchEnvironment = ["KV_PAIRCODE": code, "KV_SLIDE": "3", "KV_IDLE": "8", "KV_NIGHT": "off", "KV_STYLE": "pages"]
        app.launch()
        let check = app.staticTexts["check"]
        XCTAssertTrue(check.waitForExistence(timeout: 15))
        XCTAssertEqual(check.label.count, 4)
        flow()
    }

    /// The moving strip: photos come up after the quiet while, the strip moves on to other photos by itself,
    /// a drag moves it, and a tap brings the browser back.
    func testStrip() {
        app.launchEnvironment["KV_STYLE"] = "strip"
        app.launchEnvironment["KV_SPEED"] = "400"
        app.launch()
        XCTAssertTrue(app.staticTexts["2026"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(slideshow.waitForExistence(timeout: 20))
        let photos = slideshow.descendants(matching: .any).matching(identifier: "photo")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 15))
        func names() -> Set<String> { Set(photos.allElementsBoundByIndex.map(\.label)) }
        let before = names()
        XCTAssertFalse(before.isEmpty)
        sleep(12)
        let later = names()
        XCTAssertFalse(later.isEmpty)
        XCTAssertNotEqual(before, later)
        slideshow.swipeLeft()
        XCTAssertFalse(names().isEmpty)
        slideshow.tap()
        XCTAssertTrue(slideshow.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["2026"].firstMatch.exists)
    }

    /// At night no photos: the screen goes black after the quiet while, and a tap brings the browser back.
    func testRestsAtNight() {
        app.launchEnvironment["KV_NIGHT"] = "on"
        app.launch()
        XCTAssertTrue(app.staticTexts["2026"].firstMatch.waitForExistence(timeout: 30))
        let resting = app.descendants(matching: .any).matching(identifier: "resting").firstMatch
        XCTAssertTrue(resting.waitForExistence(timeout: 20))
        sleep(5)
        XCTAssertEqual(slideshow.descendants(matching: .any).matching(identifier: "photo").count, 0)
        resting.tap()
        XCTAssertTrue(slideshow.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["2026"].firstMatch.exists)
    }

    private func flow() {
        if app.state != .runningForeground { app.launch() }

        // Browse: folder 2026 › 01, open the first photo, page to the second, close.
        XCTAssertTrue(app.staticTexts["2026"].firstMatch.waitForExistence(timeout: 30))
        app.staticTexts["2026"].firstMatch.tap()
        app.staticTexts["01"].firstMatch.tap()
        let thumbs = app.descendants(matching: .any).matching(identifier: "thumb")
        XCTAssertTrue(thumbs.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(thumbs.count, 8)
        let first = thumbs.element(boundBy: 0).label
        let second = thumbs.element(boundBy: 1).label
        thumbs.element(boundBy: 0).tap()
        XCTAssertEqual(shown(in: app), first)
        app.swipeLeft()
        XCTAssertEqual(shown(in: app), second)
        app.swipeRight()
        XCTAssertEqual(shown(in: app), first)
        app.buttons["close"].tap()
        XCTAssertTrue(thumbs.firstMatch.waitForExistence(timeout: 5))

        // Nothing touched for a while: the slideshow comes up by itself.
        XCTAssertTrue(slideshow.waitForExistence(timeout: 20))
        let a = shown(in: slideshow)
        let b = waitForChange(from: a, in: slideshow)

        // Swiping back shows what was shown before; ahead again is the same photo as before.
        slideshow.swipeRight()
        XCTAssertEqual(shown(in: slideshow), a)
        slideshow.swipeLeft()
        XCTAssertEqual(shown(in: slideshow), b)
        slideshow.swipeLeft()
        let c = shown(in: slideshow)
        XCTAssertNotEqual(c, b)
        // It goes on by itself from where the swipe left it.
        let d = waitForChange(from: c, in: slideshow)
        slideshow.swipeRight()
        XCTAssertEqual(shown(in: slideshow), c)
        slideshow.swipeLeft()
        XCTAssertEqual(shown(in: slideshow), d)

        // A tap leaves; the browser is where it was.
        slideshow.tap()
        XCTAssertTrue(slideshow.waitForNonExistence(timeout: 5))
        XCTAssertEqual(thumbs.count, 8)
        XCTAssertTrue(app.navigationBars["01"].exists)

        // And it comes back after another quiet while, continuing after the last photo.
        XCTAssertTrue(slideshow.waitForExistence(timeout: 20))
        XCTAssertEqual(shown(in: slideshow), d)
    }
}

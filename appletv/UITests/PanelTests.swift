// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

import XCTest

/// This screen's panel over a picture (SCREENS.md), with the simulator's own remote or finger. run.sh installs the app,
/// and casts odp-check's bars to it as "Laptop" (at a group's delay) once the app has said its PIN.
final class PanelTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "app.omninput.screen")

    private func picture(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func says(_ part: String, _ seconds: TimeInterval = 3) -> Bool {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch.waitForExistence(timeout: seconds)
    }

    private var open: Bool { says("In step with other screens", 2) }

    func testPanel() {
        continueAfterFailure = false
        app.launchArguments = ["-OpenPairing", "-ScreenName", "Living room"]
        app.launch()
        let tile = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Laptop's screen")).firstMatch
        XCTAssert(tile.waitForExistence(timeout: 90), "the cast shows")
        XCTAssert(says("for this screen's sound and stop"), "the hint")
        picture("1-hint")
        #if os(tvOS)
        let remote = XCUIRemote.shared
        remote.press(.playPause)
        remote.press(.menu)
        XCTAssertFalse(open, "Play/Pause and Menu pressed go to the computer")
        remote.press(.playPause, forDuration: 1.3)
        XCTAssert(open, "Play/Pause held opens the panel")
        XCTAssert(says("Sound timing: normal"))
        picture("2-panel")
        for _ in 0..<3 { remote.press(.right) }
        XCTAssert(says("Sound timing: 15 ms later"))
        remote.press(.right, forDuration: 1.5)
        XCTAssertFalse(says("Sound timing: 20 ms later", 1), "held, it goes on")
        picture("3-later")
        remote.press(.select)
        XCTAssert(says("Sound timing: normal"), "Select puts it back")
        remote.press(.down)
        remote.press(.select)
        XCTAssert(says("In step with other screens: off"))
        remote.press(.menu)
        XCTAssertFalse(open, "Menu closes it")
        XCTAssert(tile.exists, "and stays in the app")
        remote.press(.playPause, forDuration: 1.3)
        XCTAssert(open)
        remote.press(.up)
        remote.press(.up)
        picture("4-stop")
        remote.press(.select)
        #else
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Hold a finger here")).firstMatch.frame.midY))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).press(forDuration: 1.2)
        XCTAssertFalse(open, "a finger held elsewhere is the computer's")
        top.press(forDuration: 1.2)
        XCTAssert(open, "a finger held at the top opens the panel")
        picture("2-panel")
        let line = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Sound timing")).firstMatch
        for _ in 0..<3 { line.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() }
        XCTAssert(says("Sound timing: 15 ms later"))
        line.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssert(says("Sound timing: 10 ms later"))
        picture("3-later")
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "In step")).firstMatch.tap()
        XCTAssert(says("In step with other screens: off"))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
        XCTAssertFalse(open, "a tap outside closes it")
        top.press(forDuration: 1.2)
        XCTAssert(open)
        picture("4-stop")
        app.staticTexts["Stop showing Laptop"].tap()
        #endif
        // The resting screen is one element, its words together.
        let rest = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "No Omninput yet?")).firstMatch
        XCTAssert(rest.waitForExistence(timeout: 5), "the resting screen is back")
        sleep(2)
        XCTAssertFalse(rest.label.contains("Type this PIN"), "stopping opened no PIN")
        picture("5-stopped")
    }
}

import XCTest

/// Visits every tab in demo mode and attaches screenshots (spec U01, partial).
/// Screenshots contain synthetic data only and are exported as CI artifacts.
final class DemoScreenshotTests: XCTestCase {
    private let tabs = ["Live", "Reports", "Insulin", "Analysis", "Settings"]
    private let palettes = ["sage", "harbour", "heather", "dune", "graphite"]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testAllTabsLight() throws {
        try runTour(appearance: "light", extraArguments: ["-UITestLightMode"])
    }

    @MainActor
    func testAllTabsDark() throws {
        try runTour(appearance: "dark", extraArguments: ["-UITestDarkMode"])
    }

    @MainActor
    func testAllTabsLargestText() throws {
        try runTour(appearance: "a11y-xxxl", extraArguments: [
            "-UITestLightMode",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
    }

    @MainActor
    func testLiveScreenShowsDemoAndGlucose() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["demoBadge"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["currentGlucose"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["freshness"].firstMatch.exists)
    }

    @MainActor
    func testNoDataStateIsExplicit() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-UITestLightMode", "-UITestScenario", "noData"]
        app.launch()
        try openTab("Live", in: app)
        XCTAssertTrue(app.staticTexts["No glucose data"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["No readings in this range"].exists)
        attach(app, name: "live-no-data")
        try openTab("Reports", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["bandsUnavailable"].firstMatch.waitForExistence(timeout: 5))
        attach(app, name: "reports-no-data")
    }

    @MainActor
    func testPalettesLight() throws {
        try paletteTour(appearance: "light", argument: "-UITestLightMode")
    }

    @MainActor
    func testPalettesDark() throws {
        try paletteTour(appearance: "dark", argument: "-UITestDarkMode")
    }

    /// Opens Settings › Palette and selects each palette, attaching a screenshot of each. Ends on Sage,
    /// because the choice is stored and later launches would otherwise start in another palette.
    @MainActor
    private func paletteTour(appearance: String, argument: String) throws {
        let app = XCUIApplication()
        app.launchArguments += [argument]
        app.launch()
        try openTab("Settings", in: app)
        let row = app.descendants(matching: .any)["paletteRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        for id in palettes {
            let button = app.buttons["palette-\(id)"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Palette \(id) not found")
            button.tap()
            XCTAssertTrue(button.isSelected, "Palette \(id) not selected")
            attach(app, name: "\(appearance)-palette-\(id)")
        }
        app.buttons["palette-sage"].firstMatch.tap()
    }

    @MainActor
    func testStaleReadingHasNoTrend() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-UITestLightMode", "-UITestScenario", "stale"]
        app.launch()
        try openTab("Live", in: app)
        let header = app.descendants(matching: .any)["currentGlucose"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        for word in ["Rising", "Falling", "Steady", "Trend unknown"] {
            XCTAssertFalse(header.label.contains(word), "Stale header must not state a trend: \(header.label)")
        }
        let freshness = app.descendants(matching: .any)["freshness"].firstMatch
        XCTAssertTrue(freshness.exists)
        XCTAssertTrue(freshness.label.contains("Older than 15 min"), freshness.label)
        attach(app, name: "live-stale")
    }

    @MainActor
    private func runTour(appearance: String, extraArguments: [String]) throws {
        let app = XCUIApplication()
        app.launchArguments += extraArguments
        app.launch()
        for tab in tabs {
            try openTab(tab, in: app)
            sleep(1)
            attach(app, name: "\(appearance)-\(tab.lowercased())")
        }
    }

    @MainActor
    private func openTab(_ name: String, in app: XCUIApplication) throws {
        let tabBarButton = app.tabBars.buttons[name].firstMatch
        if tabBarButton.waitForExistence(timeout: 10) {
            tabBarButton.tap()
            return
        }
        let anyButton = app.buttons[name].firstMatch
        XCTAssertTrue(anyButton.waitForExistence(timeout: 5), "Tab \(name) not found")
        anyButton.tap()
    }

    @MainActor
    private func attach(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

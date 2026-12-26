import XCTest

/// Visits every tab in demo mode and attaches screenshots (spec U01, partial).
/// Screenshots contain synthetic data only and are exported as CI artifacts.
final class DemoScreenshotTests: XCTestCase {
    private let tabs = ["Live", "Reports", "Insulin", "Analysis", "Settings"]
    private let palettes = ["sage", "harbour", "heather", "dune", "graphite"]
    private let scenarios = ["fresh", "stale", "offline", "noData", "high", "low"]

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
        let app = launch([])
        XCTAssertTrue(app.descendants(matching: .any)["demoBadge"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["currentGlucose"].firstMatch.exists)
        // A current reading needs no freshness line; testStaleReadingHasNoTrend checks that it returns.
        XCTAssertFalse(app.descendants(matching: .any)["freshness"].firstMatch.exists)
        // Concise chart is off by default, so the legend shows. There is no refresh button (ADR 0006).
        XCTAssertTrue(app.descendants(matching: .any)["chartLegend"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["refreshButton"].firstMatch.exists)
    }

    /// A pod above 50 U and its remaining life (ADR 0018). The demo pod was changed 30 h ago.
    @MainActor
    func testReservoirAndPodLife() throws {
        let app = launch(["-UITestLightMode"])
        try openTab("Live", in: app)
        func cell(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        scrollTo(cell("Pod"), in: app)
        XCTAssertEqual(cell("Reservoir").value as? String, "more than 50 units")
        let pod = cell("Pod").value as? String ?? ""
        XCTAssertTrue(pod.contains("hours left") && pod.contains("expires about"), pod)
        attach(app, name: "light-live-pod")
    }

    /// The header says where the reading sits against your range, in words (ADR 0006).
    /// A stale reading gets no status, in the same way as it gets no trend words.
    @MainActor
    func testRangeStatusIsSpoken() throws {
        for (scenario, words) in [("high", "above your range"), ("low", "below your range")] {
            let app = launch(["-UITestLightMode", "-UITestScenario", scenario])
            try openTab("Live", in: app)
            let header = app.descendants(matching: .any)["currentGlucose"].firstMatch
            XCTAssertTrue(header.waitForExistence(timeout: 10))
            XCTAssertTrue(header.label.contains(words), "\(scenario): \(header.label)")
            app.terminate()
        }
        let app = launch(["-UITestLightMode", "-UITestScenario", "stale"])
        try openTab("Live", in: app)
        let header = app.descendants(matching: .any)["currentGlucose"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        XCTAssertFalse(header.label.contains("your range") || header.label.contains("very "),
                       "Stale header must not state a range status: \(header.label)")
    }

    /// Concise chart hides the legend. Forced by a launch argument, so nothing is saved
    /// and later tests still see the default.
    @MainActor
    func testConciseChart() throws {
        for (appearance, flag) in [("light", "-UITestLightMode"), ("dark", "-UITestDarkMode")] {
            let app = launch([flag, "-UITestScenario", "high", "-UITestConciseChart"])
            try openTab("Live", in: app)
            XCTAssertTrue(app.descendants(matching: .any)["glucoseChart"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertFalse(app.descendants(matching: .any)["chartLegend"].firstMatch.exists)
            sleep(1)
            attach(app, name: "\(appearance)-live-concise")
            app.terminate()
        }
        let app = launch(["-UITestLightMode"])
        try openTab("Settings", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["unitPicker"].firstMatch.waitForExistence(timeout: 20))
        // The form only holds rows near the screen, so look for them before and after scrolling.
        let rows = ["chartScalePicker", "chartTimePicker", "readingDotsToggle", "highLowValuesToggle", "conciseChartToggle"]
        func visibleRows() -> Set<String> {
            Set(rows.filter { app.descendants(matching: .any)[$0].firstMatch.exists })
        }
        var seen = visibleRows()
        scrollTo(app.descendants(matching: .any)["conciseChartToggle"].firstMatch, in: app)
        seen.formUnion(visibleRows())
        XCTAssertEqual(seen, Set(rows))
        attach(app, name: "settings-concise-chart")
    }

    /// Colour and monochrome chart lines (ADR 0020). The setting comes from the launch arguments
    /// (`-chartColours`), so nothing is saved.
    @MainActor
    func testChartColours() throws {
        for (appearance, flag) in [("light", "-UITestLightMode"), ("dark", "-UITestDarkMode")] {
            for colours in ["colour", "monochrome"] {
                for (scenario, words) in [("high", "above range"), ("low", "below range")] {
                    let app = launch([flag, "-UITestScenario", scenario, "-chartColours", colours], palette: "graphite")
                    try openTab("Live", in: app)
                    XCTAssertTrue(app.descendants(matching: .any)["glucoseChart"].firstMatch.waitForExistence(timeout: 10))
                    let legend = app.descendants(matching: .any)["chartLegend"].firstMatch
                    XCTAssertEqual(legend.label.lowercased().contains(words), colours == "colour", "\(colours) \(scenario): \(legend.label)")
                    let eventual = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Eventual")).firstMatch
                    let value = eventual.value as? String ?? ""
                    XCTAssertTrue(value.contains(words), "\(colours) \(scenario): \(value)")
                    sleep(1)
                    attach(app, name: "\(appearance)-live-\(colours)-\(scenario)")
                    app.terminate()
                }
            }
        }
        let app = launch(["-UITestLightMode", "-chartColours", "monochrome"])
        try openTab("Settings", in: app)
        let picker = app.descendants(matching: .any)["chartColoursPicker"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 20))
        attach(app, name: "settings-chart-colours")
        try openTab("Analysis", in: app)
        let row = app.descendants(matching: .any)["atlasRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        let closest = app.descendants(matching: .any)["atlasClosestRow"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["atlasMap"].firstMatch.waitForExistence(timeout: 60))
        scrollTo(closest, in: app, limit: 30)
        closest.tap()
        XCTAssertTrue(app.descendants(matching: .any)["atlasClosestList"].firstMatch.waitForExistence(timeout: 20))
        sleep(1)
        attach(app, name: "light-atlas-closest-monochrome")
    }

    /// Each chart scale with a high and a low reading. The setting comes from the launch arguments
    /// (`-chartScale`), so nothing is saved.
    @MainActor
    func testChartScales() throws {
        for scale in ["upTo16", "upTo22"] {
            for scenario in ["high", "low"] {
                let app = launch(["-UITestLightMode", "-UITestScenario", scenario, "-chartScale", scale])
                try openTab("Live", in: app)
                XCTAssertTrue(app.descendants(matching: .any)["glucoseChart"].firstMatch.waitForExistence(timeout: 10))
                sleep(1)
                attach(app, name: "live-scale-\(scale)-\(scenario)")
                app.terminate()
            }
        }
    }

    /// Relative time in every window, and on a stale reading. From the launch arguments, so nothing is saved.
    @MainActor
    func testRelativeTimeAxis() throws {
        for scenario in ["fresh", "stale"] {
            let app = launch(["-UITestLightMode", "-UITestScenario", scenario, "-chartTime", "relative"])
            try openTab("Live", in: app)
            XCTAssertTrue(app.descendants(matching: .any)["glucoseChart"].firstMatch.waitForExistence(timeout: 10))
            for window in ["3 h", "6 h", "12 h", "24 h"] {
                app.buttons[window].firstMatch.tap()
                sleep(1)
                attach(app, name: "live-relative-\(scenario)-\(window.replacingOccurrences(of: " ", with: ""))")
            }
            app.terminate()
        }
    }

    /// Reading callout (ADR 0016): a tap opens it, a hold and slide moves it, one tap closes it.
    /// The chart's accessibility value names the open callout, so the test checks each step.
    @MainActor
    func testReadingCallout() throws {
        for appearance in ["-UITestLightMode", "-UITestDarkMode"] {
            let app = launch([appearance, "-UITestScenario", "fresh"])
            try openTab("Live", in: app)
            let chart = app.descendants(matching: .any)["glucoseChart"].firstMatch
            XCTAssertTrue(chart.waitForExistence(timeout: 10))
            app.buttons["3 h"].firstMatch.tap()
            sleep(1)
            XCTAssertTrue(callout(in: chart, open: false), "No callout before a tap")
            chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
            XCTAssertTrue(callout(in: chart, open: true), "A tap opens the callout")
            attach(app, name: "live-callout-tap\(appearance)")
            chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            XCTAssertTrue(callout(in: chart, open: false), "A second tap closes the callout")
            let from = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4))
            let to = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.4))
            from.press(forDuration: 0.6, thenDragTo: to)
            XCTAssertTrue(callout(in: chart, open: true), "Hold and slide opens the callout, and lifting keeps it open")
            attach(app, name: "live-callout-slide\(appearance)")
            // One short tap closes the callout, wherever it lands.
            to.tap()
            XCTAssertTrue(callout(in: chart, open: false), "One tap closes the callout after a slide")
            attach(app, name: "live-callout-closed\(appearance)")
            app.terminate()
        }
    }

    /// Waits until the chart's accessibility value shows the callout open or closed.
    private func callout(in chart: XCUIElement, open: Bool, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: open ? "value CONTAINS 'Callout:'" : "NOT (value CONTAINS 'Callout:')")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: chart)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Basal panel and the Basal, Loop target and Profile rows (ADR 0006, PR C). Synthetic profile.
    /// The low demo state runs a synthetic "Exercise" override.
    @MainActor
    func testBasalTargetAndProfile() throws {
        for (scenario, flag, appearance) in [("fresh", "-UITestLightMode", "light"), ("low", "-UITestDarkMode", "dark")] {
            let app = launch([flag, "-UITestScenario", scenario])
            try openTab("Live", in: app)
            XCTAssertTrue(app.descendants(matching: .any)["basalPanel"].firstMatch.waitForExistence(timeout: 10))
            let basal = app.descendants(matching: .any)["basalRow"].firstMatch
            var swipes = 0
            while !(basal.exists && basal.isHittable) && swipes < 6 {
                app.swipeUp()
                swipes += 1
            }
            let basalValue = (basal.value as? String) ?? ""
            XCTAssertTrue(basalValue.contains("U/h"), basalValue)
            XCTAssertFalse(basalValue.lowercased().contains("delivered"), basalValue)
            let target = (app.descendants(matching: .any)["loopTargetRow"].firstMatch.value as? String) ?? ""
            if scenario == "low" {
                XCTAssertTrue(target.contains("override Exercise"), target)
            } else {
                XCTAssertTrue(target.contains("from the profile"), target)
            }
            let profile = (app.descendants(matching: .any)["profileRow"].firstMatch.value as? String) ?? ""
            if scenario == "low" {
                XCTAssertTrue(profile.contains("Exercise, override, until"), profile)
            } else {
                XCTAssertEqual(profile, "Synthetic")
            }
            attach(app, name: "\(appearance)-live-basal-target-\(scenario)")
            app.terminate()
        }
        let app = launch(["-UITestLightMode", "-UITestScenario", "noData"])
        try openTab("Live", in: app)
        let basal = app.descendants(matching: .any)["basalRow"].firstMatch
        XCTAssertTrue(basal.waitForExistence(timeout: 10))
        XCTAssertTrue(((basal.value as? String) ?? "").contains("not reported"))
    }

    /// Live has no title bar; the demo state menu is in the content. The 3 h view shows a forecast
    /// of at most a third of the plot width (ADR 0006, owner feedback).
    @MainActor
    func testLiveWithoutTitleBarAndShortForecast() throws {
        for (appearance, flag) in [("light", "-UITestLightMode"), ("dark", "-UITestDarkMode")] {
            let app = launch([flag])
            try openTab("Live", in: app)
            XCTAssertTrue(app.descendants(matching: .any)["glucoseChart"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertFalse(app.navigationBars["Live"].exists, "Live should have no title bar")
            XCTAssertTrue(app.descendants(matching: .any)["demoStateMenu"].firstMatch.exists)
            let threeHours = app.buttons["3 h"].firstMatch
            XCTAssertTrue(threeHours.waitForExistence(timeout: 5))
            threeHours.tap()
            sleep(1)
            attach(app, name: "\(appearance)-live-3h")
            app.terminate()
        }
    }

    /// Treatment markers on the chart and the 24 h list (ADR 0006, PR B). Synthetic demo treatments.
    @MainActor
    func testTreatmentMarkersAndList() throws {
        for (appearance, flag) in [("light", "-UITestLightMode"), ("dark", "-UITestDarkMode")] {
            let app = launch([flag])
            try openTab("Live", in: app)
            let lane = app.descendants(matching: .any)["treatmentLane"].firstMatch
            XCTAssertTrue(lane.waitForExistence(timeout: 10))
            XCTAssertTrue((lane.value as? String)?.contains("Uploaded by Loop") ?? false, "\(String(describing: lane.value))")
            let row = app.descendants(matching: .any)["bolusListRow"].firstMatch
            var swipes = 0
            while !(row.exists && row.isHittable) && swipes < 6 {
                app.swipeUp()
                swipes += 1
            }
            attach(app, name: "\(appearance)-live-loop-section")
            row.tap()
            XCTAssertTrue(app.navigationBars["Boluses and carbs"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Bolus 4.0 U")).firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(app.descendants(matching: .any)["automaticBolusGroup"].firstMatch.exists)
            attach(app, name: "\(appearance)-boluses-and-carbs")
            app.terminate()
        }
    }

    /// One Live screenshot per demo state, in light and dark (mock screens 1–3).
    @MainActor
    func testLiveScenarios() throws {
        for (appearance, flag) in [("light", "-UITestLightMode"), ("dark", "-UITestDarkMode")] {
            for scenario in scenarios {
                let app = launch([flag, "-UITestScenario", scenario])
                try openTab("Live", in: app)
                XCTAssertTrue(app.descendants(matching: .any)["currentGlucose"].firstMatch.waitForExistence(timeout: 10))
                sleep(1)
                attach(app, name: "\(appearance)-live-\(scenario)")
                app.terminate()
            }
        }
    }

    @MainActor
    func testNoDataStateIsExplicit() throws {
        let app = launch(["-UITestLightMode", "-UITestScenario", "noData"])
        try openTab("Live", in: app)
        XCTAssertTrue(app.staticTexts["No glucose data"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["No readings in this range"].exists)
        attach(app, name: "live-no-data")
        try openTab("Reports", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["bandsUnavailable"].firstMatch.waitForExistence(timeout: 5))
        attach(app, name: "reports-no-data")
    }

    /// Reports (Phase 2, ADR 0007): window presets, the AGP and the statistics strip, in light and dark.
    /// One day is too short for the AGP and the GMI, so both say unavailable rather than showing a value.
    @MainActor
    func testReportWindows() throws {
        for (appearance, flag) in [("light", "-UITestLightMode"), ("dark", "-UITestDarkMode")] {
            let app = launch([flag])
            try openTab("Reports", in: app)
            XCTAssertTrue(app.descendants(matching: .any)["statsStrip"].firstMatch.waitForExistence(timeout: 30))
            XCTAssertTrue(app.descendants(matching: .any)["reportWindowPicker"].firstMatch.exists)
            attach(app, name: "\(appearance)-reports-14d")
            checkEachDay(appearance: appearance, in: app)
            scrollTo(app.descendants(matching: .any)["agpChart"].firstMatch, in: app, limit: 12)
            attach(app, name: "\(appearance)-reports-14d-agp")
            scrollToTop(app)
            app.buttons["1d"].firstMatch.tap()
            XCTAssertTrue(app.descendants(matching: .any)["agpUnavailable"].firstMatch.waitForExistence(timeout: 30))
            let stats = app.descendants(matching: .any)["statsStrip"].firstMatch
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND value CONTAINS %@", "GMI", "unavailable")).firstMatch.exists,
                          "GMI must be unavailable for 1 day")
            XCTAssertTrue(stats.exists)
            XCTAssertFalse(app.descendants(matching: .any)["eachDayChart"].firstMatch.exists, "One day has nothing to compare")
            attach(app, name: "\(appearance)-reports-1d")
            app.buttons["90d"].firstMatch.tap()
            sleep(3)
            XCTAssertTrue(app.descendants(matching: .any)["statsStrip"].firstMatch.waitForExistence(timeout: 30))
            attach(app, name: "\(appearance)-reports-90d")
            scrollTo(app.descendants(matching: .any)["allDaysRow"].firstMatch, in: app)
            attach(app, name: "\(appearance)-reports-90d-each-day")
            app.terminate()
        }
    }

    /// Time in bands for each day (ADR 0015, ADR 0021): the last finished day is open, and the arrows change the day.
    @MainActor
    private func checkEachDay(appearance: String, in app: XCUIApplication) {
        let chart = app.descendants(matching: .any)["eachDayChart"].firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 20))
        let spoken = (chart.value as? String) ?? ""
        for part in ["14 days", "Very low", "In range", "Very high"] {
            XCTAssertTrue(spoken.contains(part), "\(part) missing in: \(spoken)")
        }
        scrollTo(app.descendants(matching: .any)["allDaysRow"].firstMatch, in: app)
        attach(app, name: "\(appearance)-reports-14d-each-day")
        let title = app.descendants(matching: .any)["eachDayTitle"].firstMatch
        XCTAssertTrue(title.label.hasPrefix("Yesterday"), title.label)
        app.buttons["eachDayNext"].firstMatch.tap()
        XCTAssertEqual(title.label, "Today so far")
        XCTAssertFalse(app.buttons["eachDayNext"].firstMatch.isEnabled)
        app.buttons["eachDayPrevious"].firstMatch.tap()
        XCTAssertTrue(title.label.hasPrefix("Yesterday"), title.label)
    }

    /// Each Reports detail screen (spec R02) opens and shows its content.
    @MainActor
    func testReportDetails() throws {
        let app = launch(["-UITestLightMode"])
        try openTab("Reports", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["statsStrip"].firstMatch.waitForExistence(timeout: 30))
        let screens = [("allDaysRow", "allDaysList", "all-days"), ("dailyOverlaysRow", "overlayChart", "daily-overlays"), ("hourlyRow", "hourlyList", "hourly"),
                       ("weekdayRow", "split-weekdays", "weekdays-weekends"), ("compareRow", "compareTable", "compare"),
                       ("definitionsRow", "definitionsList", "definitions")]
        for (row, content, name) in screens {
            let link = app.descendants(matching: .any)[row].firstMatch
            scrollTo(link, in: app, limit: 12)
            link.tap()
            XCTAssertTrue(app.descendants(matching: .any)[content].firstMatch.waitForExistence(timeout: 20), "\(content) not shown")
            sleep(1)
            attach(app, name: "reports-\(name)")
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    /// Insulin (Phase 3, ADR 0008): average, day tiles with a selected day, bolus table and evidence.
    @MainActor
    func testInsulinWindows() throws {
        for (appearance, flag) in [("light", "-UITestLightMode"), ("dark", "-UITestDarkMode")] {
            let app = launch([flag])
            try openTab("Insulin", in: app)
            let average = app.descendants(matching: .any)["insulinAverage"].firstMatch
            XCTAssertTrue(average.waitForExistence(timeout: 30))
            XCTAssertTrue(((average.value as? String) ?? "").contains("units per day"), "\(String(describing: average.value))")
            attach(app, name: "\(appearance)-insulin-14d")
            let partial = app.buttons.matching(NSPredicate(format: "value CONTAINS %@", "basal unknown")).firstMatch
            scrollTo(partial, in: app)
            XCTAssertTrue(partial.exists, "The demo has a day with unknown basal")
            partial.tap()
            XCTAssertTrue(app.descendants(matching: .any)["insulinDayDetail"].firstMatch.waitForExistence(timeout: 10))
            attach(app, name: "\(appearance)-insulin-day")
            scrollTo(app.descendants(matching: .any)["insulinDefinitionsRow"].firstMatch, in: app)
            attach(app, name: "\(appearance)-insulin-evidence")
            for _ in 0..<5 { app.swipeDown() }
            app.buttons["90d"].firstMatch.tap()
            sleep(5)
            XCTAssertTrue(average.waitForExistence(timeout: 30))
            attach(app, name: "\(appearance)-insulin-90d")
            app.terminate()
        }
    }

    /// The whole screen can be scrolled to its last row at the largest text size, one screenshot per swipe.
    @MainActor
    func testInsulinLargestText() throws {
        let app = launch(["-UITestLightMode", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        try openTab("Insulin", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["insulinAverage"].firstMatch.waitForExistence(timeout: 30))
        let last = app.descendants(matching: .any)["insulinDefinitionsRow"].firstMatch
        var page = 0
        while !(last.exists && last.isHittable) && page < 20 {
            page += 1
            app.swipeUp()
            sleep(1)
            attach(app, name: "a11y-xxxl-insulin-\(page)")
        }
        XCTAssertTrue(last.exists && last.isHittable, "The last row must be reachable")
    }

    /// Each Insulin detail screen opens. A weight typed in demo mode gives units per kg and is not stored.
    @MainActor
    func testInsulinDetails() throws {
        let app = launch(["-UITestLightMode"])
        try openTab("Insulin", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["insulinAverage"].firstMatch.waitForExistence(timeout: 30))
        let screens = [("basalCompareRow", "basalHourChart", "basal"), ("insulinHourlyRow", "insulinHourlyList", "hourly"),
                       ("dataCheckRow", "dataCheck-Boluses", "data-check"),
                       ("insulinDefinitionsRow", "insulinDefinitionsList", "definitions"), ("weightRow", "weightField", "weight")]
        for (row, content, name) in screens {
            let link = app.descendants(matching: .any)[row].firstMatch
            scrollTo(link, in: app)
            link.tap()
            XCTAssertTrue(app.descendants(matching: .any)[content].firstMatch.waitForExistence(timeout: 20), "\(content) not shown")
            sleep(1)
            attach(app, name: "insulin-\(name)")
            if name != "weight" { app.navigationBars.buttons.element(boundBy: 0).tap() }
        }
        let add = app.buttons["addWeight"].firstMatch
        XCTAssertFalse(add.isEnabled)
        let field = app.textFields["weightField"].firstMatch
        field.tap()
        field.typeText("40")
        add.tap()
        let value = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "U/kg", "U/kg")).firstMatch
        XCTAssertTrue(value.waitForExistence(timeout: 20), "Units per kg must update after a weight is added")
        attach(app, name: "insulin-weight-added")
    }

    /// Without data the insulin average is unavailable, not zero.
    @MainActor
    func testInsulinNoData() throws {
        let app = launch(["-UITestLightMode", "-UITestScenario", "noData"])
        try openTab("Insulin", in: app)
        let average = app.descendants(matching: .any)["insulinAverage"].firstMatch
        XCTAssertTrue(average.waitForExistence(timeout: 30))
        XCTAssertEqual(average.value as? String, "unavailable")
        attach(app, name: "insulin-no-data")
    }

    private let analysisParts = [("Windows", "window-Overnight"), ("Meals", "mealBasalRow"), ("Forecast", "forecastTable"),
                                 ("Changes", "settingsChange"), ("Quality", "quality-dropAndRebound")]

    /// Analysis (Phase 4, ADR 0009): all five parts in light and dark.
    @MainActor
    func testAnalysisParts() throws {
        for (appearance, flag) in [("light", "-UITestLightMode"), ("dark", "-UITestDarkMode")] {
            let app = launch([flag])
            try openTab("Analysis", in: app)
            for (title, content) in analysisParts {
                try openAnalysis(title, content: content, in: app)
                attach(app, name: "\(appearance)-analysis-\(title.lowercased())")
            }
            app.terminate()
        }
    }

    /// Every part can be scrolled to its last row at the largest text size, one screenshot per swipe.
    @MainActor
    func testAnalysisLargestText() throws {
        let app = launch(["-UITestLightMode", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        try openTab("Analysis", in: app)
        for (title, _) in analysisParts {
            let button = app.buttons[title].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 20))
            button.tap()
            sleep(3)
            attach(app, name: "a11y-xxxl-analysis-\(title.lowercased())-0")
            let last = app.descendants(matching: .any)["analysisDefinitionsRow"].firstMatch
            var page = 0
            while !(last.exists && last.isHittable) && page < 40 {
                page += 1
                app.swipeUp()
                if page <= 4 {
                    sleep(1)
                    attach(app, name: "a11y-xxxl-analysis-\(title.lowercased())-\(page)")
                }
            }
            XCTAssertTrue(last.exists && last.isHittable, "\(title): the last row must be reachable")
            var back = 0
            while !button.isHittable && back < 40 {
                app.swipeDown()
                back += 1
            }
        }
    }

    /// The detail screens of Analysis.
    @MainActor
    func testAnalysisDetails() throws {
        let app = launch(["-UITestLightMode"])
        try openTab("Analysis", in: app)
        let details = [("Windows", "window-Overnight", "occurrenceList"), ("Meals", "comparableMeal", "mealChart"),
                       ("Changes", "settingsChange", "comparisonTable"), ("Quality", "quality-dropAndRebound", "qualityFlag")]
        for (title, row, content) in details {
            // The list of meals is lazy, so a row may not exist before scrolling.
            try openAnalysis(title, content: title == "Meals" ? "mealBasalRow" : row, in: app)
            let link = app.descendants(matching: .any)[row].firstMatch
            scrollTo(link, in: app)
            link.tap()
            let name = "analysis-\(title.lowercased())-detail"
            sleep(2)
            attach(app, name: name)
            let target = app.descendants(matching: .any)[content].firstMatch
            var seen = target.waitForExistence(timeout: 20)
            // Short drags without momentum, so that no section is skipped between two screenshots.
            for step in 2...(["Quality": 2, "Meals": 7][title] ?? 5) {
                let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
                from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
                sleep(1)
                attach(app, name: "\(name)-\(step)")
                seen = seen || target.exists
            }
            XCTAssertTrue(seen, "\(content) not shown")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            for _ in 0..<3 { app.swipeDown() }
        }
        let definitions = app.descendants(matching: .any)["analysisDefinitionsRow"].firstMatch
        scrollTo(definitions, in: app)
        definitions.tap()
        XCTAssertTrue(app.descendants(matching: .any)["analysisDefinitionsList"].firstMatch.waitForExistence(timeout: 20))
        attach(app, name: "analysis-definitions")
    }

    /// The map of days and the closest days (ADR 0014), also at the largest text size.
    @MainActor
    func testAtlas() throws {
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        for (name, arguments) in [("light", ["-UITestLightMode"]), ("dark", ["-UITestDarkMode"]), ("a11y-xxxl", ["-UITestLightMode"] + largest)] {
            let app = launch(arguments)
            try openTab("Analysis", in: app)
            let row = app.descendants(matching: .any)["atlasRow"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 20))
            row.tap()
            let map = app.descendants(matching: .any)["atlasMap"].firstMatch
            XCTAssertTrue(map.waitForExistence(timeout: 60), "The demo has enough days for a map")
            sleep(1)
            attach(app, name: "\(name)-atlas")
            if name != "a11y-xxxl" {
                let before = map.value as? String
                for (title, file) in [("Night lows", "lows"), ("Weekends", "weekends"), ("Last 14", "recent")] {
                    let lens = app.buttons[title].firstMatch
                    scrollTo(lens, in: app)
                    lens.tap()
                    sleep(1)
                    attach(app, name: "\(name)-atlas-\(file)")
                }
                let previous = app.buttons["atlasPrevious"].firstMatch
                scrollTo(previous, in: app)
                previous.tap()
                XCTAssertNotEqual(map.value as? String, before, "The day before must be selected")
            }
            let closest = app.descendants(matching: .any)["atlasClosestRow"].firstMatch
            scrollTo(closest, in: app, limit: 30)
            attach(app, name: "\(name)-atlas-day")
            closest.tap()
            XCTAssertTrue(app.descendants(matching: .any)["atlasClosestList"].firstMatch.waitForExistence(timeout: 20))
            sleep(1)
            attach(app, name: "\(name)-atlas-closest")
            app.swipeUp()
            sleep(1)
            attach(app, name: "\(name)-atlas-closest-2")
            app.terminate()
        }
    }

    /// Cycle replay (ADR 0017, RP17): the newest demo cycle, the outcome revealed, a step back to a duplicated
    /// upload and the evidence, also at the largest text size.
    @MainActor
    func testCycleReplay() throws {
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        for (name, arguments) in [("light", ["-UITestLightMode"]), ("dark", ["-UITestDarkMode"]), ("a11y-xxxl", ["-UITestLightMode"] + largest)] {
            let app = launch(arguments)
            try openTab("Analysis", in: app)
            let row = app.descendants(matching: .any)["replayRow"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 20))
            scrollTo(row, in: app)
            row.tap()
            let chart = app.descendants(matching: .any)["replayChart"].firstMatch
            XCTAssertTrue(chart.waitForExistence(timeout: 60), "The demo has cycles today")
            sleep(1)
            attach(app, name: "\(name)-replay")
            // PR 4: IOB and COB as reported, under the chart, and the forecasts of earlier cycles.
            let lane = app.descendants(matching: .any)["replayIOBLane"].firstMatch
            scrollTo(lane, in: app, limit: 8)
            XCTAssertTrue(lane.exists, "IOB lane shown")
            attach(app, name: "\(name)-replay-lanes")
            let earlier = app.switches["replayEarlier"].firstMatch
            scrollTo(earlier, in: app, limit: 8)
            earlier.tap()
            XCTAssertTrue(app.descendants(matching: .any)["replayEarlierNote"].firstMatch.waitForExistence(timeout: 20))
            sleep(1)
            app.swipeDown(); app.swipeDown()
            attach(app, name: "\(name)-replay-earlier-forecasts")
            let inspector = app.descendants(matching: .any)["replayInspector"].firstMatch
            scrollTo(inspector, in: app, limit: 12)
            attach(app, name: "\(name)-replay-inspector")
            // PR 3: the profile, schedule, override and temp basal from the saved data, apart from the upload.
            let context = app.descendants(matching: .any)["replayContext"].firstMatch
            scrollTo(context, in: app, limit: 16)
            XCTAssertTrue(context.exists, "Context of the cycle shown")
            attach(app, name: "\(name)-replay-context")
            app.swipeDown(); app.swipeDown(); app.swipeDown()
            let reveal = app.switches["replayReveal"].firstMatch
            scrollTo(reveal, in: app)
            reveal.tap()
            sleep(1)
            attach(app, name: "\(name)-replay-revealed")
            let outcome = app.descendants(matching: .any)["replayOutcome"].firstMatch
            scrollTo(outcome, in: app, limit: 16)
            XCTAssertTrue(outcome.exists, "Revealed outcome shown")
            attach(app, name: "\(name)-replay-outcome")
            if name == "light" {
                // The demo duplicates the upload twelve readings back.
                let previous = app.buttons["replayPreviousCycle"].firstMatch
                for _ in 0..<12 {
                    scrollTo(previous, in: app)
                    previous.tap()
                }
                sleep(1)
                attach(app, name: "\(name)-replay-duplicate")
                // The demo profile in effect an hour ago was uploaded only 30 minutes ago (RP11).
                let late = app.descendants(matching: .any)["replayProfileLate"].firstMatch
                scrollTo(late, in: app, limit: 16)
                XCTAssertTrue(late.exists, "A profile uploaded after the cycle is marked")
                attach(app, name: "\(name)-replay-profile-late")
                let others = app.descendants(matching: .any)["replayOtherUploadsRow"].firstMatch
                scrollTo(others, in: app, limit: 16)
                others.tap()
                XCTAssertTrue(app.descendants(matching: .any)["replayOtherUpload"].firstMatch.waitForExistence(timeout: 20))
                attach(app, name: "\(name)-replay-other-uploads")
                app.navigationBars.buttons.element(boundBy: 0).tap()
                let evidence = app.descendants(matching: .any)["replayEvidenceRow"].firstMatch
                scrollTo(evidence, in: app, limit: 16)
                evidence.tap()
                XCTAssertTrue(app.descendants(matching: .any)["replayEvidence"].firstMatch.waitForExistence(timeout: 20))
                attach(app, name: "\(name)-replay-evidence")
            }
            app.terminate()
        }
    }

    /// Replay opened from another history screen (PR 3): a data-quality flag and a meal open the cycle at their time.
    @MainActor
    func testCycleReplayLinks() throws {
        let app = launch(["-UITestLightMode"])
        try openTab("Analysis", in: app)
        try openAnalysis("Quality", content: "quality-dropAndRebound", in: app)
        let row = app.descendants(matching: .any)["quality-dropAndRebound"].firstMatch
        scrollTo(row, in: app, limit: 30)
        row.tap()
        let flag = app.descendants(matching: .any)["qualityFlag"].firstMatch
        XCTAssertTrue(flag.waitForExistence(timeout: 20))
        flag.tap()
        XCTAssertTrue(app.descendants(matching: .any)["replayChart"].firstMatch.waitForExistence(timeout: 60), "Replay opens at the flag")
        XCTAssertTrue(app.descendants(matching: .any)["replayFocusNote"].firstMatch.waitForExistence(timeout: 20))
        sleep(1)
        attach(app, name: "light-replay-from-quality")
        app.terminate()

        let again = launch(["-UITestLightMode"])
        try openTab("Analysis", in: again)
        let meals = again.buttons["Meals"].firstMatch
        XCTAssertTrue(meals.waitForExistence(timeout: 20))
        meals.tap()
        let meal = again.descendants(matching: .any)["comparableMeal"].firstMatch
        XCTAssertTrue(meal.waitForExistence(timeout: 40))
        scrollTo(meal, in: again, limit: 30)
        meal.tap()
        let link = again.descendants(matching: .any)["replayLink"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 20))
        scrollTo(link, in: again, limit: 12)
        link.tap()
        XCTAssertTrue(again.descendants(matching: .any)["replayChart"].firstMatch.waitForExistence(timeout: 60), "Replay opens at the meal")
        sleep(1)
        attach(again, name: "light-replay-from-meal")
    }

    /// Search of saved cycles (PR 5): the default criteria find the demo's failures and gaps, and a result opens replay.
    @MainActor
    func testReplaySearch() throws {
        let app = launch(["-UITestLightMode"])
        try openTab("Analysis", in: app)
        let row = app.descendants(matching: .any)["replaySearchRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        scrollTo(row, in: app, limit: 8)
        row.tap()
        let run = app.buttons["searchRun"].firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 20))
        attach(app, name: "light-replay-search")
        run.tap()
        let summary = app.descendants(matching: .any)["searchSummary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 90), "The search finishes")
        let result = app.descendants(matching: .any)["searchResult"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10), "The demo has failures and gaps to find")
        scrollTo(result, in: app, limit: 8)
        sleep(1)
        attach(app, name: "light-replay-search-results")
        result.tap()
        XCTAssertTrue(app.descendants(matching: .any)["replayChart"].firstMatch.waitForExistence(timeout: 60), "A result opens replay")
        XCTAssertTrue(app.descendants(matching: .any)["replayFocusNote"].firstMatch.waitForExistence(timeout: 20))
        sleep(1)
        attach(app, name: "light-replay-from-search")
    }

    /// My note on a cycle and the cycle export (PR 6): the note is shown apart from Loop's values, and the export
    /// warns about health data before the share sheet.
    @MainActor
    func testReplayNoteAndExport() throws {
        let app = launch(["-UITestLightMode"])
        try openTab("Analysis", in: app)
        let row = app.descendants(matching: .any)["replayRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        scrollTo(row, in: app)
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["replayChart"].firstMatch.waitForExistence(timeout: 60))
        let edit = app.buttons["replayNoteEdit"].firstMatch
        scrollTo(edit, in: app, limit: 14)
        XCTAssertTrue(edit.exists, "The note section is shown")
        edit.tap()
        let field = app.descendants(matching: .any)["replayNoteField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Synthetic note: sensor changed")
        attach(app, name: "light-replay-note-editor")
        app.buttons["replayNoteSave"].firstMatch.tap()
        let text = app.descendants(matching: .any)["replayNoteText"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10), "The saved note is shown")
        scrollTo(text, in: app, limit: 4)
        sleep(1)
        attach(app, name: "light-replay-note")

        let export = app.buttons["replayExportButton"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 10))
        export.tap()
        XCTAssertTrue(app.descendants(matching: .any)["replayExportWarning"].firstMatch.waitForExistence(timeout: 10),
                      "The health data warning comes before sharing")
        attach(app, name: "light-replay-export")
        app.buttons["replayExportShare"].firstMatch.tap()
        sleep(4)
        XCTAssertFalse(app.alerts["Export failed"].exists, "The files were written")
        attach(app, name: "light-replay-export-share")
    }

    /// Cycle replay without data (RP18): an empty state, never a made-up cycle.
    @MainActor
    func testCycleReplayNoData() throws {
        let app = launch(["-UITestLightMode", "-UITestScenario", "noData"])
        try openTab("Analysis", in: app)
        let row = app.descendants(matching: .any)["replayRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        scrollTo(row, in: app)
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["analysisUnavailable"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.descendants(matching: .any)["replayChart"].firstMatch.exists)
        attach(app, name: "nodata-replay")
    }

    /// Pod sites compared with each other (ADR 0012), also at the largest text size.
    @MainActor
    func testSites() throws {
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        for (name, arguments) in [("light", ["-UITestLightMode"]), ("dark", ["-UITestDarkMode"]), ("a11y-xxxl", ["-UITestLightMode"] + largest)] {
            let app = launch(arguments)
            try openTab("Analysis", in: app)
            try openAnalysis("Changes", content: "sitesRow", in: app)
            let row = app.descendants(matching: .any)["sitesRow"].firstMatch
            scrollTo(row, in: app, limit: 30)
            row.tap()
            let poor = app.descendants(matching: .any)["possiblePoorSite"].firstMatch
            XCTAssertTrue(poor.waitForExistence(timeout: 40), "The demo has two possible poor sites")
            sleep(1)
            attach(app, name: "\(name)-analysis-sites")
            XCTAssertEqual(app.buttons.matching(identifier: "possiblePoorSite").count, 2)
            scrollTo(poor, in: app, limit: 40)
            attach(app, name: "\(name)-analysis-sites-list")
            poor.tap()
            XCTAssertTrue(app.descendants(matching: .any)["siteSigns"].firstMatch.waitForExistence(timeout: 20))
            sleep(1)
            attach(app, name: "\(name)-analysis-site")
            for page in 2...3 {
                app.swipeUp()
                sleep(1)
                attach(app, name: "\(name)-analysis-site-\(page)")
            }
            app.terminate()
        }
    }

    /// Meals grouped by the basal before them (ADR 0010), also at the largest text size, and the insulin type in Settings.
    @MainActor
    func testBasalBeforeMeals() throws {
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        for (name, arguments) in [("light", ["-UITestLightMode"]), ("dark", ["-UITestDarkMode"]), ("a11y-xxxl", ["-UITestLightMode"] + largest)] {
            let app = launch(arguments)
            try openTab("Analysis", in: app)
            let meals = app.buttons["Meals"].firstMatch
            XCTAssertTrue(meals.waitForExistence(timeout: 20))
            meals.tap()
            let row = app.descendants(matching: .any)["mealBasalRow"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 40))
            scrollTo(row, in: app, limit: 30)
            row.tap()
            let low = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Went low")).firstMatch
            XCTAssertTrue(low.waitForExistence(timeout: 20), "The demo has enough meals for the comparison")
            sleep(1)
            attach(app, name: "\(name)-analysis-basal-before-meals")
            app.navigationBars.buttons.element(boundBy: 0).tap()

            let meal = app.descendants(matching: .any)["comparableMeal"].firstMatch
            scrollTo(meal, in: app, limit: 30)
            meal.tap()
            // Every bolus and the carbs of the meal, on the chart and in the list (ADR 0011).
            let lane = app.descendants(matching: .any)["treatmentLane"].firstMatch
            XCTAssertTrue(lane.waitForExistence(timeout: 20), "The chart must show boluses and carbs")
            sleep(1)
            attach(app, name: "\(name)-analysis-meal-markers")
            // Reading callout on the meal chart (ADR 0016): hold and slide, then tap the same place to close it.
            let mealChart = app.descendants(matching: .any)["mealChart"].firstMatch
            if mealChart.exists {
                let from = mealChart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4))
                let to = mealChart.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.4))
                from.press(forDuration: 0.6, thenDragTo: to)
                XCTAssertTrue(callout(in: mealChart, open: true), "Hold and slide opens the meal callout")
                attach(app, name: "\(name)-analysis-meal-callout")
                to.tap()
                XCTAssertTrue(callout(in: mealChart, open: false), "One tap closes the meal callout")
            }
            let automatic = app.descendants(matching: .any)["mealAutomaticRow"].firstMatch
            scrollTo(automatic, in: app, limit: 30)
            XCTAssertGreaterThanOrEqual(app.descendants(matching: .any).matching(identifier: "mealEntry").count, 3, "Three boluses, one of them with the carbs")
            attach(app, name: "\(name)-analysis-meal-entries")
            let total = app.descendants(matching: .any)["onBoardTotal"].firstMatch
            XCTAssertTrue(total.waitForExistence(timeout: 20))
            scrollTo(total, in: app, limit: 30)
            attach(app, name: "\(name)-analysis-insulin-on-board")
            app.swipeUp()
            sleep(1)
            attach(app, name: "\(name)-analysis-insulin-on-board-2")
            app.terminate()
        }
        let app = launch(["-UITestLightMode"])
        try openTab("Settings", in: app)
        let picker = app.descendants(matching: .any)["insulinTypePicker"].firstMatch
        scrollTo(picker, in: app)
        XCTAssertTrue(picker.waitForExistence(timeout: 20))
        attach(app, name: "settings-insulin-type")
    }

    /// A time window can be renamed. The defaults are restored at the end, because windows are stored.
    @MainActor
    func testAnalysisEditWindow() throws {
        let app = launch(["-UITestLightMode"])
        try openTab("Analysis", in: app)
        try openAnalysis("Windows", content: "window-Overnight", in: app)
        let editRow = app.descendants(matching: .any)["editWindowsRow"].firstMatch
        scrollTo(editRow, in: app)
        editRow.tap()
        let school = app.descendants(matching: .any)["editWindow-School"].firstMatch
        XCTAssertTrue(school.waitForExistence(timeout: 20))
        attach(app, name: "analysis-edit-windows")
        school.tap()
        let name = app.textFields["windowName"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 20))
        name.tap()
        name.typeText("X")
        attach(app, name: "analysis-edit-window")
        app.buttons["saveWindow"].firstMatch.tap()
        let restore = app.buttons["restoreWindows"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 20))
        XCTAssertFalse(school.exists, "The new name must show in the list")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.descendants(matching: .any)["window-Breakfast"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.descendants(matching: .any)["window-School"].firstMatch.exists)
        scrollTo(editRow, in: app)
        editRow.tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 20))
        restore.tap()
        XCTAssertTrue(school.waitForExistence(timeout: 20))
    }

    /// Without data each part says so in words. No value is 0.
    @MainActor
    func testAnalysisNoData() throws {
        let app = launch(["-UITestLightMode", "-UITestScenario", "noData"])
        try openTab("Analysis", in: app)
        let row = app.descendants(matching: .any)["window-Overnight"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        XCTAssertTrue(row.label.contains("No readings"), row.label)
        attach(app, name: "analysis-no-data-windows")
        for (title, words) in [("Meals", "No meals logged"), ("Forecast", "No forecasts"), ("Changes", "No settings"), ("Quality", "No readings")] {
            app.buttons[title].firstMatch.tap()
            let note = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
            XCTAssertTrue(note.waitForExistence(timeout: 30), "\(title) must say \(words)")
            attach(app, name: "analysis-no-data-\(title.lowercased())")
        }
        try openAnalysis("Changes", content: "sitesRow", in: app)
        app.descendants(matching: .any)["sitesRow"].firstMatch.tap()
        let noSites = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "No site changes")).firstMatch
        XCTAssertTrue(noSites.waitForExistence(timeout: 30))
        attach(app, name: "analysis-no-data-sites")
        app.terminate()
        let again = launch(["-UITestLightMode", "-UITestScenario", "noData"])
        try openTab("Analysis", in: again)
        again.descendants(matching: .any)["atlasRow"].firstMatch.tap()
        let noDays = again.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "No days to compare")).firstMatch
        XCTAssertTrue(noDays.waitForExistence(timeout: 30))
        attach(again, name: "analysis-no-data-atlas")
    }

    /// Export asks first: the files contain health data (ADR 0007). The test cancels, so nothing is written.
    @MainActor
    func testExportWarning() throws {
        let app = launch(["-UITestLightMode"])
        try openTab("Reports", in: app)
        let export = app.buttons["exportButton"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["statsStrip"].firstMatch.waitForExistence(timeout: 30))
        export.tap()
        let alert = app.alerts["Export contains health data"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        attach(app, name: "reports-export-warning")
        alert.buttons["Cancel"].tap()
    }

    @MainActor
    func testStaleReadingHasNoTrend() throws {
        let app = launch(["-UITestLightMode", "-UITestScenario", "stale"])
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

    /// Settings in demo mode: the refresh and freshness editors and the Connect row (no data, no network).
    @MainActor
    func testSettingsRefreshAndConnect() throws {
        let app = launch(["-UITestLightMode"])
        try openTab("Settings", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["unitPicker"].firstMatch.waitForExistence(timeout: 20))
        let stepper = app.descendants(matching: .any)["warningStepper"].firstMatch
        scrollTo(stepper, in: app)
        XCTAssertTrue(stepper.exists)
        XCTAssertTrue(app.descendants(matching: .any)["pollingPicker"].firstMatch.exists)
        attach(app, name: "settings-refresh")
        let connect = app.descendants(matching: .any)["connectRow"].firstMatch
        var swipes = 0
        while !(connect.exists && connect.isHittable) && swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        attach(app, name: "settings-nightscout")
        connect.tap()
        XCTAssertTrue(app.textFields["siteURL"].firstMatch.waitForExistence(timeout: 20))
        attach(app, name: "settings-connect-form")
    }

    @MainActor
    func testPalettesLight() throws {
        try paletteTour(appearance: "light", argument: "-UITestLightMode")
    }

    @MainActor
    func testPalettesDark() throws {
        try paletteTour(appearance: "dark", argument: "-UITestDarkMode")
    }

    @MainActor
    func testFirstLaunch() throws {
        for (appearance, flag) in [("light", "-UITestLightMode"), ("dark", "-UITestDarkMode")] {
            let app = launch([flag, "-UITestFirstLaunch"], skipFirstLaunch: false)
            XCTAssertTrue(app.buttons["exploreDemo"].waitForExistence(timeout: 10))
            let connect = app.buttons["connectNightscout"].firstMatch
            XCTAssertTrue(connect.isEnabled)
            attach(app, name: "\(appearance)-first-launch")
            // The empty connection form. Nothing is typed, so no request is made.
            connect.tap()
            XCTAssertTrue(app.textFields["siteURL"].firstMatch.waitForExistence(timeout: 20))
            XCTAssertFalse(app.buttons["testConnection"].firstMatch.isEnabled)
            attach(app, name: "\(appearance)-connect-form")
            app.terminate()
        }
    }

    // MARK: - Helpers

    /// Selects a part of Analysis and waits for its content.
    @MainActor
    private func openAnalysis(_ title: String, content: String, in app: XCUIApplication) throws {
        let button = app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        button.tap()
        XCTAssertTrue(app.descendants(matching: .any)[content].firstMatch.waitForExistence(timeout: 40), "\(title): \(content) not shown")
        sleep(1)
    }

    /// Launches with the first-launch screen skipped and the default palette, unless told otherwise.
    @MainActor
    private func launch(_ arguments: [String], palette: String? = "sage", skipFirstLaunch: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += arguments
        if skipFirstLaunch { app.launchArguments.append("-UITestSkipFirstLaunch") }
        if let palette { app.launchArguments += ["-UITestPalette", palette] }
        app.launch()
        return app
    }

    /// Opens Settings › Palette and selects each palette, attaching a screenshot of each. Ends on Sage,
    /// because the choice is stored and later launches would otherwise start in another palette.
    @MainActor
    private func paletteTour(appearance: String, argument: String) throws {
        let app = launch([argument], palette: nil)
        try openTab("Settings", in: app)
        let row = app.descendants(matching: .any)["paletteRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        for id in palettes {
            let button = app.buttons["palette-\(id)"].firstMatch
            // Slow CI simulators can take well over 5 s to push the Palette screen.
            XCTAssertTrue(button.waitForExistence(timeout: 20), "Palette \(id) not found")
            button.tap()
            XCTAssertTrue(button.isSelected, "Palette \(id) not selected")
            attach(app, name: "\(appearance)-palette-\(id)")
        }
        app.buttons["palette-sage"].firstMatch.tap()
    }

    @MainActor
    private func runTour(appearance: String, extraArguments: [String]) throws {
        let app = launch(extraArguments)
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

    /// Swipes up until the element is on screen, at most six times.
    @MainActor
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication, limit: Int = 6) {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < limit {
            app.swipeUp()
            swipes += 1
        }
    }

    /// Swipes down until the window picker of Reports is on screen.
    @MainActor
    private func scrollToTop(_ app: XCUIApplication) {
        var swipes = 0
        while !app.buttons["1d"].firstMatch.isHittable && swipes < 12 {
            app.swipeDown()
            swipes += 1
        }
    }

    @MainActor
    private func attach(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

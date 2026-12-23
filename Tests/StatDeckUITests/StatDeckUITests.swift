import XCTest

/// End-to-end UI tests. Every test launches StatDeck with an isolated, freshly reset data
/// directory so it never touches the user's real settings or history.
@MainActor
final class StatDeckUITests: XCTestCase {
    // Written in setUp and read in tearDown, which XCTest runs serially around each test.
    nonisolated(unsafe) private var dataDirectory: String!

    override func setUp() {
        continueAfterFailure = false
        dataDirectory = NSTemporaryDirectory() + "StatDeckUITests-\(UUID().uuidString)"
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: dataDirectory)
    }

    private func launch(reset: Bool = true, skipOnboarding: Bool = true, preset: String? = nil, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-StatDeckDataDirectory", dataDirectory] + extra
        if reset { app.launchArguments += ["-StatDeckResetOnLaunch", "YES"] }
        if skipOnboarding { app.launchArguments += ["-StatDeckSkipOnboarding", "YES"] }
        if let preset { app.launchArguments += ["-StatDeckPreset", preset] }
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        return app
    }

    private static let settingsSections: Set<String> = ["rules", "menuBar", "appearance", "general", "privacy", "updates", "about"]

    /// Monitor sections live in the main window's sidebar; configuration opens in the Settings window.
    private func open(_ section: String, in app: XCUIApplication) {
        if Self.settingsSections.contains(section) {
            var row = app.descendants(matching: .any)["settings.category.\(section)"].firstMatch
            if !row.exists {
                app.typeKey(",", modifierFlags: .command)
                row = app.descendants(matching: .any)["settings.category.\(section)"].firstMatch
            }
            XCTAssertTrue(row.waitForExistence(timeout: 5), "Settings category \(section)")
            row.click()
            return
        }
        let row = app.descendants(matching: .any)["sidebar.\(section)"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "sidebar row \(section)")
        row.click()
    }

    private var settingsFile: URL { URL(fileURLWithPath: dataDirectory).appendingPathComponent("Support/Settings.json") }

    private func persistedSettings(timeout: TimeInterval = 5) -> [String: Any]? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let data = try? Data(contentsOf: settingsFile),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let settings = object["settings"] as? [String: Any] { return settings }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return nil
    }

    private func waitForSetting(_ predicate: ([String: Any]) -> Bool, timeout: TimeInterval = 6) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let settings = persistedSettings(timeout: 0.5), predicate(settings) { return true }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return false
    }

    private func enabledInstruments(_ settings: [String: Any]) -> [String] {
        ((settings["instruments"] as? [[String: Any]]) ?? []).filter { $0["isEnabled"] as? Bool == true }.compactMap { $0["kind"] as? String }
    }

    // MARK: Onboarding

    func testFirstLaunchOnboardingSetsUpTheMenuBar() {
        let app = launch(skipOnboarding: false)
        XCTAssertTrue(app.staticTexts["Welcome to StatDeck"].waitForExistence(timeout: 5), "onboarding should appear on first launch")
        let continueButton = app.buttons["Continue"].firstMatch
        continueButton.click()                                   // welcome → layout
        let detailed = app.descendants(matching: .any)["onboarding.layout.detailed"].firstMatch
        XCTAssertTrue(detailed.waitForExistence(timeout: 5))
        detailed.click()
        continueButton.click()                                   // → how StatDeck starts
        XCTAssertTrue(app.staticTexts["Choose how StatDeck starts"].waitForExistence(timeout: 3))
        continueButton.click()                                   // → done
        app.buttons["Open StatDeck"].firstMatch.click()
        XCTAssertTrue(waitForSetting { $0["onboardingCompleted"] as? Bool == true && $0["startingLayout"] as? String == "detailed"
                && self.enabledInstruments($0).contains("gpu") })
        XCTAssertTrue(app.descendants(matching: .any)["sidebar.overview"].firstMatch.waitForExistence(timeout: 5), "finishing opens the window")
    }

    func testOnboardingCanBeSkipped() {
        let app = launch(skipOnboarding: false)
        XCTAssertTrue(app.staticTexts["Welcome to StatDeck"].waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForSetting { $0["onboardingCompleted"] as? Bool == true && $0["startingLayout"] as? String == "balanced" })
        XCTAssertTrue(app.descendants(matching: .any)["sidebar.overview"].firstMatch.waitForExistence(timeout: 5))
    }

    func testOpensEverySidebarSection() {
        let app = launch()
        for section in ["overview", "compute", "memory", "disks", "network", "sensors", "power", "weather", "time",
                        "rules", "menuBar", "appearance", "general", "privacy", "updates", "about"] {
            open(section, in: app)
            XCTAssertTrue(app.windows.firstMatch.exists)
        }
        open("updates", in: app)
        XCTAssertTrue(app.staticTexts["updates.version"].waitForExistence(timeout: 3))
    }

    func testLoginLaunchStartsInTheMenuBarOnly() {
        let app = XCUIApplication()
        app.launchArguments = ["-StatDeckDataDirectory", dataDirectory, "-StatDeckResetOnLaunch", "YES", "-StatDeckSkipOnboarding", "YES",
                               "-StatDeckQAHooks", "YES", "-StatDeckQALoginLaunch", "YES"]
        app.launch()
        // The instruments come up, but no window opens.
        XCTAssertTrue(app.statusItems.firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(app.windows.firstMatch.exists, "a login launch should not open the window")
        // Opening the window from an instrument still works.
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("app.statdeck.qa.navigate"), object: "overview",
                                                                     userInfo: nil, deliverImmediately: true)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5))
    }

    func testLoginLaunchBeforeSetupShowsOnboarding() {
        let app = XCUIApplication()
        app.launchArguments = ["-StatDeckDataDirectory", dataDirectory, "-StatDeckResetOnLaunch", "YES",
                               "-StatDeckQAHooks", "YES", "-StatDeckQALoginLaunch", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Welcome to StatDeck"].waitForExistence(timeout: 10))
    }

    func testWindowCommandsSurviveTheDrawnSidebarAndTopBar() {
        let app = launch()
        // The sidebar is always visible, and the arrow keys still move through it.
        XCTAssertFalse(app.menuBars.menuItems["Hide Sidebar"].exists)
        open("overview", in: app)
        app.typeKey(.downArrow, modifierFlags: [])
        let compute = app.descendants(matching: .any)["sidebar.compute"].firstMatch
        XCTAssertTrue(compute.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["CPU & GPU"].waitForExistence(timeout: 3))
        // Find focuses the filter that replaced the system search field.
        open("sensors", in: app)
        let filter = app.textFields["sensors.filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 3))
        app.typeKey("f", modifierFlags: .command)
        app.typeText("soc")
        XCTAssertEqual(filter.value as? String, "soc")
        // Pausing from the top bar swaps in the Resume action.
        app.buttons["toolbar.pause"].click()
        XCTAssertTrue(app.buttons["sidebar.resume"].waitForExistence(timeout: 3))
        app.buttons["sidebar.resume"].click()
    }

    func testDeniedOrMissingPermissionsAreExplainedNotRequested() {
        let app = launch()
        open("privacy", in: app)
        for kind in ["notifications", "location", "calendars", "bluetooth", "loginItem", "privilegedHelper"] {
            XCTAssertTrue(app.descendants(matching: .any)["permission.\(kind).state"].firstMatch.waitForExistence(timeout: 3), kind)
        }
        // Nothing is requested at launch: the helper is reported as unavailable, never installed.
        let helper = app.descendants(matching: .any)["permission.privilegedHelper.state"].firstMatch
        XCTAssertTrue(helper.label.contains("Unavailable"), helper.label)
        // Fan control shows an honest unavailable state instead of a control.
        open("sensors", in: app)
        let fanControl = app.buttons["sensors.fanControl"]
        if fanControl.waitForExistence(timeout: 8) {
            fanControl.click()
            XCTAssertTrue(app.staticTexts["Fan control is unavailable"].waitForExistence(timeout: 3))
        }
    }

    // MARK: Menu bar

    func testEditCombinedInstrument() {
        let app = launch()
        open("menuBar", in: app)
        let combined = app.descendants(matching: .any)["menubar.item.combined"].firstMatch
        XCTAssertTrue(combined.waitForExistence(timeout: 5))
        combined.click()
        let add = app.descendants(matching: .any)["combined.add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.click()
        app.menuItems["Fan speed"].click()
        XCTAssertTrue(app.descendants(matching: .any)["combined.element.fanSpeed"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(waitForSetting { settings in
            let instruments = settings["instruments"] as? [[String: Any]] ?? []
            let combined = instruments.first { $0["kind"] as? String == "combined" }
            let elements = combined?["elements"] as? [[String: Any]] ?? []
            return elements.contains { $0["metric"] as? String == "fanSpeed" }
        })
    }

    private func instrument(_ kind: String, in settings: [String: Any]) -> [String: Any]? {
        (settings["instruments"] as? [[String: Any]])?.first { $0["kind"] as? String == kind }
    }

    func testTimeAndCalendarDisplayOptions() {
        let app = launch()
        open("menuBar", in: app)
        let row = app.descendants(matching: .any)["menubar.item.time"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.click()
        let content = app.descendants(matching: .any)["time.content"].firstMatch
        XCTAssertTrue(content.waitForExistence(timeout: 3))
        content.radioButtons["Calendar"].click()
        XCTAssertTrue(waitForSetting { self.instrument("time", in: $0)?["timeContent"] as? String == "calendar" })
        // The clock picker only applies when the time is shown.
        XCTAssertFalse(app.descendants(matching: .any)["display.mode"].firstMatch.exists)
        let style = app.descendants(matching: .any)["time.calendarStyle"].firstMatch
        XCTAssertTrue(style.waitForExistence(timeout: 3))
        style.radioButtons["Calendar icon"].click()
        XCTAssertTrue(waitForSetting { self.instrument("time", in: $0)?["calendarStyle"] as? String == "icon" })
        content.radioButtons["Time"].click()
        XCTAssertTrue(waitForSetting { self.instrument("time", in: $0)?["timeContent"] as? String == "time" })
        XCTAssertFalse(style.exists, "the calendar style only applies when the calendar is shown")
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "time-display-options"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testCPUBarsCanShowEveryCore() {
        let app = launch()
        open("menuBar", in: app)
        let row = app.descendants(matching: .any)["menubar.item.cpu"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.click()
        let mode = app.popUpButtons["display.mode"].firstMatch
        XCTAssertTrue(mode.waitForExistence(timeout: 3))
        mode.click()
        app.menuItems["Bars"].click()
        let bars = app.descendants(matching: .any)["display.cpuBars"].firstMatch
        XCTAssertTrue(bars.waitForExistence(timeout: 3), "the bars option appears in Bars mode")
        bars.radioButtons["Every core"].click()
        XCTAssertTrue(waitForSetting { settings in
            let display = self.instrument("cpu", in: settings)?["display"] as? [String: Any]
            return display?["mode"] as? String == "bar" && display?["cpuBars"] as? String == "cores"
        })
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "cpu-every-core"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testCalendarBrowsesMonthsAndReturnsToToday() {
        let app = launch()
        open("time", in: app)
        let next = app.buttons["calendar.next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["calendar.today"].exists, "no Today button while showing today")
        next.click()
        next.click()
        let today = app.buttons["calendar.today"].firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 3), "browsing away offers a way back")
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "calendar-browsed"
        shot.lifetime = .keepAlways
        add(shot)
        today.click()
        XCTAssertTrue(today.waitForNonExistence(timeout: 3))
    }

    func testSystemProcessesAreOptInAndExplained() {
        let app = launch()
        open("privacy", in: app)
        let state = app.descendants(matching: .any)["permission.systemProcesses.state"].firstMatch
        XCTAssertTrue(state.waitForExistence(timeout: 5))
        XCTAssertEqual(state.label, "Not requested")
        let include = app.buttons["permission.systemProcesses.request"].firstMatch
        include.scrollToVisible()
        include.click()
        XCTAssertTrue(waitForSetting { ($0["general"] as? [String: Any])?["includeSystemProcesses"] as? Bool == true })
        XCTAssertTrue(state.waitForLabel("Allowed", timeout: 3))
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "system-processes-permission"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testNetworkPageListsTopApps() {
        let app = launch()
        open("network", in: app)
        let apps = app.descendants(matching: .any)["network.apps"].firstMatch
        XCTAssertTrue(apps.waitForExistence(timeout: 10), "the Top apps list appears on the Network page")
    }

    func testComputePageListsTopGPUApps() {
        let app = launch()
        open("compute", in: app)
        let apps = app.descendants(matching: .any)["gpu.apps"].firstMatch
        XCTAssertTrue(apps.waitForExistence(timeout: 10), "the GPU's Top apps list appears on the CPU & GPU page")
    }

    func testStatusItemsOpenTheirMenus() {
        let app = launch(preset: "detailed", extra: ["-StatDeckQAHooks", "YES"])
        var clicked = 0
        // Status items expose their live accessibility label (not the button identifier).
        for (kind, prefix) in [("cpu", "CPU"), ("memory", "Memory"), ("network", "Download"), ("sensors", "Hottest"), ("power", "Battery")] {
            let item = app.statusItems.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
            guard item.waitForExistence(timeout: 10) else {
                XCTFail("status item \(kind) not found")
                continue
            }
            item.click()
            let openDetail = app.buttons["menu.openDetail"]
            if openDetail.waitForExistence(timeout: 3) {
                clicked += 1
            } else {
                // On a crowded menu bar macOS draws some status items behind the app's own
                // menus, where a click lands on the menu instead. Still check the item's menu.
                app.typeKey(.escape, modifierFlags: [])
                XCTContext.runActivity(named: "\(kind) item is covered at x=\(Int(item.frame.midX)); opening its menu directly") { _ in }
                DistributedNotificationCenter.default().postNotificationName(Notification.Name("app.statdeck.qa.menu"), object: kind,
                                                                             userInfo: nil, deliverImmediately: true)
                XCTAssertTrue(openDetail.waitForExistence(timeout: 5), "menu for \(kind) should open")
            }
            app.typeKey(.escape, modifierFlags: [])
        }
        XCTAssertGreaterThan(clicked, 0, "at least one status item should open its menu from a real click")
    }

    // MARK: Rules

    func testCreateAndTestRule() {
        let app = launch()
        open("rules", in: app)
        app.buttons["rules.new"].click()
        let name = app.textFields["ruleEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.click()
        name.typeKey("a", modifierFlags: .command)
        name.typeText("UI test rule")
        app.buttons["ruleEditor.save"].click()
        // Saving an enabled rule offers the notification explanation first; decline it here.
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 2) { notNow.click() }
        let test = app.buttons["rules.test.UI test rule"]
        XCTAssertTrue(test.waitForExistence(timeout: 3))
        test.click()
        XCTAssertTrue(app.descendants(matching: .any)["rules.history.test"].waitForExistence(timeout: 5),
                      "a test event should be recorded in rule history")
    }

    // MARK: Appearance and persistence

    func testChangeAppearanceAndRelaunch() {
        var app = launch()
        open("appearance", in: app)
        let dark = app.radioButtons["Dark"]
        XCTAssertTrue(dark.waitForExistence(timeout: 3))
        dark.click()
        XCTAssertTrue(waitForSetting { ($0["general"] as? [String: Any])?["appearance"] as? String == "dark" })
        app.terminate()
        app = launch(reset: false)
        open("appearance", in: app)
        XCTAssertTrue(app.radioButtons["Dark"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.radioButtons["Dark"].value as? Int, 1, "appearance should persist across relaunch")
    }

    func testLaunchAtLoginPreferenceIsVisible() {
        let app = launch()
        open("general", in: app)
        let toggle = app.descendants(matching: .any)["general.launchAtLogin"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.value as? Int, 0, "launch at login is off by default")
    }

    func testExportAndImportSettings() {
        let exportURL = URL(fileURLWithPath: dataDirectory + "-export.json")
        defer { try? FileManager.default.removeItem(at: exportURL) }
        let app = launch(extra: ["-StatDeckUITestSettingsFile", exportURL.path])
        open("general", in: app)
        app.buttons["general.export"].click()
        let deadline = Date().addingTimeInterval(6)
        while !FileManager.default.fileExists(atPath: exportURL.path) && Date() < deadline { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: exportURL.path), "export should write a file")
        let data = try? Data(contentsOf: exportURL)
        let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        XCTAssertEqual(object?["format"] as? String, "app.statdeck.settings")

        app.buttons["general.import"].click()
        XCTAssertTrue(app.buttons["import.confirm"].waitForExistence(timeout: 5), "import should show a preview before applying")
        app.buttons["import.confirm"].click()
        XCTAssertFalse(app.buttons["import.confirm"].waitForExistence(timeout: 2))

        // Malformed files are rejected without changing anything.
        try? Data("{\"format\":\"something-else\"}".utf8).write(to: exportURL)
        app.buttons["general.import"].click()
        XCTAssertTrue(app.staticTexts["This file is not a StatDeck settings export."].waitForExistence(timeout: 3))
    }

    func testResetAllDataReturnsToOnboarding() {
        let app = launch()
        open("general", in: app)
        let reset = app.buttons["general.resetAll"]
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        reset.click()
        // Confirmation dialogs appear as sheets; scope the query there (the Touch Bar mirrors the button).
        let confirm = app.sheets.buttons["Reset Everything"].firstMatch
        let fallback = app.dialogs.buttons["Reset Everything"].firstMatch
        if confirm.waitForExistence(timeout: 3) { confirm.click() } else { fallback.click() }
        XCTAssertTrue(app.staticTexts["Welcome to StatDeck"].waitForExistence(timeout: 5), "reset should show the welcome again")
    }
}

private extension XCUIElement {
    @MainActor func scrollToVisible() {
        var attempts = 0
        while !isHittable && attempts < 12 {
            XCUIApplication().windows.firstMatch.scroll(byDeltaX: 0, deltaY: -200)
            attempts += 1
        }
    }

    @MainActor func waitForLabel(_ label: String, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if self.label == label { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return self.label == label
    }
}

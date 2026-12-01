import CoreGraphics
import Foundation

@main
struct PresetChecks {
    static func main() throws {
        let checks = Self()
        checks.testFourAppRestoreTargetsOnlySavedDisplay()
        checks.testWindowFromSavedPresetThatMovedToAnotherDisplayIsSkipped()
        checks.testChangedTitleCanMatchStableIdentifierAndOtherWindowsAreNotClaimedTwice()
        checks.testDuplicateTitlesAcrossMonitorsRemainAmbiguous()
        checks.testSingleWindowFallbackRequiresSingleWindowAtBothEnds()
        checks.testDisconnectAndReconnectPreservesDisplayBindingAndOffsets()
        checks.testBoundaryOwnershipAndSmallerDisplay()
        try checks.testPresetsSurviveReloadAndCorruptedStorageThrows()
        print("8 preset checks passed")
    }
    private let wide = Display(id: 1, uuid: "wide", name: "Wide", bounds: CGRect(x: 0, y: 0, width: 3000, height: 1400), isMirrored: false)
    private let laptop = Display(id: 2, uuid: "laptop", name: "Laptop", bounds: CGRect(x: -1500, y: 150, width: 1500, height: 900), isMirrored: false)

    func testFourAppRestoreTargetsOnlySavedDisplay() {
        let displays = [wide, laptop]
        let apps = ["browser", "editor", "terminal", "calendar"]
        let savedWindows = apps.enumerated().map { i, app in
            window(app, title: "Work", x: CGFloat(i) * 700)
        }
        let otherWindow = window("browser", title: "Personal", x: -1100)
        let preset = Preset.capture(name: "Work", display: wide, displays: displays, windows: savedWindows + [otherWindow])
        let moved = apps.map { window($0, title: "Work", x: 500, width: 250) } + [otherWindow]
        expectEqual(preset.windows.count, 4)
        expectEqual(preset.matches(display: wide, displays: displays, windows: moved), [0, 1, 2, 3])
        expectEqual(preset.windows.map { wide.restoreFrame($0.relativeFrame) }, savedWindows.map(\.frame))
    }

    func testWindowFromSavedPresetThatMovedToAnotherDisplayIsSkipped() {
        let displays = [wide, laptop]
        let captured = [window("browser", title: "Work", x: 100), window("browser", title: "Personal", x: -1100)]
        let preset = Preset.capture(name: "Work", display: wide, displays: displays, windows: captured)
        let swapped = [window("browser", title: "Personal", x: 100), window("browser", title: "Work", x: -1100)]
        expectEqual(preset.matches(display: wide, displays: displays, windows: swapped), [nil])
    }

    func testChangedTitleCanMatchStableIdentifierAndOtherWindowsAreNotClaimedTwice() {
        let displays = [wide, laptop]
        let captured = [window("editor", id: "work", title: "Readme", x: 100),
                        window("editor", id: "personal", title: "Notes", x: 800)]
        let preset = Preset.capture(name: "Work", display: wide, displays: displays, windows: captured)
        let renamed = [window("editor", id: "personal", title: "Todo", x: 100),
                       window("editor", id: "work", title: "Draft", x: 800)]
        expectEqual(preset.matches(display: wide, displays: displays, windows: renamed), [1, 0])
        let collision = [window("editor", id: "work", title: "Notes", x: 100)]
        expectEqual(preset.matches(display: wide, displays: displays, windows: collision), [nil, nil])
    }

    func testDuplicateTitlesAcrossMonitorsRemainAmbiguous() {
        let displays = [wide, laptop]
        let windows = [window("browser", title: "New Tab", x: 100), window("browser", title: "New Tab", x: -1100)]
        let preset = Preset.capture(name: "Work", display: wide, displays: displays, windows: windows)
        expectEqual(preset.matches(display: wide, displays: displays, windows: windows), [nil])
        expectEqual(preset.matches(display: wide, displays: displays, windows: [windows[0]]), [nil])
    }

    func testSingleWindowFallbackRequiresSingleWindowAtBothEnds() {
        let displays = [wide, laptop]
        let preset = Preset.capture(name: "Work", display: wide, displays: displays,
                                    windows: [window("editor", title: "Old title", x: 100)])
        let newWindow = window("editor", title: "New title", x: 200)
        expectEqual(preset.matches(display: wide, displays: displays, windows: [newWindow]), [0])
        expectEqual(preset.matches(display: wide, displays: displays,
                                      windows: [newWindow, window("editor", x: -1100)]), [nil])
        expectEqual(preset.matches(display: wide, displays: displays,
                                      windows: [window("editor", title: "Old title", x: 100, adjustable: false)]), [nil])
    }

    func testDisconnectAndReconnectPreservesDisplayBindingAndOffsets() {
        let displays = [wide, laptop]
        let preset = Preset.capture(name: "Work", display: laptop, displays: displays,
                                    windows: [window("editor", x: -1350)])
        expectNil(Display.resolve(preset.displayUUID, in: [wide]))

        let reconnected = Display(id: 3, uuid: laptop.uuid, name: laptop.name,
                                  bounds: CGRect(x: 3000, y: -200, width: 1500, height: 900), isMirrored: false)
        expectEqual(Display.resolve(preset.displayUUID, in: [wide, reconnected]), reconnected)
        expectNil(Display.resolve(preset.displayUUID, in: [wide, laptop, reconnected]))
        let mirrored = Display(id: 3, uuid: laptop.uuid, name: laptop.name, bounds: wide.bounds, isMirrored: true)
        expectNil(Display.resolve(preset.displayUUID, in: [wide, mirrored]))
        expectEqual(reconnected.restoreFrame(preset.windows[0].relativeFrame),
                       CGRect(x: 3150, y: -150, width: 600, height: 400))
    }

    func testBoundaryOwnershipAndSmallerDisplay() {
        expectEqual(Display.owner(of: window("a", x: -400).frame, in: [laptop, wide]), laptop)
        expectNil(Display.owner(of: window("a", x: -300).frame, in: [laptop, wide]))
        expectEqual(laptop.restoreFrame(CGRect(x: 900, y: -100, width: 2000, height: 750)),
                       CGRect(x: -1500, y: 150, width: 1500, height: 750))
    }

    func testPresetsSurviveReloadAndCorruptedStorageThrows() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("presets.json")
        let store = PresetStore(url: url)
        expectEqual(try store.load().count, 0)

        let preset = Preset.capture(name: "Work", display: wide, displays: [wide],
                                    windows: [window("editor", title: "Draft", x: 50)])
        try store.save([preset])
        let presets = try store.load()
        expectEqual(presets.count, 1)
        let loaded = presets[0]
        expectEqual(loaded.id, preset.id)
        expectEqual(loaded.displayUUID, preset.displayUUID)
        expectEqual(loaded.windows.first?.relativeFrame, preset.windows.first?.relativeFrame)

        try Data("invalid".utf8).write(to: url)
        do {
            _ = try store.load()
            preconditionFailure("Expected invalid storage to throw")
        } catch is DecodingError {}
    }

    private func window(
        _ app: String, id: String? = nil, title: String? = nil, x: CGFloat, width: CGFloat = 600, adjustable: Bool = true
    ) -> WindowSnapshot {
        WindowSnapshot(bundleID: app, appName: app, identifier: id, title: title,
                       frame: CGRect(x: x, y: 200, width: width, height: 400), isAdjustable: adjustable)
    }
}

private func expectEqual<T: Equatable>(_ actual: T, _ expected: T, line: UInt = #line) {
    precondition(actual == expected, "Expected \(expected), got \(actual)", line: line)
}

private func expectNil<T>(_ actual: T?, line: UInt = #line) {
    precondition(actual == nil, "Expected nil, got \(String(describing: actual))", line: line)
}

import AppKit
import ApplicationServices

struct Desktop {
    struct Application {
        let pid: pid_t
        let bundleID: String
        let name: String
    }

    struct Window {
        let element: AXUIElement
        let snapshot: WindowSnapshot
    }

    struct RestoreResult {
        var restored = 0
        var unmatched: [String] = []
        var failed: [String] = []
        var displaysChanged = false
    }

    static func displays() -> [Display] {
        let names = Dictionary(uniqueKeysWithValues: NSScreen.screens.compactMap { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                .map { ($0.uint32Value, screen.localizedName) }
        })
        return displays(names: names)
    }

    private static func displays(names: [CGDirectDisplayID: String]) -> [Display] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).compactMap { id in
            guard let rawUUID = CGDisplayCreateUUIDFromDisplayID(id),
                  let uuid = CFUUIDCreateString(nil, rawUUID.takeRetainedValue()) else { return nil }
            return Display(id: id, uuid: uuid as String, name: names[id] ?? "Display",
                           bounds: CGDisplayBounds(id), isMirrored: CGDisplayIsInMirrorSet(id) != 0)
        }
    }

    static func hasSameDisplays(_ expected: [Display]) -> Bool {
        let names = Dictionary(uniqueKeysWithValues: expected.map { ($0.id, $0.name) })
        return displays(names: names).sorted { $0.id < $1.id } == expected.sorted { $0.id < $1.id }
    }

    static func applications() -> [Application] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, !app.isHidden, let bundleID = app.bundleIdentifier
            else { return nil }
            return Application(pid: app.processIdentifier, bundleID: bundleID, name: app.localizedName ?? bundleID)
        }
    }

    static func windows(in apps: [Application]) -> [Window] {
        let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        var visible: [pid_t: [CGRect]] = [:]
        for entry in entries {
            guard entry[kCGWindowLayer as String] as? Int == 0,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { continue }
            visible[pid, default: []].append(frame)
        }
        return apps.flatMap { app -> [Window] in
            guard let visibleFrames = visible[app.pid] else { return [] }
            let application = AXUIElementCreateApplication(app.pid)
            AXUIElementSetMessagingTimeout(application, 0.5)
            guard let elements = attribute(application, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
            var frames: [CGRect] = []
            var windows: [AXUIElement] = []
            for element in elements {
                guard attribute(element, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                      !isExcluded(element), let bounds = frame(of: element) else { continue }
                frames.append(bounds)
                windows.append(element)
            }
            return windows.indices.map { index in
                let element = windows[index]
                let bounds = frames[index]
                // If an off-Space window shares a frame with a visible window, neither
                // is safe to move unless there are enough visible windows at that frame.
                let visibleCount = visibleFrames.filter { $0.approximatelyEquals(bounds) }.count
                let accessibilityCount = frames.filter { $0.approximatelyEquals(bounds) }.count
                return Window(element: element, snapshot: WindowSnapshot(
                    bundleID: app.bundleID, appName: app.name,
                    identifier: nonemptyString(attribute(element, kAXIdentifierAttribute)),
                    title: nonemptyString(attribute(element, kAXTitleAttribute)),
                    frame: bounds,
                    isAdjustable: visibleCount >= accessibilityCount
                        && isSettable(element, kAXPositionAttribute) && isSettable(element, kAXSizeAttribute)
                ))
            }
        }
    }

    static func restore(_ preset: Preset, display: Display, displays: [Display], windows: [Window]) -> RestoreResult {
        let matches = preset.matches(display: display, displays: displays, windows: windows.map(\.snapshot))
        var result = RestoreResult()
        for (saved, match) in zip(preset.windows, matches) {
            guard hasSameDisplays(displays) else {
                result.displaysChanged = true
                break
            }
            guard let match else {
                result.unmatched.append(saved.appName)
                continue
            }
            let element = windows[match].element
            guard !isExcluded(element), let current = frame(of: element),
                  Display.owner(of: current, in: displays) == display else {
                result.unmatched.append(saved.appName)
                continue
            }
            let destination = display.restoreFrame(saved.relativeFrame)
            guard hasSameDisplays(displays) else {
                result.displaysChanged = true
                break
            }
            if current.approximatelyEquals(destination) {
                result.restored += 1
                continue
            }
            // Moving first gives apps room to resize a window previously near an edge.
            var position = destination.origin
            var size = destination.size
            guard let positionValue = AXValueCreate(.cgPoint, &position),
                  let sizeValue = AXValueCreate(.cgSize, &size) else {
                result.failed.append(saved.appName)
                continue
            }
            if current.origin != destination.origin {
                AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, positionValue)
            }
            if current.size != destination.size, hasSameDisplays(displays) {
                AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
            }
            if hasSameDisplays(displays), let moved = frame(of: element), moved.origin != destination.origin {
                AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, positionValue)
            }
            guard hasSameDisplays(displays) else {
                result.displaysChanged = true
                break
            }
            if let actual = frame(of: element), actual.approximatelyEquals(destination) {
                result.restored += 1
            } else {
                result.failed.append(saved.appName)
            }
        }
        return result
    }

    private static func nonemptyString(_ value: CFTypeRef?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    private static func isExcluded(_ element: AXUIElement) -> Bool {
        attribute(element, kAXMinimizedAttribute) as? Bool == true
            || attribute(element, "AXFullScreen") as? Bool == true
    }

    private static func attribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
        else { return nil }
        return value
    }

    private static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success
            && settable.boolValue
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let dimensions = attribute(element, kAXSizeAttribute), CFGetTypeID(dimensions) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(dimensions as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }
}

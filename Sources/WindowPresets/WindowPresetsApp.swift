import AppKit
import ApplicationServices
import Carbon

@main
final class WindowPresetsApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let menu = NSMenu()
    private let worker = DispatchQueue(label: "com.the-sides.macos-window-presets.desktop")
    private let store = PresetStore(url: URL.applicationSupportDirectory
        .appendingPathComponent("Window Presets", isDirectory: true)
        .appendingPathComponent("presets.json"))
    private var statusItem: NSStatusItem?
    private var busy = false
    private var menuIsOpen = false
    private var shortcut: EventHotKeyRef?
    private var shortcutHandler: EventHandlerRef?

    static func main() {
        let app = NSApplication.shared
        let delegate = WindowPresetsApp()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: "Window Presets")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = registerShortcut() ? "Window Presets (⌃⌥⌘W)" : "Window Presets"
        item.button?.setAccessibilityLabel("Window Presets")
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let shortcut { UnregisterEventHotKey(shortcut) }
        if let shortcutHandler { RemoveEventHandler(shortcutHandler) }
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        menuIsOpen = false
    }

    private func registerShortcut() -> Bool {
        let target = GetApplicationEventTarget()
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let handlerStatus = InstallEventHandler(target, { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let app = Unmanaged<WindowPresetsApp>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { app.openMenuAtPointer() }
            return noErr
        }, 1, &eventType, context, &shortcutHandler)

        guard handlerStatus == noErr else {
            NSLog("Window Presets could not install the keyboard shortcut handler (%d).", handlerStatus)
            return false
        }
        let hotKey = EventHotKeyID(signature: 0x57505253, id: 1) // WPRS
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_W), UInt32(controlKey | optionKey | cmdKey),
                                         hotKey, target, UInt32(kEventHotKeyExclusive), &shortcut)
        if status != noErr, let shortcutHandler {
            RemoveEventHandler(shortcutHandler)
            self.shortcutHandler = nil
            NSLog("Window Presets could not register Control-Option-Command-W (%d).", status)
        }
        return status == noErr
    }

    private func openMenuAtPointer() {
        guard !menuIsOpen, NSApp.modalWindow == nil else { return }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        defer {
            menu.addItem(.separator())
            menu.addItem(item("Quit Window Presets", action: #selector(quit)))
        }

        guard !busy else {
            menu.addItem(item("Working…"))
            return
        }
        let trusted = AXIsProcessTrusted()
        if !trusted {
            menu.addItem(item("Enable Accessibility…", action: #selector(requestPermission)))
            menu.addItem(.separator())
        }

        let displays = Desktop.displays()
        let saveMenu = NSMenu()
        saveMenu.autoenablesItems = false
        for display in displays {
            let available = trusted && Display.resolve(display.uuid, in: displays) != nil
            saveMenu.addItem(item(displayLabel(display, among: displays),
                                  action: available ? #selector(capture(_:)) : nil, value: display.uuid))
        }
        addSubmenu("Save Preset…", saveMenu, enabled: saveMenu.items.contains(where: \.isEnabled))

        let presets: [Preset]
        do {
            presets = try store.load()
        } catch {
            menu.addItem(item("Preset Storage Error…", action: #selector(showStorageError)))
            return
        }
        menu.addItem(.separator())
        guard !presets.isEmpty else {
            menu.addItem(item("No saved presets"))
            return
        }

        let applyMenu = NSMenu()
        applyMenu.autoenablesItems = false
        let deleteMenu = NSMenu()
        deleteMenu.autoenablesItems = false
        for preset in presets.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            let display = Display.resolve(preset.displayUUID, in: displays)
            let displayName = display.map { displayLabel($0, among: displays) } ?? preset.displayName
            let label = "\(preset.name) · \(displayName)"
            let available = trusted && display != nil
            applyMenu.addItem(item(display == nil ? "\(label) (Unavailable)" : label,
                                   action: available ? #selector(apply(_:)) : nil, value: preset.id))
            deleteMenu.addItem(item(label, action: #selector(deletePreset(_:)), value: preset.id))
        }
        addSubmenu("Apply Preset", applyMenu)
        addSubmenu("Delete Preset…", deleteMenu)
    }

    private func addSubmenu(_ title: String, _ submenu: NSMenu, enabled: Bool = true) {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.submenu = submenu
        parent.isEnabled = enabled
        menu.addItem(parent)
    }

    private func item(_ title: String, action: Selector? = nil, value: Any? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        item.isEnabled = action != nil
        return item
    }

    private func displayLabel(_ display: Display, among displays: [Display]) -> String {
        if display.isMirrored { return "\(display.name) (Mirrored)" }
        if display.id == CGMainDisplayID() { return "\(display.name) (Main)" }
        if displays.filter({ $0.name == display.name }).count > 1 {
            return "\(display.name) (\(Int(display.bounds.minX)), \(Int(display.bounds.minY)))"
        }
        return display.name
    }

    @objc private func requestPermission() {
        guard !AXIsProcessTrusted() else { return }
        guard confirm(
            "Allow Window Presets to move windows",
            "Enable Window Presets in Accessibility settings. If it already shows as enabled, remove that entry with the minus button, then use the plus button to add the current app from \(Bundle.main.bundlePath).",
            button: "Open Accessibility Settings"
        ) else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        if let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(settings)
        }
    }

    private func performOnDisplay<T>(
        _ uuid: String, operation: @escaping (Display, [Display], [Desktop.Window]) -> T,
        completion: @escaping (T) -> Void
    ) {
        guard !busy else { return }
        guard AXIsProcessTrusted() else { requestPermission(); return }
        let displays = Desktop.displays()
        guard let display = Display.resolve(uuid, in: displays) else {
            alert("Display unavailable", "Connect the saved display in extended desktop mode.")
            return
        }
        let apps = Desktop.applications()
        busy = true
        worker.async {
            let windows = Desktop.windows(in: apps)
            let result = Desktop.hasSameDisplays(displays) ? operation(display, displays, windows) : nil
            DispatchQueue.main.async {
                self.busy = false
                if let result {
                    completion(result)
                } else {
                    self.alert("Displays changed", "Try again once the displays are connected and arranged.")
                }
            }
        }
    }

    @objc private func capture(_ sender: NSMenuItem) {
        guard let uuid = sender.representedObject as? String else { return }
        performOnDisplay(uuid) { display, displays, windows in
            Preset.capture(name: "", display: display, displays: displays, windows: windows.map(\.snapshot))
        } completion: { captured in
            guard !captured.windows.isEmpty else {
                self.alert("No adjustable windows", "Open a regular app window on \(captured.displayName) and try again.")
                return
            }
            self.namePreset(captured)
        }
    }

    private func namePreset(_ captured: Preset) {
        let dialog = NSAlert()
        dialog.messageText = "Save Preset"
        dialog.informativeText = "\(captured.windows.count) window(s) on \(captured.displayName)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 275, height: 24))
        field.placeholderString = "Preset name"
        dialog.accessoryView = field
        dialog.window.initialFirstResponder = field
        dialog.addButton(withTitle: "Save")
        dialog.addButton(withTitle: "Cancel")
        while run(dialog) == .alertFirstButtonReturn {
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else {
                dialog.informativeText = "Enter a name for this preset."
                continue
            }
            do {
                var presets = try store.load()
                if let existing = presets.firstIndex(where: {
                    $0.displayUUID == captured.displayUUID && $0.name.caseInsensitiveCompare(name) == .orderedSame
                }) {
                    guard confirm("Replace “\(presets[existing].name)”?", "Save the current layout on \(captured.displayName).",
                                  button: "Replace") else { return }
                    presets.remove(at: existing)
                }
                presets.append(Preset(name: name, displayUUID: captured.displayUUID,
                                      displayName: captured.displayName, windows: captured.windows))
                try store.save(presets)
            } catch {
                alert("Couldn’t save preset", error.localizedDescription)
            }
            return
        }
    }

    @objc private func apply(_ sender: NSMenuItem) {
        guard let preset = selectedPreset(sender) else { return }
        performOnDisplay(preset.displayUUID) { display, displays, windows in
            Desktop.restore(preset, display: display, displays: displays, windows: windows)
        } completion: { result in
            guard result.restored != preset.windows.count || result.displaysChanged else { return }
            var details = ["Restored \(result.restored) of \(preset.windows.count) windows."]
            if !result.unmatched.isEmpty {
                details.append("No safe match on the saved display: \(self.appList(result.unmatched)).")
            }
            if !result.failed.isEmpty {
                details.append("Couldn’t set the saved size or position: \(self.appList(result.failed)).")
            }
            if result.displaysChanged { details.append("Restore stopped because the display arrangement changed.") }
            self.alert(preset.name, details.joined(separator: "\n\n"))
        }
    }

    private func appList(_ apps: [String]) -> String {
        Dictionary(grouping: apps, by: { $0 }).sorted { $0.key < $1.key }.map { name, group in
            group.count == 1 ? name : "\(name) (\(group.count))"
        }.joined(separator: ", ")
    }

    @objc private func deletePreset(_ sender: NSMenuItem) {
        guard let preset = selectedPreset(sender),
              confirm("Delete “\(preset.name)”?", "Remove the saved layout for \(preset.displayName).", button: "Delete")
        else { return }
        do {
            try store.save(store.load().filter { $0.id != preset.id })
        } catch {
            alert("Couldn’t delete preset", error.localizedDescription)
        }
    }

    private func selectedPreset(_ sender: NSMenuItem) -> Preset? {
        guard let id = sender.representedObject as? UUID else { return nil }
        do {
            return try store.load().first { $0.id == id }
        } catch {
            alert("Couldn’t read presets", error.localizedDescription)
            return nil
        }
    }

    @objc private func showStorageError() {
        do {
            _ = try store.load()
        } catch {
            alert("Couldn’t read presets", error.localizedDescription)
        }
    }

    private func confirm(_ title: String, _ detail: String, button: String) -> Bool {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = detail
        dialog.addButton(withTitle: button)
        dialog.addButton(withTitle: "Cancel")
        return run(dialog) == .alertFirstButtonReturn
    }

    private func alert(_ title: String, _ detail: String) {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = detail
        dialog.addButton(withTitle: "OK")
        _ = run(dialog)
    }

    private func run(_ dialog: NSAlert) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        return dialog.runModal()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

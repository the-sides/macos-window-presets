import CoreGraphics
import Foundation

struct Display: Equatable {
    let id: CGDirectDisplayID
    let uuid: String
    let name: String
    let bounds: CGRect
    let isMirrored: Bool

    static func resolve(_ uuid: String, in displays: [Self]) -> Self? {
        let matches = displays.filter { $0.uuid == uuid }
        guard matches.count == 1, let display = matches.first, !display.isMirrored else { return nil }
        return display
    }

    static func owner(of frame: CGRect, in displays: [Self]) -> Self? {
        var best: Self?
        var largestArea: CGFloat = 0
        for display in displays {
            let overlap = frame.intersection(display.bounds)
            guard !overlap.isNull, !overlap.isEmpty else { continue }
            let area = overlap.width * overlap.height
            if area > largestArea {
                largestArea = area
                best = display
            } else if area == largestArea {
                best = nil
            }
        }
        return best
    }

    func relativeFrame(_ frame: CGRect) -> CGRect {
        frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
    }

    func restoreFrame(_ relativeFrame: CGRect) -> CGRect {
        let width = min(relativeFrame.width, bounds.width)
        let height = min(relativeFrame.height, bounds.height)
        let x = min(max(relativeFrame.minX, 0), bounds.width - width) + bounds.minX
        let y = min(max(relativeFrame.minY, 0), bounds.height - height) + bounds.minY
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

struct WindowSnapshot {
    let bundleID: String
    let appName: String
    let identifier: String?
    let title: String?
    let frame: CGRect
    let isAdjustable: Bool
}

struct SavedWindow: Codable {
    let bundleID: String
    let appName: String
    let identifier: String?
    let title: String?
    let wasOnlyWindow: Bool
    let relativeFrame: CGRect
}

struct Preset: Codable {
    var id = UUID()
    let name: String
    let displayUUID: String
    let displayName: String
    let windows: [SavedWindow]

    static func capture(
        name: String, display: Display, displays: [Display], windows: [WindowSnapshot]
    ) -> Self {
        let apps = Dictionary(grouping: windows, by: \.bundleID)
        let saved = windows.compactMap { window -> SavedWindow? in
            guard window.isAdjustable, Display.owner(of: window.frame, in: displays) == display,
                  let appWindows = apps[window.bundleID] else { return nil }
            let identifier = window.identifier.flatMap { candidate in
                appWindows.filter { $0.identifier == candidate }.count == 1 ? candidate : nil
            }
            let title = window.title.flatMap { candidate in
                appWindows.filter { $0.title == candidate }.count == 1 ? candidate : nil
            }
            return SavedWindow(
                bundleID: window.bundleID, appName: window.appName, identifier: identifier,
                title: title, wasOnlyWindow: appWindows.count == 1,
                relativeFrame: display.relativeFrame(window.frame)
            )
        }
        return Self(name: name, displayUUID: display.uuid, displayName: display.name, windows: saved)
    }

    func matches(display: Display, displays: [Display], windows: [WindowSnapshot]) -> [Int?] {
        let apps = Dictionary(grouping: windows.indices) { windows[$0].bundleID }
        let candidates = self.windows.map { saved -> Int? in
            guard let appWindows = apps[saved.bundleID] else { return nil }
            func uniqueMatch(_ value: String?, by keyPath: KeyPath<WindowSnapshot, String?>) -> Int? {
                guard let value else { return nil }
                let matching = appWindows.filter { windows[$0][keyPath: keyPath] == value }
                return matching.count == 1 ? matching.first : nil
            }

            let byID = uniqueMatch(saved.identifier, by: \.identifier)
            let byTitle = uniqueMatch(saved.title, by: \.title)
            if let byID, let byTitle, byID != byTitle { return nil }

            var candidate = byID ?? byTitle
            if candidate == nil, saved.wasOnlyWindow, appWindows.count == 1,
               let only = appWindows.first {
                if let savedID = saved.identifier, let currentID = windows[only].identifier,
                   savedID != currentID { return nil }
                candidate = only
            }

            guard let candidate, windows[candidate].isAdjustable,
                  Display.owner(of: windows[candidate].frame, in: displays) == display else { return nil }
            return candidate
        }
        let claims = Dictionary(grouping: candidates.compactMap { $0 }, by: { $0 })
        return candidates.map { candidate in
            candidate.flatMap { claims[$0]?.count == 1 ? $0 : nil }
        }
    }
}

struct PresetStore {
    let url: URL

    func load() throws -> [Preset] {
        do {
            return try JSONDecoder().decode([Preset].self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    func save(_ presets: [Preset]) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(presets).write(to: url, options: .atomic)
    }
}

extension CGRect {
    func approximatelyEquals(_ other: CGRect, tolerance: CGFloat = 2) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance
            && abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}

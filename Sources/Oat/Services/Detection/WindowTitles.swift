import CoreGraphics

/// Titles of the user's open windows, so Oat can tell which call they're in
/// (a Meet tab is titled "Meet - abc-defg-hij"). macOS only shows other apps'
/// titles once Oat has Screen & System Audio Recording permission, the same
/// one system audio needs; without it this returns nothing and matching falls
/// back to the calendar.
enum WindowTitles {
    static func all() -> [String] {
        let options: CGWindowListOption = [.excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return windows.compactMap { window in
            // Layer 0 holds normal app windows (not menus or the Dock).
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let name = window[kCGWindowName as String] as? String, !name.isEmpty else { return nil }
            return name
        }
    }
}

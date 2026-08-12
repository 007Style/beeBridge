// MARK: - AppVersion
//
// Single source of truth for the app version string.
// Bump this on every build that produces a distributable .dmg.
// The DMG filename and the Settings About section both read from here.

enum AppVersion {
    static let current = "0.2.0"
    static let build   = "1"       // increment on every compile
    static let display = "v\(current) (alpha)"
}

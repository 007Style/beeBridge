import Foundation
import os.log

// MARK: - BeeLogger

/// Thin wrapper around `os.Logger` providing per-category loggers for BeeBridge.
/// Subsystem: `com.beebridge.app`

enum LogCategory: String {
    case bluetooth = "bluetooth"
    case input     = "input"
    case clipboard = "clipboard"
    case hive      = "hive"
    case ui        = "ui"
    case latency   = "latency"
}

/// Returns a pre-configured `Logger` for the given category.
func logger(category: LogCategory) -> Logger {
    Logger(subsystem: "com.beebridge.app", category: category.rawValue)
}

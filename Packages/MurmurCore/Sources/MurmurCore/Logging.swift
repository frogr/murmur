import os

/// Central logging entry point. Every package logs through this so subsystem
/// naming stays consistent and future apps inherit the same scheme.
public enum Log {
    public static let subsystem = "com.murmur"

    public static func logger(category: String) -> Logger {
        Logger(subsystem: subsystem, category: category)
    }
}

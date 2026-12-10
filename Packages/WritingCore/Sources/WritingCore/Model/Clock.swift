import Foundation

/// Source of "now" for every model operation that touches time.
/// Named `WallClock` to avoid clashing with the standard library's `Clock` protocol.
public protocol WallClock: Sendable {
    func now() -> Date
}

/// The real clock. Dates are rounded to whole milliseconds so that they
/// survive a JSON round-trip (the file format stores millisecond precision).
public struct SystemClock: WallClock {
    public init() {}
    public func now() -> Date { Date().millisecondPrecision }
}

/// A clock that only moves when told to. Used by tests and previews.
public final class ManualClock: WallClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    public init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        current = start.millisecondPrecision
    }

    public func now() -> Date {
        lock.withLock { current }
    }

    public func set(_ date: Date) {
        lock.withLock { current = date.millisecondPrecision }
    }

    public func advance(by seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds).millisecondPrecision }
    }
}

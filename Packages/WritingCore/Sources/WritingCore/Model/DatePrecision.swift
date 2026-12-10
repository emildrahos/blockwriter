import Foundation

extension Date {
    /// Whole milliseconds since the reference date. The file format stores
    /// dates with millisecond precision, so every date the model creates is
    /// normalised to an exact millisecond and survives a JSON round-trip.
    var millisecondsSinceReferenceDate: Int64 {
        Int64((timeIntervalSinceReferenceDate * 1000).rounded())
    }

    init(millisecondsSinceReferenceDate ms: Int64) {
        self.init(timeIntervalSinceReferenceDate: Double(ms) / 1000)
    }

    /// This date rounded to the nearest millisecond.
    public var millisecondPrecision: Date {
        Date(millisecondsSinceReferenceDate: millisecondsSinceReferenceDate)
    }
}

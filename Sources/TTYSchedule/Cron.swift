import Foundation

/// A five-field crontab(5) schedule: minute, hour, day of month, month,
/// day of week, in local wall-clock time.
///
/// Each field is a bitset, so finding the next run skips whole months, days
/// and hours that cannot match instead of testing every minute: about a
/// microsecond a call, where stepping minute by minute takes up to seconds
/// for a date that comes round once in four years.
///
/// The semantics are cron's, pinned by tests:
/// - when both day of month and day of week are restricted, a day matching
///   either is enough;
/// - 0 and 7 are both Sunday; names (`MON`, `JAN`) and the `@daily` family
///   are accepted;
/// - a time skipped as clocks go forward runs when the clock reaches it on
///   the far side (2:30 becomes 3:30); a time repeated as clocks go back runs
///   once, at its first occurrence;
/// - an expression no date can match is refused when it is parsed.
public struct CronSchedule: Sendable, Hashable, CustomStringConvertible {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        case fieldCount(Int)
        case invalid(field: String, text: String)
        case neverRuns

        public var description: String {
            switch self {
            case .fieldCount(let count):
                "A schedule has five fields -- minute, hour, day, month, weekday -- not \(count)."
            case .invalid(let field, let text): "“\(text)” is not a valid \(field)."
            case .neverRuns: "No date matches this schedule, so it would never run."
            }
        }
    }

    /// The text it was parsed from, as written.
    public let expression: String
    let minutes: UInt64
    let hours: UInt32
    let days: UInt32
    let months: UInt16
    let weekdays: UInt8
    let daysRestricted: Bool
    let weekdaysRestricted: Bool

    public var description: String { expression }

    public init(_ text: String) throws(Failure) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let expanded = Self.macros[trimmed.lowercased()] ?? trimmed
        let fields = expanded.split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count == 5 else { throw .fieldCount(fields.count) }
        let m = try Self.bits(fields[0], "minute", 0...59, names: [:])
        let h = try Self.bits(fields[1], "hour", 0...23, names: [:])
        let d = try Self.bits(fields[2], "day of the month", 1...31, names: [:])
        let mo = try Self.bits(fields[3], "month", 1...12, names: Self.monthNames)
        var w = try Self.bits(fields[4], "day of the week", 0...7, names: Self.dayNames)
        if w & (1 << 7) != 0 { w = (w | 1) & 0x7f }
        expression = trimmed
        minutes = m
        hours = UInt32(h)
        days = UInt32(d)
        months = UInt16(mo)
        weekdays = UInt8(w)
        daysRestricted = !fields[2].hasPrefix("*")
        weekdaysRestricted = !fields[4].hasPrefix("*")
        // Nine years covers February 29th falling on a given weekday.
        let reference = DateComponents(year: 2026, month: 1, day: 1, hour: 0, minute: 0)
        if search(from: reference, years: 9) == nil { throw .neverRuns }
    }

    /// The first run strictly after `date`, or nil if none comes within the
    /// next nine years.
    ///
    /// Of `calendar` only the time zone counts. The fields are Gregorian, as
    /// cron's are: in a Mac's Buddhist or Islamic calendar the year, month
    /// and day are other numbers, and fall on other weekdays here.
    public func next(after date: Date, in calendar: Calendar = .autoupdatingCurrent) -> Date? {
        let zone = calendar.timeZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute]
        var start = calendar.dateComponents(fields, from: date.addingTimeInterval(60))
        for _ in 0..<4 {
            guard let found = search(from: start, years: 9), let when = calendar.date(from: found) else { return nil }
            // A wall time repeated as clocks go back maps to its first
            // occurrence; if that is not after `date`, look past it.
            if when > date { return when }
            start = found
            start.minute = (found.minute ?? 0) + 1
        }
        return nil
    }

    /// The latest run in `(after, through]`, and how many runs fell in it:
    /// what a scheduler that was not looking -- asleep, quit -- missed.
    public func latest(
        after start: Date, through end: Date, in calendar: Calendar = .autoupdatingCurrent
    ) -> (date: Date, count: Int)? {
        var cursor = start
        var last: Date?
        var count = 0
        while let next = next(after: cursor, in: calendar), next <= end {
            last = next
            count += 1
            cursor = next
        }
        return last.map { ($0, count) }
    }

    // MARK: - Search

    /// Field-skip search in wall-clock terms. Calendar is asked only to
    /// turn the answer into a date, by the caller.
    func search(from c: DateComponents, years: Int) -> DateComponents? {
        var y = c.year ?? 2026
        var mo = c.month ?? 1
        var d = c.day ?? 1
        var h = c.hour ?? 0
        var mi = c.minute ?? 0
        let limit = y + years
        func nextDay() {
            d += 1
            h = 0
            mi = 0
            if d > Self.daysIn(y, mo) {
                d = 1
                mo += 1
                if mo > 12 {
                    mo = 1
                    y += 1
                }
            }
        }
        while y <= limit {
            guard let m2 = Self.nextBit(months, mo) else {
                y += 1
                mo = 1
                d = 1
                h = 0
                mi = 0
                continue
            }
            if m2 != mo {
                mo = m2
                d = 1
                h = 0
                mi = 0
            }
            if d > Self.daysIn(y, mo) || !dayMatches(y, mo, d) {
                nextDay()
                continue
            }
            guard let h2 = Self.nextBit(hours, h) else {
                nextDay()
                continue
            }
            if h2 != h {
                h = h2
                mi = 0
            }
            guard let mi2 = Self.nextBit(minutes, mi) else {
                h += 1
                mi = 0
                if h > 23 { nextDay() }
                continue
            }
            return DateComponents(year: y, month: mo, day: d, hour: h, minute: mi2)
        }
        return nil
    }

    func dayMatches(_ y: Int, _ m: Int, _ d: Int) -> Bool {
        let dom = days & (1 << UInt32(d)) != 0
        let dow = weekdays & (1 << UInt8(Self.weekday(y, m, d))) != 0
        // crontab(5): when both are restricted, either one matching is enough.
        if daysRestricted && weekdaysRestricted { return dom || dow }
        return dom && dow
    }

    static func daysIn(_ y: Int, _ m: Int) -> Int {
        switch m {
        case 2: (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    /// Sakamoto's method; 0 is Sunday.
    static func weekday(_ y: Int, _ m: Int, _ d: Int) -> Int {
        let t = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4]
        let yy = m < 3 ? y - 1 : y
        return (yy + yy / 4 - yy / 100 + yy / 400 + t[m - 1] + d) % 7
    }

    /// The lowest set bit at or above `from`.
    static func nextBit<T: FixedWidthInteger>(_ set: T, _ from: Int) -> Int? {
        guard from >= 0, from < T.bitWidth else { return nil }
        let masked = set & (~T(0) << T(from))
        return masked == 0 ? nil : masked.trailingZeroBitCount
    }

    // MARK: - Parsing

    static let macros = [
        "@yearly": "0 0 1 1 *", "@annually": "0 0 1 1 *", "@monthly": "0 0 1 * *", "@weekly": "0 0 * * 0",
        "@daily": "0 0 * * *", "@midnight": "0 0 * * *", "@hourly": "0 * * * *",
    ]
    static let dayNames = ["sun": 0, "mon": 1, "tue": 2, "wed": 3, "thu": 4, "fri": 5, "sat": 6]
    static let monthNames = [
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "oct": 10,
        "nov": 11, "dec": 12,
    ]

    static func bits(
        _ text: String, _ field: String, _ range: ClosedRange<Int>, names: [String: Int]
    ) throws(Failure) -> UInt64 {
        func value(_ token: Substring) throws(Failure) -> Int {
            if let number = Int(token), range.contains(number) { return number }
            if let named = names[token.lowercased()] { return named }
            throw .invalid(field: field, text: text)
        }
        var out: UInt64 = 0
        for part in text.split(separator: ",", omittingEmptySubsequences: false) {
            let pieces = part.split(separator: "/", omittingEmptySubsequences: false)
            guard pieces.count <= 2, let span = pieces.first, !span.isEmpty else {
                throw .invalid(field: field, text: text)
            }
            var step = 1
            if pieces.count == 2 {
                guard let parsed = Int(pieces[1]), parsed > 0 else { throw .invalid(field: field, text: text) }
                step = parsed
            }
            var low = range.lowerBound
            var high = range.upperBound
            if span != "*" {
                let ends = span.split(separator: "-", omittingEmptySubsequences: false)
                guard ends.count <= 2 else { throw .invalid(field: field, text: text) }
                low = try value(ends[0])
                // `5/15` means from 5 to the end, as in Vixie cron.
                high = ends.count == 2 ? try value(ends[1]) : (pieces.count == 2 ? range.upperBound : low)
                guard low <= high else { throw .invalid(field: field, text: text) }
            }
            for bit in stride(from: low, through: high, by: step) { out |= 1 << UInt64(bit) }
        }
        return out
    }
}

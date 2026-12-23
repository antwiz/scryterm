import Foundation
import Testing

@testable import TTYSchedule

/// New York, for its daylight-saving changes: 2027-03-14 02:00 jumps to
/// 03:00, and 2027-11-07 02:00 falls back to 01:00.
let newYork: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    return calendar
}()

func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, in calendar: Calendar = newYork) -> Date {
    calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}

func local(_ date: Date?, in calendar: Calendar = newYork) -> String {
    guard let date else { return "never" }
    let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .timeZone], from: date)
    let zone = calendar.timeZone.abbreviation(for: date) ?? ""
    return String(format: "%04d-%02d-%02d %02d:%02d ", c.year!, c.month!, c.day!, c.hour!, c.minute!) + zone
}

struct CronParsingTests {
    @Test func fieldsListsRangesStepsAndNames() throws {
        let cron = try CronSchedule("5,10-12,*/20 9 * JAN-MAR MON-FRI")
        let minutes = [0, 5, 10, 11, 12, 20, 40].reduce(UInt64(0)) { $0 | 1 << UInt64($1) }
        #expect(cron.minutes == minutes)
        #expect(cron.months == 0b1110)
        #expect(cron.weekdays == 0b0111110)
    }

    @Test func sevenIsSundayAndMacrosExpand() throws {
        #expect(try CronSchedule("0 0 * * 7").weekdays == 1)
        #expect(try CronSchedule("@daily").next(after: date(2026, 12, 1, 10), in: newYork) == date(2026, 12, 2))
        #expect(try CronSchedule("@hourly").next(after: date(2026, 12, 1, 10, 5), in: newYork) == date(2026, 12, 1, 11))
    }

    @Test func malformedExpressionsSayWhatIsWrong() {
        #expect(throws: CronSchedule.Failure.fieldCount(4)) { try CronSchedule("0 9 * *") }
        #expect(throws: CronSchedule.Failure.invalid(field: "minute", text: "60")) { try CronSchedule("60 9 * * *") }
        #expect(throws: CronSchedule.Failure.invalid(field: "hour", text: "*/0")) { try CronSchedule("0 */0 * * *") }
        #expect(throws: CronSchedule.Failure.invalid(field: "day of the week", text: "5-1")) {
            try CronSchedule("0 9 * * 5-1")
        }
        #expect(throws: CronSchedule.Failure.invalid(field: "month", text: "JNU")) { try CronSchedule("0 9 * JNU *") }
    }

    @Test func anExpressionNoDateMatchesIsRefused() {
        #expect(throws: CronSchedule.Failure.neverRuns) { try CronSchedule("0 0 31 2 *") }
        #expect(throws: CronSchedule.Failure.neverRuns) { try CronSchedule("0 0 30 2 *") }
        #expect((try? CronSchedule("0 0 29 2 *")) != nil, "a leap day comes round")
    }
}

struct CronNextTests {
    @Test func theNextRunSkipsToTheMatchingField() throws {
        let start = date(2026, 11, 29, 10, 7)
        #expect(local(try CronSchedule("*/15 * * * *").next(after: start, in: newYork)) == "2026-11-29 10:15 EST")
        #expect(local(try CronSchedule("30 9 * * 1-5").next(after: start, in: newYork)) == "2026-11-30 09:30 EST")
        #expect(local(try CronSchedule("0 3 1 * *").next(after: start, in: newYork)) == "2026-12-01 03:00 EST")
        #expect(local(try CronSchedule("0 0 29 2 *").next(after: start, in: newYork)) == "2028-02-29 00:00 EST")
    }

    @Test func theNextRunIsStrictlyLater() throws {
        let cron = try CronSchedule("0 9 * * *")
        #expect(local(cron.next(after: date(2026, 12, 1, 9), in: newYork)) == "2026-12-02 09:00 EST")
        #expect(local(cron.next(after: date(2026, 12, 1, 8, 59), in: newYork)) == "2026-12-01 09:00 EST")
    }

    @Test func dayOfMonthAndDayOfWeekMatchOnEitherWhenBothAreGiven() throws {
        // The 13th, or any Friday: crontab(5)'s rule, and launchd's.
        let cron = try CronSchedule("0 0 13 * 5")
        var cursor = date(2026, 11, 1)
        var found: [String] = []
        for _ in 0..<4 {
            cursor = cron.next(after: cursor, in: newYork)!
            found.append(local(cursor))
        }
        #expect(
            found == ["2026-11-06 00:00 EST", "2026-11-13 00:00 EST", "2026-11-20 00:00 EST", "2026-11-27 00:00 EST"])
        // A step on day of month still counts as restricted.
        let either = try CronSchedule("0 0 1 * 1")
        #expect(local(either.next(after: date(2026, 11, 29), in: newYork)) == "2026-11-30 00:00 EST")
    }

    @Test func aTimeSkippedAsClocksGoForwardRunsWhenTheClockReachesIt() throws {
        let cron = try CronSchedule("30 2 * * *")
        var cursor = date(2027, 3, 13, 12)
        var found: [String] = []
        for _ in 0..<3 {
            cursor = cron.next(after: cursor, in: newYork)!
            found.append(local(cursor))
        }
        #expect(found == ["2027-03-14 03:30 EDT", "2027-03-15 02:30 EDT", "2027-03-16 02:30 EDT"])
    }

    @Test func aTimeRepeatedAsClocksGoBackRunsOnce() throws {
        let cron = try CronSchedule("*/30 1 * * *")
        var cursor = date(2027, 11, 7, 0)
        var found: [String] = []
        for _ in 0..<4 {
            cursor = cron.next(after: cursor, in: newYork)!
            found.append(local(cursor))
        }
        #expect(
            found == ["2027-11-07 01:00 EDT", "2027-11-07 01:30 EDT", "2027-11-08 01:00 EST", "2027-11-08 01:30 EST"])
    }

    @Test func itAgreesWithTestingEveryMinute() throws {
        // The obvious way, slow but plainly right, over a few hundred runs.
        func brute(_ cron: CronSchedule, after start: Date) -> Date? {
            var t = (start.timeIntervalSince1970 / 60).rounded(.down) * 60 + 60
            for _ in 0..<(400 * 1440) {
                let d = Date(timeIntervalSince1970: t)
                let c = newYork.dateComponents([.year, .month, .day, .hour, .minute], from: d)
                if cron.months & (1 << UInt16(c.month!)) != 0, cron.dayMatches(c.year!, c.month!, c.day!),
                    cron.hours & (1 << UInt32(c.hour!)) != 0, cron.minutes & (1 << UInt64(c.minute!)) != 0
                {
                    return d
                }
                t += 60
            }
            return nil
        }
        for expression in ["7 */5 * * *", "0 9 * * 1-5", "15 4 1,15 * *", "0 0 13 * 5", "*/20 22-23 * 2-4 0,6"] {
            let cron = try CronSchedule(expression)
            var cursor = date(2027, 1, 1)
            for _ in 0..<60 {
                let fast = cron.next(after: cursor, in: newYork)
                #expect(fast == brute(cron, after: cursor), "\(expression) after \(local(cursor))")
                guard let fast else { break }
                cursor = fast
            }
        }
    }

    @Test func theLatestMissedTimeAndHowManyWentBy() throws {
        let cron = try CronSchedule("0 */4 * * *")
        let missed = cron.latest(after: date(2026, 12, 1, 1), through: date(2026, 12, 1, 13, 30), in: newYork)
        #expect(missed.map { local($0.date) } == "2026-12-01 12:00 EST")
        #expect(missed?.count == 3)
        #expect(cron.latest(after: date(2026, 12, 1, 12), through: date(2026, 12, 1, 15), in: newYork) == nil)
    }
}

struct CalendarTests {
    /// A Mac set to another calendar numbers its years, months and days
    /// otherwise; a Monday is a Monday in all of them.
    @Test(arguments: [Calendar.Identifier.buddhist, .japanese, .islamicUmmAlQura, .hebrew, .persian, .chinese])
    func aScheduleIsGregorianWhateverTheMacShows(_ identifier: Calendar.Identifier) throws {
        var other = Calendar(identifier: identifier)
        other.timeZone = newYork.timeZone
        let now = date(2026, 12, 23, 12)
        for line in ["0 9 * * 1", "30 6 15 * *", "0 0 1 1 *", "0 9 29 2 *"] {
            let schedule = try CronSchedule(line)
            #expect(schedule.next(after: now, in: other) == schedule.next(after: now, in: newYork), "\(line)")
        }
        #expect(try CronSchedule("0 9 * * 1").next(after: now, in: other) == date(2026, 12, 28, 9))
    }
}

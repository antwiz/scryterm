import Foundation

/// The everyday schedules the New job sheet offers, as cron lines and back
/// as words. A schedule written by hand that is none of these reads as its
/// own cron line.
public enum SimpleSchedule: Sendable, Equatable {
    case hourly
    case daily(hour: Int, minute: Int)
    case weekdays(hour: Int, minute: Int)
    /// `weekday` 0 is Sunday.
    case weekly(weekday: Int, hour: Int, minute: Int)

    public var cron: String {
        switch self {
        case .hourly: "0 * * * *"
        case .daily(let hour, let minute): "\(minute) \(hour) * * *"
        case .weekdays(let hour, let minute): "\(minute) \(hour) * * 1-5"
        case .weekly(let weekday, let hour, let minute): "\(minute) \(hour) * * \(weekday)"
        }
    }

    /// Reads one back from a job's schedule, if it is one.
    public init?(cron: String) {
        let f = cron.split(whereSeparator: \.isWhitespace).map(String.init)
        guard f.count == 5 else { return nil }
        let minute = Int(f[0])
        let hour = Int(f[1])
        if f == ["0", "*", "*", "*", "*"] {
            self = .hourly
            return
        }
        guard let minute, let hour, f[2] == "*", f[3] == "*" else { return nil }
        switch f[4] {
        case "*": self = .daily(hour: hour, minute: minute)
        case "1-5": self = .weekdays(hour: hour, minute: minute)
        default:
            guard let weekday = Int(f[4]), (0...7).contains(weekday) else { return nil }
            self = .weekly(weekday: weekday % 7, hour: hour, minute: minute)
        }
    }

    static let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    static let monthNames = [
        "January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
        "November", "December",
    ]

    /// "Weekdays at 9:00", "Fridays at 16:00".
    public var words: String {
        func time(_ hour: Int, _ minute: Int) -> String { "\(hour):" + (minute < 10 ? "0" : "") + "\(minute)" }
        switch self {
        case .hourly: return "Every hour"
        case .daily(let hour, let minute): return "Every day at \(time(hour, minute))"
        case .weekdays(let hour, let minute): return "Weekdays at \(time(hour, minute))"
        case .weekly(let weekday, let hour, let minute):
            return "\(Self.dayNames[weekday])s at \(time(hour, minute))"
        }
    }
}

extension Job {
    /// The job's schedule in words, or its cron line when it is not one of
    /// the everyday ones.
    public var cadence: String {
        guard case .repeating(let schedule) = when else {
            guard case .once(let moment) = when else { return "" }
            // Its months have these names, and its file this date.
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .autoupdatingCurrent
            let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: moment)
            let thisYear = calendar.component(.year, from: Date())
            let year = c.year == thisYear ? "" : " \(c.year ?? thisYear)"
            let month = SimpleSchedule.monthNames[max(0, min(11, (c.month ?? 1) - 1))]
            return "Once, on \(c.day ?? 1) \(month)\(year) at \(c.hour ?? 0):"
                + ((c.minute ?? 0) < 10 ? "0" : "") + "\(c.minute ?? 0)"
        }
        if let simple = SimpleSchedule(cron: schedule.expression) { return simple.words }
        let f = schedule.expression.split(whereSeparator: \.isWhitespace).map(String.init)
        guard f.count == 5, f[2] == "*", f[3] == "*", f[4] == "*" else { return schedule.expression }
        func step(_ field: String) -> Int? {
            field.hasPrefix("*/") ? Int(field.dropFirst(2)) : nil
        }
        if f[1] == "*", let minutes = step(f[0]) { return "Every \(minutes) minutes" }
        if f[1] == "*", let minute = Int(f[0]) { return "Every hour at :" + (minute < 10 ? "0" : "") + "\(minute)" }
        if let minute = Int(f[0]), let hours = step(f[1]) {
            return "Every \(hours) hours" + (minute == 0 ? "" : ", at :" + (minute < 10 ? "0" : "") + "\(minute)")
        }
        return schedule.expression
    }
}

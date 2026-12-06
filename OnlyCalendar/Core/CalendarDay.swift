import Foundation
import Observation
import os

#if canImport(UIKit)
    import UIKit
#endif

/// Timezone-independent civil calendar day backed by `Int32` days since 1970-01-01.
/// Uses Howard Hinnant's O(1) civil-day algorithms with zero `Calendar` allocations.
struct CalendarDay: Hashable, Identifiable, Comparable, Sendable {
    let dayNumber: Int32
    var id: Int32 { dayNumber }

    init(dayNumber: Int32) { self.dayNumber = dayNumber }
    init(year: Int, month: Int, day: Int) { self.dayNumber = Self.daysFromCivil(year: year, month: month, day: day) }

    init(date: Date, calendar: Calendar = .autoupdatingCurrent) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }

    static func today(calendar: Calendar = .autoupdatingCurrent) -> CalendarDay {
        CalendarDay(date: Date(), calendar: calendar)
    }

    var components: (year: Int, month: Int, day: Int) { Self.civilFromDays(dayNumber) }
    var year: Int { components.year }
    var month: Int { components.month }
    var day: Int { components.day }

    var ymdKey: Int32 {
        let (y, m, d) = components
        return Int32(y * 10_000 + m * 100 + d)
    }

    /// ISO weekday: `1` = Monday ... `7` = Sunday.
    var weekday: Int {
        let s = (Int(dayNumber) + 3) % 7
        return (s >= 0 ? s : s + 7) + 1
    }

    var isWeekend: Bool { weekday >= 6 }
    var mondayOfWeek: CalendarDay { advanced(by: 1 - weekday) }

    /// ISO 8601 week of year (`1...53`, Monday-start).
    var isoWeekOfYear: Int {
        let thu = advanced(by: 4 - weekday)
        return Int(thu.dayNumber - Self.daysFromCivil(year: thu.year, month: 1, day: 1)) / 7 + 1
    }

    func advanced(by days: Int) -> CalendarDay { CalendarDay(dayNumber: dayNumber &+ Int32(days)) }

    var storageKey: String {
        let (y, m, d) = components
        return "\(y)-\(m)-\(d)"
    }

    init?(storageKey: String) {
        let parts = storageKey.split(separator: "-")
        guard parts.count == 3,
            let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
            (1...12).contains(m), (1...31).contains(d)
        else { return nil }
        let candidate = CalendarDay(year: y, month: m, day: d)
        guard candidate.components == (y, m, d) else { return nil }
        self = candidate
    }

    var lunarString: String { LunarFormatter.shared.string(for: self) }
    static func < (lhs: CalendarDay, rhs: CalendarDay) -> Bool { lhs.dayNumber < rhs.dayNumber }

    static func daysFromCivil(year y0: Int, month m: Int, day d: Int) -> Int32 {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return Int32(era * 146_097 + doe - 719_468)
    }

    static func civilFromDays(_ z: Int32) -> (year: Int, month: Int, day: Int) {
        let z64 = Int(z) + 719_468
        let era = (z64 >= 0 ? z64 : z64 - 146_096) / 146_097
        let doe = z64 - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        return (y + (m <= 2 ? 1 : 0), m, d)
    }
}

/// Thread-safe, cached Chinese lunar formatter anchored to Asia/Shanghai noon (UTC+8).
final class LunarFormatter: @unchecked Sendable {
    static let shared = LunarFormatter()

    private static let months = ["正月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "冬月", "腊月"]
    private static let days = [
        "初一", "初二", "初三", "初四", "初五", "初六", "初七", "初八", "初九", "初十",
        "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十",
        "廿一", "廿二", "廿三", "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十",
    ]

    private struct State {
        var calendar: Calendar
        var current: [Int32: String] = [:]
        var previous: [Int32: String] = [:]
    }
    private let state: OSAllocatedUnfairLock<State>

    private init() {
        var chinese = Calendar(identifier: .chinese)
        chinese.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600)!
        self.state = OSAllocatedUnfairLock(initialState: State(calendar: chinese))
    }

    func string(for day: CalendarDay) -> String {
        state.withLock { s in
            if let cached = s.current[day.dayNumber] ?? s.previous[day.dayNumber] { return cached }
            // 04:00 UTC == 12:00 Asia/Shanghai on the exact same civil day.
            let noonCST = Date(timeIntervalSince1970: Double(day.dayNumber) * 86_400 + 14_400)
            let comps = s.calendar.dateComponents([.month, .day, .isLeapMonth], from: noonCST)
            guard let m = comps.month, let d = comps.day,
                Self.months.indices.contains(m - 1), Self.days.indices.contains(d - 1)
            else { return "" }
            let formatted = (comps.isLeapMonth == true ? "闰" : "") + Self.months[m - 1] + Self.days[d - 1]
            if s.current.count >= 8_192 {
                s.previous = s.current
                s.current.removeAll(keepingCapacity: true)
            }
            s.current[day.dayNumber] = formatted
            return formatted
        }
    }
}

/// Zero-allocation random-access timeline of Monday-anchored weeks for SwiftUI `LazyVStack`.
struct WeekTimeline: RandomAccessCollection, Sendable {
    let originMonday: CalendarDay
    let count: Int
    var startIndex: Int { 0 }
    var endIndex: Int { count }

    init(anchor: CalendarDay = .today(), anchorIndex: Int = 260, count: Int = 5_000_000) {
        self.originMonday = anchor.mondayOfWeek.advanced(by: -anchorIndex * 7)
        self.count = count
    }

    subscript(position: Int) -> CalendarDay { originMonday.advanced(by: position * 7) }

    func contains(weekStart: CalendarDay) -> Bool {
        let delta = Int(weekStart.dayNumber - originMonday.dayNumber)
        return delta >= 0 && delta % 7 == 0 && (delta / 7) < count
    }
}

/// Observable clock that refreshes `today` at midnight, foreground resume, and time changes.
@MainActor
@Observable
final class TodayClock {
    private(set) var today: CalendarDay = .today()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        scheduleNextMidnightRefresh()
        #if canImport(UIKit)
            let names: [Notification.Name] = [
                UIApplication.significantTimeChangeNotification,
                UIApplication.willEnterForegroundNotification,
            ]
            observers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.refresh() }
                }
            }
        #endif
    }

    deinit {
        timer?.invalidate()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func refresh() {
        let current = CalendarDay.today()
        if current != today { today = current }
        scheduleNextMidnightRefresh()
    }

    private func scheduleNextMidnightRefresh() {
        timer?.invalidate()
        let now = Date()
        let next =
            Calendar.autoupdatingCurrent.nextDate(
                after: now,
                matching: DateComponents(hour: 0, minute: 0, second: 2),
                matchingPolicy: .nextTime
            ) ?? now.addingTimeInterval(3600)
        let t = Timer(timeInterval: max(next.timeIntervalSince(now), 1), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}

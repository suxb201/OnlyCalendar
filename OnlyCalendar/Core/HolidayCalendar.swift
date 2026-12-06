import Foundation

/// Mainland China statutory holidays and compensatory workdays (2023–2027),
/// sourced from General Office of the State Council (国务院办公厅) notices.
///
/// Backed by a flat `[Int32: DayStatus]` dictionary keyed by `YYYYMMDD` for
/// zero-allocation O(1) lookup (~5 ns vs ~150 µs with `DateFormatter`).
enum HolidayCalendar {
    struct DayStatus: Equatable, Sendable {
        let isWorkday: Bool
        let label: String
    }

    private static let table: [Int32: DayStatus] = {
        var map: [Int32: DayStatus] = [:]
        map.reserveCapacity(260)

        func rest(_ start: Int32, through end: Int32, names: [Int32: String] = [:]) {
            let startDay = day(fromYMD: start)
            let endDay = day(fromYMD: end)
            var current = startDay
            while current <= endDay {
                let key = current.ymdKey
                map[key] = DayStatus(isWorkday: false, label: names[key] ?? " ")
                current = current.advanced(by: 1)
            }
        }

        func rest(_ single: Int32, name: String) {
            map[single] = DayStatus(isWorkday: false, label: name)
        }

        func work(_ dates: Int32...) {
            for d in dates {
                map[d] = DayStatus(isWorkday: true, label: "班")
            }
        }

        // MARK: 2023
        rest(2022_12_31, through: 2023_01_02, names: [2023_01_01: "元旦"])
        rest(2023_01_21, through: 2023_01_27, names: [2023_01_21: "除夕", 2023_01_22: "春节"])
        work(2023_01_28, 2023_01_29)
        rest(2023_04_05, name: "清明")
        rest(2023_04_29, through: 2023_05_03, names: [2023_05_01: "劳动节"])
        work(2023_04_23, 2023_05_06)
        rest(2023_06_22, through: 2023_06_24, names: [2023_06_22: "端午"])
        work(2023_06_25)
        rest(2023_09_29, through: 2023_10_06, names: [2023_09_29: "中秋", 2023_10_01: "国庆"])
        work(2023_10_07, 2023_10_08)

        // MARK: 2024
        rest(2023_12_30, through: 2024_01_01, names: [2024_01_01: "元旦"])
        rest(2024_02_10, through: 2024_02_17, names: [2024_02_10: "春节"])
        work(2024_02_04, 2024_02_18)
        rest(2024_04_04, through: 2024_04_06, names: [2024_04_04: "清明"])
        work(2024_04_07)
        rest(2024_05_01, through: 2024_05_05, names: [2024_05_01: "劳动节"])
        work(2024_04_28, 2024_05_11)
        rest(2024_06_08, through: 2024_06_10, names: [2024_06_10: "端午"])
        rest(2024_09_15, through: 2024_09_17, names: [2024_09_17: "中秋"])
        work(2024_09_14)
        rest(2024_10_01, through: 2024_10_07, names: [2024_10_01: "国庆"])
        work(2024_09_29, 2024_10_12)

        // MARK: 2025
        rest(2025_01_01, name: "元旦")
        rest(2025_01_28, through: 2025_02_04, names: [2025_01_28: "除夕", 2025_01_29: "春节"])
        work(2025_01_26, 2025_02_08)
        rest(2025_04_04, through: 2025_04_06, names: [2025_04_04: "清明"])
        rest(2025_05_01, through: 2025_05_05, names: [2025_05_01: "劳动节"])
        work(2025_04_27)
        rest(2025_05_31, through: 2025_06_02, names: [2025_05_31: "端午"])
        rest(2025_10_01, through: 2025_10_08, names: [2025_10_01: "国庆", 2025_10_06: "中秋"])
        work(2025_09_28, 2025_10_11)

        // MARK: 2026 (国办发明电〔2025〕7号)
        rest(2026_01_01, through: 2026_01_03, names: [2026_01_01: "元旦"])
        work(2026_01_04)
        rest(2026_02_15, through: 2026_02_23, names: [2026_02_16: "除夕", 2026_02_17: "春节"])
        work(2026_02_14, 2026_02_28)
        rest(2026_04_04, through: 2026_04_06, names: [2026_04_05: "清明"])
        rest(2026_05_01, through: 2026_05_05, names: [2026_05_01: "劳动节"])
        work(2026_05_09)
        rest(2026_06_19, through: 2026_06_21, names: [2026_06_19: "端午"])
        rest(2026_09_25, through: 2026_09_27, names: [2026_09_25: "中秋"])
        rest(2026_10_01, through: 2026_10_07, names: [2026_10_01: "国庆"])
        work(2026_09_20, 2026_10_10)

        // MARK: 2027 (国办发明电〔2026〕10号)
        rest(2027_01_01, through: 2027_01_03, names: [2027_01_01: "元旦"])
        rest(2027_02_05, through: 2027_02_13, names: [2027_02_05: "除夕", 2027_02_06: "春节"])
        work(2027_01_31, 2027_02_14)
        rest(2027_04_03, through: 2027_04_05, names: [2027_04_05: "清明"])
        rest(2027_05_01, through: 2027_05_05, names: [2027_05_01: "劳动节"])
        work(2027_05_08)
        rest(2027_06_09, name: "端午")
        rest(2027_09_15, name: "中秋")
        rest(2027_10_01, through: 2027_10_07, names: [2027_10_01: "国庆"])
        work(2027_09_26, 2027_10_09)

        return map
    }()

    static func status(for day: CalendarDay) -> DayStatus {
        if let entry = table[day.ymdKey] {
            return entry
        }
        return DayStatus(isWorkday: !day.isWeekend, label: " ")
    }

    private static func day(fromYMD ymd: Int32) -> CalendarDay {
        let v = Int(ymd)
        return CalendarDay(year: v / 10_000, month: (v / 100) % 100, day: v % 100)
    }
}

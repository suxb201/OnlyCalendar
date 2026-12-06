import Foundation
import XCTest

@testable import OnlyCalendar

final class OnlyCalendarTests: XCTestCase {

    // MARK: - CalendarDay Civil Math & Edge Cases

    func testCivilDayBijectionAcrossLeapAndNegativeDates() {
        let samples: [(Int, Int, Int)] = [
            (1900, 2, 28),
            (1900, 3, 1),
            (1969, 12, 31),
            (1970, 1, 1),
            (1970, 1, 2),
            (2000, 2, 29),
            (2024, 2, 29),
            (2026, 12, 6),
            (2027, 2, 6),
            (2100, 2, 28),
            (2100, 3, 1),
        ]

        for (y, m, d) in samples {
            let day = CalendarDay(year: y, month: m, day: d)
            let comps = day.components
            XCTAssertEqual(comps.year, y)
            XCTAssertEqual(comps.month, m)
            XCTAssertEqual(comps.day, d)
        }

        // Pre-1970 truncation bug regression: 1969-12-31 must NOT collide with 1970-01-01.
        let dec31 = CalendarDay(year: 1969, month: 12, day: 31)
        let jan01 = CalendarDay(year: 1970, month: 1, day: 1)
        XCTAssertEqual(dec31.dayNumber, -1)
        XCTAssertEqual(jan01.dayNumber, 0)
        XCTAssertNotEqual(dec31.id, jan01.id)
        XCTAssertEqual(dec31.advanced(by: 1), jan01)
    }

    func testWeekdayAndMondayAnchor() {
        XCTAssertEqual(CalendarDay(year: 1970, month: 1, day: 1).weekday, 4)  // Thursday
        XCTAssertEqual(CalendarDay(year: 1969, month: 12, day: 29).weekday, 1)  // Monday
        XCTAssertEqual(CalendarDay(year: 1969, month: 12, day: 28).weekday, 7)  // Sunday
        XCTAssertEqual(CalendarDay(year: 2026, month: 12, day: 6).weekday, 7)  // Sunday
        XCTAssertEqual(
            CalendarDay(year: 2026, month: 12, day: 6).mondayOfWeek,
            CalendarDay(year: 2026, month: 11, day: 30)
        )
        XCTAssertEqual(CalendarDay(year: 2027, month: 1, day: 1).weekday, 5)  // Friday
    }

    func testISOWeekOfYearBoundaries() {
        // 2020 had 53 ISO weeks; 2026-12-31 is Thursday of ISO week 53.
        XCTAssertEqual(CalendarDay(year: 2020, month: 12, day: 31).isoWeekOfYear, 53)
        XCTAssertEqual(CalendarDay(year: 2024, month: 1, day: 1).isoWeekOfYear, 1)
        XCTAssertEqual(CalendarDay(year: 2026, month: 1, day: 1).isoWeekOfYear, 1)
        XCTAssertEqual(CalendarDay(year: 2026, month: 12, day: 31).isoWeekOfYear, 53)
        XCTAssertEqual(CalendarDay(year: 2027, month: 1, day: 1).isoWeekOfYear, 53)
        XCTAssertEqual(CalendarDay(year: 2027, month: 1, day: 4).isoWeekOfYear, 1)
    }

    func testLocalTimezoneMidnightRegression() {
        // 2026-12-06 01:30:00 +08:00 == 2026-12-05 17:30:00 UTC.
        // Local calendar day in Asia/Shanghai MUST be 2026-12-06, never 2026-12-05.
        let instant = Date(timeIntervalSince1970: 1_796_491_800)  // 2026-12-05 17:30:00 UTC
        var shanghai = Calendar(identifier: .gregorian)
        shanghai.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!

        XCTAssertEqual(
            CalendarDay(date: instant, calendar: shanghai),
            CalendarDay(year: 2026, month: 12, day: 6)
        )
        XCTAssertEqual(
            CalendarDay(date: instant, calendar: utc),
            CalendarDay(year: 2026, month: 12, day: 5)
        )
    }

    func testStorageKeyStrictValidation() {
        let day = CalendarDay(year: 2027, month: 2, day: 6)
        XCTAssertEqual(day.storageKey, "2027-2-6")
        XCTAssertEqual(CalendarDay(storageKey: "2027-2-6"), day)
        XCTAssertNil(CalendarDay(storageKey: "2026-2-31"))  // Invalid date
        XCTAssertNil(CalendarDay(storageKey: "2025-2-29"))  // Non-leap year
        XCTAssertNotNil(CalendarDay(storageKey: "2024-2-29"))  // Leap year
        XCTAssertNil(CalendarDay(storageKey: "invalid"))
    }

    // MARK: - Lunar Formatting

    func testLunarFormatterAccuracyAndLeapMonth() {
        XCTAssertEqual(CalendarDay(year: 2024, month: 2, day: 10).lunarString, "正月初一")
        XCTAssertEqual(CalendarDay(year: 2025, month: 1, day: 28).lunarString, "腊月廿九")
        XCTAssertEqual(CalendarDay(year: 2025, month: 1, day: 29).lunarString, "正月初一")
        // 2025 has a leap 6th month starting 2025-07-25.
        XCTAssertEqual(CalendarDay(year: 2025, month: 7, day: 25).lunarString, "闰六月初一")
        XCTAssertEqual(CalendarDay(year: 2026, month: 2, day: 17).lunarString, "正月初一")
        XCTAssertEqual(CalendarDay(year: 2027, month: 2, day: 5).lunarString, "腊月廿九")
        XCTAssertEqual(CalendarDay(year: 2027, month: 2, day: 6).lunarString, "正月初一")
        // Day 20 should render as 二十 (not 廿).
        XCTAssertEqual(CalendarDay(year: 2027, month: 2, day: 25).lunarString, "正月二十")
    }

    // MARK: - China Statutory Holidays (2023-2027)

    func test2024And2026HolidayCorrections() {
        // 2024 Spring Festival was Feb 10 (previously mislabeled on Feb 11).
        let sf2024 = HolidayCalendar.status(for: CalendarDay(year: 2024, month: 2, day: 10))
        XCTAssertEqual(sf2024, .init(isWorkday: false, label: "春节"))
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2024, month: 2, day: 11)),
            .init(isWorkday: false, label: " ")
        )

        // 2026 Eve was Feb 16 and Qingming was Apr 5.
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2026, month: 2, day: 16)),
            .init(isWorkday: false, label: "除夕")
        )
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2026, month: 2, day: 17)),
            .init(isWorkday: false, label: "春节")
        )
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2026, month: 4, day: 5)),
            .init(isWorkday: false, label: "清明")
        )
    }

    func test2027OfficialStateCouncilHolidays() {
        // 元旦: 1月1日-3日放假，无调休
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2027, month: 1, day: 1)),
            .init(isWorkday: false, label: "元旦")
        )
        XCTAssertFalse(HolidayCalendar.status(for: CalendarDay(year: 2027, month: 1, day: 3)).isWorkday)
        XCTAssertTrue(HolidayCalendar.status(for: CalendarDay(year: 2027, month: 1, day: 4)).isWorkday)

        // 春节: 2月5日(除夕)-13日放假调休共9天; 1月31日、2月14日上班
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2027, month: 1, day: 31)),
            .init(isWorkday: true, label: "班")
        )
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2027, month: 2, day: 5)),
            .init(isWorkday: false, label: "除夕")
        )
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2027, month: 2, day: 6)),
            .init(isWorkday: false, label: "春节")
        )
        for d in 7...13 {
            XCTAssertFalse(HolidayCalendar.status(for: CalendarDay(year: 2027, month: 2, day: d)).isWorkday)
        }
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2027, month: 2, day: 14)),
            .init(isWorkday: true, label: "班")
        )

        // 清明: 4月3日-5日放假，无调休
        XCTAssertFalse(HolidayCalendar.status(for: CalendarDay(year: 2027, month: 4, day: 3)).isWorkday)
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2027, month: 4, day: 5)),
            .init(isWorkday: false, label: "清明")
        )

        // 劳动节: 5月1日-5日放假调休共5天; 5月8日上班
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2027, month: 5, day: 1)),
            .init(isWorkday: false, label: "劳动节")
        )
        XCTAssertFalse(HolidayCalendar.status(for: CalendarDay(year: 2027, month: 5, day: 5)).isWorkday)
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2027, month: 5, day: 8)),
            .init(isWorkday: true, label: "班")
        )

        // 端午: 6月9日放假共1天
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2027, month: 6, day: 9)),
            .init(isWorkday: false, label: "端午")
        )
        XCTAssertTrue(HolidayCalendar.status(for: CalendarDay(year: 2027, month: 6, day: 10)).isWorkday)

        // 中秋: 9月15日放假共1天
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2027, month: 9, day: 15)),
            .init(isWorkday: false, label: "中秋")
        )

        // 国庆: 10月1日-7日放假调休共7天; 9月26日、10月9日上班
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2027, month: 9, day: 26)),
            .init(isWorkday: true, label: "班")
        )
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2027, month: 10, day: 1)),
            .init(isWorkday: false, label: "国庆")
        )
        XCTAssertFalse(HolidayCalendar.status(for: CalendarDay(year: 2027, month: 10, day: 7)).isWorkday)
        XCTAssertEqual(
            HolidayCalendar.status(for: CalendarDay(year: 2027, month: 10, day: 9)),
            .init(isWorkday: true, label: "班")
        )
    }

    // MARK: - WeekTimeline

    func testWeekTimelineRandomAccess() {
        let anchor = CalendarDay(year: 2026, month: 12, day: 6)
        let timeline = WeekTimeline(anchor: anchor, anchorIndex: 260, count: 5_000_000)

        XCTAssertEqual(timeline.count, 5_000_000)
        XCTAssertEqual(timeline[260], anchor.mondayOfWeek)
        XCTAssertEqual(timeline[261], anchor.mondayOfWeek.advanced(by: 7))
        XCTAssertEqual(timeline[0].weekday, 1)
        XCTAssertTrue(timeline.contains(weekStart: anchor.mondayOfWeek))
        XCTAssertFalse(timeline.contains(weekStart: anchor))  // Sunday is not a weekStart
    }

    // MARK: - CalendarStore & ICS Parsing

    func testSubscriptionURLNormalization() {
        XCTAssertEqual(
            CalendarStore.normalizeSubscriptionURL("  webcal://example.com/cal.ics "),
            "https://example.com/cal.ics"
        )
        XCTAssertEqual(
            CalendarStore.normalizeSubscriptionURL("WEBCALS://example.com/cal.ics"),
            "https://example.com/cal.ics"
        )
        XCTAssertEqual(
            CalendarStore.normalizeSubscriptionURL("https://example.com/feed"),
            "https://example.com/feed"
        )
        XCTAssertNil(CalendarStore.normalizeSubscriptionURL("file:///etc/passwd"))
        XCTAssertNil(CalendarStore.normalizeSubscriptionURL("   "))
        XCTAssertNil(CalendarStore.normalizeSubscriptionURL("not a url"))
    }

    func testICSParsingAllDayZeroDurationAndMultiDay() {
        let ics = """
            BEGIN:VCALENDAR
            VERSION:2.0
            PRODID:-//OnlyCalendar//Test//EN
            BEGIN:VEVENT
            UID:1
            SUMMARY:Single All-Day
            DTSTART;VALUE=DATE:20270501
            DTEND;VALUE=DATE:20270502
            END:VEVENT
            BEGIN:VEVENT
            UID:2
            SUMMARY:Zero Duration Milestone
            DTSTART:20270503T090000Z
            DTEND:20270503T090000Z
            END:VEVENT
            BEGIN:VEVENT
            UID:3
            SUMMARY:Two Day Conference
            DTSTART;VALUE=DATE:20270504
            DTEND;VALUE=DATE:20270506
            END:VEVENT
            BEGIN:VEVENT
            UID:4
            SUMMARY:Folded\\, Escaped
             Title
            DTSTART;TZID=Asia/Shanghai:20270507T010000
            DTEND;TZID=Asia/Shanghai:20270507T020000
            BEGIN:VALARM
            ACTION:DISPLAY
            SUMMARY:Alarm Should Not Overwrite
            END:VALARM
            END:VEVENT
            END:VCALENDAR
            """

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let parsed = CalendarStore.parseICS(ics, calendar: utc)

        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?[CalendarDay(year: 2027, month: 5, day: 1)]?.map(\.title), ["Single All-Day"])
        XCTAssertNil(parsed?[CalendarDay(year: 2027, month: 5, day: 2)])
        XCTAssertEqual(parsed?[CalendarDay(year: 2027, month: 5, day: 3)]?.map(\.title), ["Zero Duration Milestone"])
        XCTAssertEqual(parsed?[CalendarDay(year: 2027, month: 5, day: 4)]?.map(\.title), ["Two Day Conference"])
        XCTAssertEqual(parsed?[CalendarDay(year: 2027, month: 5, day: 5)]?.map(\.title), ["Two Day Conference"])
        // 2027-05-07 01:00 Asia/Shanghai == 2027-05-06 17:00 UTC; Two Day Conference must NOT bleed into May 6,
        // and VALARM SUMMARY must NOT overwrite VEVENT SUMMARY!
        XCTAssertEqual(parsed?[CalendarDay(year: 2027, month: 5, day: 6)]?.map(\.title), ["Folded, EscapedTitle"])
    }

    @MainActor
    func testStoreManualCRUDMergeAndLastSubscriptionRemoval() throws {
        let suiteName = "OnlyCalendarTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let day = CalendarDay(year: 2027, month: 2, day: 6)
        let store = CalendarStore(defaults: defaults, autoRefresh: false)

        // Add two manual items with identical title and verify independent toggling/deletion.
        store.addManualEvent(for: day, title: "Buy milk")
        store.addManualEvent(for: day, title: "Buy milk")
        let items = store.events(for: day)
        XCTAssertEqual(items.count, 2)
        store.toggleCompletion(for: day, id: items[0].id)
        XCTAssertEqual(store.stats(for: day).completed, 1)
        XCTAssertEqual(store.stats(for: day).total, 2)

        store.removeEvent(for: day, id: items[1].id)
        XCTAssertEqual(store.events(for: day).count, 1)

        // Merge semantics: manual kept, vanished subscription becomes completed.
        let existing: [CalendarDay: [CalendarTask]] = [
            day: [
                CalendarTask(title: "Manual Task", completed: false, source: .manual),
                CalendarTask(title: "Old Sub", completed: false, source: .subscription),
                CalendarTask(title: "Still Active Sub", completed: true, source: .subscription),
            ]
        ]
        let fresh: [CalendarDay: [CalendarTask]] = [
            day: [
                CalendarTask(title: "Still Active Sub", completed: false, source: .subscription),
                CalendarTask(title: "New Sub", completed: false, source: .subscription),
            ]
        ]
        let merged = CalendarStore.merge(fresh: fresh, existing: existing)[day] ?? []
        XCTAssertTrue(merged.contains(where: { $0.title == "Manual Task" && $0.source == .manual && !$0.completed }))
        XCTAssertTrue(merged.contains(where: { $0.title == "Old Sub" && $0.source == .subscription && $0.completed }))
        // Locally checked-off subscription events stay completed across syncs (critical for CalDAV meetings).
        XCTAssertTrue(merged.contains(where: { $0.title == "Still Active Sub" && $0.completed }))
        XCTAssertTrue(merged.contains(where: { $0.title == "New Sub" && !$0.completed }))

        // Removing the last subscription URL clears subscription events while keeping manual events.
        let legacyV2: [String: Data] = [
            day.storageKey: try JSONEncoder().encode([
                ["title": "Persisted Sub", "completed": false, "source": "subscription"] as [String: AnyHashable]
            ].map { _ in CalendarTask(title: "Persisted Sub", completed: false, source: .subscription) })
        ]
        defaults.set(["https://example.com/a.ics"], forKey: "calendar_subscriptions")
        defaults.set(legacyV2, forKey: "calendar_events_cache_v2")

        let reloaded = CalendarStore(defaults: defaults, autoRefresh: false)
        reloaded.addManualEvent(for: day, title: "Keep Me")
        XCTAssertEqual(reloaded.events(for: day).count, 2)

        reloaded.removeSubscriptions(at: IndexSet(integer: 0))
        XCTAssertTrue(reloaded.urls.isEmpty)
        XCTAssertEqual(reloaded.events(for: day).map(\.title), ["Keep Me"])
    }

    // MARK: - CalDAV XML Discovery & Server Normalization

    func testCalDAVServerNormalizationAndXMLParsing() throws {
        XCTAssertEqual(CalDAVClient.normalizeServer("calendar.dingtalk.com"), "calendar.dingtalk.com")
        XCTAssertEqual(CalDAVClient.normalizeServer(" https://cal.example.com:8443/dav "), "cal.example.com:8443")
        XCTAssertNil(CalDAVClient.normalizeServer("   "))

        let principalXML = Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <D:multistatus xmlns:D="DAV:">
              <D:response><D:propstat><D:prop>
                <D:current-user-principal><D:href>/dav/users/demo</D:href></D:current-user-principal>
              </D:prop></D:propstat></D:response>
            </D:multistatus>
            """.utf8)
        XCTAssertEqual(
            DAVXMLParser.firstHref(in: principalXML, insideElement: "current-user-principal"),
            "/dav/users/demo"
        )

        let listXML = Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <D:multistatus xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">
              <D:response>
                <D:href>/dav/demo/primary/</D:href>
                <D:propstat><D:prop><D:resourcetype><C:calendar/><D:collection/></D:resourcetype></D:prop></D:propstat>
              </D:response>
              <D:response>
                <D:href>/dav/demo/Inbox/</D:href>
                <D:propstat><D:prop><D:resourcetype><C:schedule-inbox/><D:collection/></D:resourcetype></D:prop></D:propstat>
              </D:response>
            </D:multistatus>
            """.utf8)
        XCTAssertEqual(DAVXMLParser.calendarCollectionHrefs(in: listXML), ["/dav/demo/primary/"])

        let reportXML = Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <D:multistatus xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">
              <D:response><D:propstat><D:prop>
                <C:calendar-data>BEGIN:VCALENDAR&#13;
            BEGIN:VEVENT&#13;
            SUMMARY:Team Sync&#13;
            DTSTART;TZID=Asia/Shanghai:20270501T100000&#13;
            DTEND;TZID=Asia/Shanghai:20270501T110000&#13;
            END:VEVENT&#13;
            END:VCALENDAR</C:calendar-data>
              </D:prop></D:propstat></D:response>
            </D:multistatus>
            """.utf8)
        let blobs = DAVXMLParser.calendarDataBlobs(in: reportXML)
        XCTAssertEqual(blobs.count, 1)
        var shanghai = Calendar(identifier: .gregorian)
        shanghai.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let parsed = CalendarStore.parseICS(blobs[0], calendar: shanghai, sourceHost: "calendar.dingtalk.com")
        let item = try XCTUnwrap(parsed?[CalendarDay(year: 2027, month: 5, day: 1)]?.first)
        XCTAssertEqual(item.title, "Team Sync")
        XCTAssertEqual(item.kind, .event)
        XCTAssertEqual(item.sourceHost, "calendar.dingtalk.com")
        // Before 2027-05-01 11:00 CST -> not completed; after 11:00 CST -> auto-completed!
        let beforeEnd = shanghai.date(from: DateComponents(year: 2027, month: 5, day: 1, hour: 10, minute: 30))!
        let afterEnd = shanghai.date(from: DateComponents(year: 2027, month: 5, day: 1, hour: 11, minute: 1))!
        XCTAssertFalse(item.isCompleted(on: CalendarDay(year: 2027, month: 5, day: 1), at: beforeEnd, calendar: shanghai))
        XCTAssertTrue(item.isCompleted(on: CalendarDay(year: 2027, month: 5, day: 1), at: afterEnd, calendar: shanghai))

        // Dida365 items remain .todo and do NOT auto-complete just because time passed.
        let didaParsed = CalendarStore.parseICS(blobs[0], calendar: shanghai, sourceHost: "dida365.com")
        let didaItem = try XCTUnwrap(didaParsed?[CalendarDay(year: 2027, month: 5, day: 1)]?.first)
        XCTAssertEqual(didaItem.kind, .todo)
        XCTAssertFalse(didaItem.isCompleted(on: CalendarDay(year: 2027, month: 5, day: 1), at: afterEnd, calendar: shanghai))
    }

    // MARK: - Performance Benchmark (Legacy vs New Hot Path)

    func testHotPathPerformanceSpeedupExceeds100x() {
        let start = CalendarDay(year: 2023, month: 1, day: 1)
        let count = 2_000
        let days = (0..<count).map { start.advanced(by: $0) }
        let dates = days.map { Date(timeIntervalSince1970: Double($0.dayNumber) * 86_400) }

        // Warm lunar cache once (simulates realistic scrolling / revisits).
        for day in days { _ = day.lunarString }

        // 1. Legacy per-cell cost: DateFormatter() + Calendar(identifier: .chinese) + Calendar.component
        let legacyStart = CFAbsoluteTimeGetCurrent()
        var legacyCheck = 0
        let utcCal: Calendar = {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = TimeZone(secondsFromGMT: 0)!
            return c
        }()
        for date in dates {
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = "yyyy-MM-dd"
            let s = f.string(from: date)
            let lunarCal = Calendar(identifier: .chinese)
            let lc = lunarCal.dateComponents([.month, .day], from: date)
            let d = utcCal.component(.day, from: date)
            legacyCheck &+= s.count + (lc.day ?? 0) + d
        }
        let legacyElapsed = CFAbsoluteTimeGetCurrent() - legacyStart

        // 2. New per-cell cost: CalendarDay + HolidayCalendar + LunarFormatter (cached)
        let newStart = CFAbsoluteTimeGetCurrent()
        var newCheck = 0
        for day in days {
            let h = HolidayCalendar.status(for: day)
            let l = day.lunarString
            newCheck &+= h.label.count + l.count + day.day
        }
        let newElapsed = CFAbsoluteTimeGetCurrent() - newStart

        let speedup = legacyElapsed / max(newElapsed, 1e-9)
        let summary = String(
            format: "Benchmark(2000 cells): legacy=%.4fs new=%.6fs speedup=%.1fx",
            legacyElapsed, newElapsed, speedup
        )
        XCTContext.runActivity(named: summary) { _ in }
        XCTAssertNotEqual(legacyCheck, 0)
        XCTAssertNotEqual(newCheck, 0)
        #if DEBUG
            let minSpeedup = 50.0
        #else
            let minSpeedup = 100.0
        #endif
        XCTAssertGreaterThan(speedup, minSpeedup, "Expected >\(Int(minSpeedup))x speedup on calendar cell hot path (got \(String(format: "%.1f", speedup))x)")
    }
}

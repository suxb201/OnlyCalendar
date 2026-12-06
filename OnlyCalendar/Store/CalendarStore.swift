import Foundation
import Observation
import OSLog

#if canImport(UIKit)
    import UIKit
#endif

struct CalendarTask: Identifiable, Hashable, Codable, Sendable {
    enum Source: String, Codable, Sendable { case subscription, manual }
    enum Kind: String, Codable, Sendable { case todo, event }

    let id: UUID
    var title: String
    var completed: Bool
    var source: Source
    var kind: Kind
    var sourceHost: String?
    /// Unix timestamp when a calendar `.event` ends (used to auto-mark past schedules as completed).
    var endTime: TimeInterval?

    init(
        id: UUID = UUID(),
        title: String,
        completed: Bool = false,
        source: Source,
        kind: Kind = .todo,
        sourceHost: String? = nil,
        endTime: TimeInterval? = nil
    ) {
        self.id = id; self.title = title; self.completed = completed
        self.source = source; self.kind = kind; self.sourceHost = sourceHost; self.endTime = endTime
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        completed = try c.decode(Bool.self, forKey: .completed)
        source = (try? c.decode(Source.self, forKey: .source)) ?? .subscription
        kind = (try? c.decode(Kind.self, forKey: .kind)) ?? .todo
        sourceHost = try? c.decodeIfPresent(String.self, forKey: .sourceHost)
        endTime = try? c.decodeIfPresent(TimeInterval.self, forKey: .endTime)
    }

    /// Calendar `.event` items automatically count as completed once their end time has passed;
    /// `.todo` items (manual tasks, Dida365/TickTick/Todoist, VTODO) require explicit completion.
    func isCompleted(on day: CalendarDay, at now: Date = Date(), calendar: Calendar = .autoupdatingCurrent) -> Bool {
        if completed { return true }
        guard kind == .event else { return false }
        if let endTime { return now.timeIntervalSince1970 >= endTime }
        return CalendarDay.today(calendar: calendar) > day
    }
}

@MainActor
@Observable
final class CalendarStore {
    private(set) var eventsByDate: [CalendarDay: [CalendarTask]] = [:]
    private(set) var urls: [String] = []
    private(set) var calDAVAccounts: [CalDAVAccount] = []
    private(set) var lastUpdated: Date?
    private(set) var itemsCountByURL: [String: Int] = [:]
    private(set) var itemsCountByAccount: [UUID: Int] = [:]
    private(set) var isRefreshing = false
    var selectedDay: CalendarDay?
    var showError = false
    var lastErrorMessage: String?

    var hasAnySubscription: Bool { !urls.isEmpty || !calDAVAccounts.isEmpty }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "OnlyCalendar", category: "CalendarStore")
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var foregroundObserver: NSObjectProtocol?

    // Preserved UserDefaults keys for backward compatibility with existing caches.
    private enum Key {
        static let urls = "calendar_subscriptions"
        static let caldav = "calendar_caldav_accounts_v1"
        static let cacheV1 = "calendar_events_cache_v1"
        static let cacheV2 = "calendar_events_cache_v2"
        static let lastUpdated = "calendar_subscriptions_last_updated"
    }

    init(defaults: UserDefaults = .standard, session: URLSession? = nil, autoRefresh: Bool = true) {
        self.defaults = defaults
        self.session = session ?? {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 15
            cfg.timeoutIntervalForResource = 30
            return URLSession(configuration: cfg)
        }()
        loadState()
        guard autoRefresh else { return }
        refreshAll()
        #if canImport(UIKit)
            foregroundObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
            ) { [weak self] _ in Task { @MainActor in self?.refreshAll() } }
        #endif
    }

    deinit {
        refreshTask?.cancel()
        if let obs = foregroundObserver { NotificationCenter.default.removeObserver(obs) }
    }

    // MARK: - Tasks & Selection

    func toggleSelection(for day: CalendarDay) { selectedDay = (selectedDay == day) ? nil : day }
    func events(for day: CalendarDay) -> [CalendarTask] { eventsByDate[day] ?? [] }

    func stats(for day: CalendarDay, now: Date = Date()) -> (completed: Int, total: Int) {
        guard let list = eventsByDate[day], !list.isEmpty else { return (0, 0) }
        return (list.reduce(0) { $0 + ($1.isCompleted(on: day, at: now) ? 1 : 0) }, list.count)
    }

    func addManualEvent(for day: CalendarDay, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        eventsByDate[day, default: []].append(CalendarTask(title: trimmed, source: .manual))
        saveCache()
    }

    func toggleCompletion(for day: CalendarDay, id: UUID) {
        guard var list = eventsByDate[day], let i = list.firstIndex(where: { $0.id == id }) else { return }
        if list[i].isCompleted(on: day) {
            list[i].completed = false
            // If user explicitly unchecks a past calendar event, stop auto-completing it by time.
            if list[i].kind == .event { list[i].endTime = Date.distantFuture.timeIntervalSince1970 }
        } else {
            list[i].completed = true
        }
        eventsByDate[day] = list
        saveCache()
    }

    func removeEvent(for day: CalendarDay, id: UUID) {
        guard var list = eventsByDate[day], let i = list.firstIndex(where: { $0.id == id }),
            list[i].source == .manual || list[i].isCompleted(on: day)
        else { return }
        list.remove(at: i)
        eventsByDate[day] = list.isEmpty ? nil : list
        saveCache()
    }

    // MARK: - ICS & CalDAV Subscriptions

    @discardableResult
    func addSubscription(urlString: String) -> Bool {
        guard let normalized = Self.normalizeSubscriptionURL(urlString) else {
            presentError("订阅地址格式无效，请使用 https:// 或 webcal:// 链接")
            return false
        }
        guard !urls.contains(normalized) else { return true }
        urls.append(normalized)
        defaults.set(urls, forKey: Key.urls)
        refreshAll()
        return true
    }

    func removeSubscriptions(at offsets: IndexSet) {
        for i in offsets.sorted(by: >) where urls.indices.contains(i) {
            itemsCountByURL.removeValue(forKey: urls.remove(at: i))
        }
        defaults.set(urls, forKey: Key.urls)
        reconcileAfterRemoval()
    }

    func addCalDAVAccount(server: String, username: String, password: String) async throws {
        guard let host = CalDAVClient.normalizeServer(server) else {
            throw CalDAVClient.ClientError(message: "CalDAV 服务器地址无效")
        }
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty, !password.isEmpty else {
            throw CalDAVClient.ClientError(message: "请填写完整的用户名和密码")
        }

        // Verify credentials & discover calendars before saving.
        let fetched = try await CalDAVClient.fetchEvents(
            server: host, username: user, password: password, calendar: .autoupdatingCurrent
        )

        if let existingIdx = calDAVAccounts.firstIndex(where: { $0.server == host && $0.username == user }) {
            let existing = calDAVAccounts[existingIdx]
            KeychainStore.save(password: password, for: existing.id)
            itemsCountByAccount[existing.id] = fetched.values.reduce(0) { $0 + $1.count }
        } else {
            let account = CalDAVAccount(server: host, username: user)
            KeychainStore.save(password: password, for: account.id)
            calDAVAccounts.append(account)
            saveCalDAVAccounts()
            itemsCountByAccount[account.id] = fetched.values.reduce(0) { $0 + $1.count }
        }

        if urls.isEmpty && calDAVAccounts.count == 1 {
            eventsByDate = Self.merge(fresh: fetched, existing: eventsByDate)
            lastUpdated = Date()
            saveCache()
        } else {
            refreshAll()
        }
    }

    func removeCalDAVAccounts(at offsets: IndexSet) {
        for i in offsets.sorted(by: >) where calDAVAccounts.indices.contains(i) {
            let removed = calDAVAccounts.remove(at: i)
            KeychainStore.delete(for: removed.id)
            itemsCountByAccount.removeValue(forKey: removed.id)
        }
        saveCalDAVAccounts()
        reconcileAfterRemoval()
    }

    private func reconcileAfterRemoval() {
        if !hasAnySubscription {
            refreshTask?.cancel()
            isRefreshing = false
            eventsByDate = eventsByDate.compactMapValues { list in
                let manual = list.filter { $0.source == .manual }
                return manual.isEmpty ? nil : manual
            }
            itemsCountByURL = [:]
            itemsCountByAccount = [:]
            saveCache()
        } else {
            refreshAll()
        }
    }

    func refreshAll() {
        refreshTask?.cancel()
        guard hasAnySubscription else { return }

        let targetURLs = urls
        let targetAccounts = calDAVAccounts.compactMap { acc -> (CalDAVAccount, String)? in
            guard let pwd = KeychainStore.password(for: acc.id) else { return nil }
            return (acc, pwd)
        }
        let session = self.session, calendar = Calendar.autoupdatingCurrent
        isRefreshing = true

        refreshTask = Task { [weak self] in
            enum SourceResult: Sendable {
                case ics(String, [CalendarDay: [CalendarTask]], Int)
                case caldav(UUID, [CalendarDay: [CalendarTask]], Int)
                case error(String)
            }

            var aggregated: [CalendarDay: [CalendarTask]] = [:]
            var urlCounts: [String: Int] = [:]
            var accCounts: [UUID: Int] = [:]
            var errors: [String] = []
            var anySuccess = false

            await withTaskGroup(of: SourceResult.self) { group in
                for u in targetURLs {
                    group.addTask {
                        switch await Self.fetchFeed(u, session: session, calendar: calendar) {
                        case .success(let (url, parsed, count)): return .ics(url, parsed, count)
                        case .failure(let err): return .error(err.message)
                        }
                    }
                }
                for (acc, pwd) in targetAccounts {
                    group.addTask {
                        do {
                            let parsed = try await CalDAVClient.fetchEvents(
                                server: acc.server, username: acc.username, password: pwd, calendar: calendar
                            )
                            return .caldav(acc.id, parsed, parsed.values.reduce(0) { $0 + $1.count })
                        } catch is CancellationError {
                            return .error("")
                        } catch {
                            return .error("\(acc.server)：\(error.localizedDescription)")
                        }
                    }
                }
                for await res in group {
                    switch res {
                    case .ics(let url, let parsed, let count):
                        anySuccess = true; urlCounts[url] = count
                        for (d, items) in parsed { aggregated[d, default: []].append(contentsOf: items) }
                    case .caldav(let id, let parsed, let count):
                        anySuccess = true; accCounts[id] = count
                        for (d, items) in parsed { aggregated[d, default: []].append(contentsOf: items) }
                    case .error(let msg) where !msg.isEmpty:
                        errors.append(msg)
                    case .error: break
                    }
                }
            }

            guard let self, !Task.isCancelled else { return }
            self.isRefreshing = false
            if anySuccess {
                self.eventsByDate = Self.merge(fresh: aggregated, existing: self.eventsByDate)
                self.itemsCountByURL = urlCounts
                self.itemsCountByAccount = accCounts
                self.lastUpdated = Date()
                self.saveCache()
            }
            if let first = errors.first {
                self.logger.error("Subscription refresh error: \(first, privacy: .public)")
                self.presentError(first)
            }
        }
    }

    // MARK: - Zero-Dependency RFC 5545 ICS Parser & Merge

    nonisolated static func normalizeSubscriptionURL(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let lower = s.lowercased()
        let rewritten = lower.hasPrefix("webcal://") ? "https://" + s.dropFirst(9)
            : lower.hasPrefix("webcals://") ? "https://" + s.dropFirst(10) : s
        guard let c = URLComponents(string: rewritten),
            let scheme = c.scheme?.lowercased(), scheme == "https" || scheme == "http",
            let host = c.host, !host.isEmpty
        else { return nil }
        return rewritten
    }

    nonisolated static func parseICS(
        _ raw: String,
        calendar: Calendar = .autoupdatingCurrent,
        sourceHost: String? = nil
    ) -> [CalendarDay: [CalendarTask]]? {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard text.contains("BEGIN:VCALENDAR") else { return nil }

        var lines: [String] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = rawLine.first, first == " " || first == "\t", !lines.isEmpty {
                lines[lines.count - 1].append(contentsOf: rawLine.dropFirst())
            } else {
                lines.append(String(rawLine))
            }
        }

        var result: [CalendarDay: [CalendarTask]] = [:]
        var inItem = false, nestedDepth = 0, currentIsTodo = false
        var summary: String?, startSpec: ICSDate?, endSpec: ICSDate?, isCompleted = false

        let hostIsTodoProvider: Bool = {
            let h = (sourceHost ?? "").lowercased()
            return h.contains("dida365") || h.contains("ticktick") || h.contains("todoist")
        }()

        func endOfDayTimestamp(_ day: CalendarDay) -> TimeInterval {
            let next = day.advanced(by: 1).components
            return calendar.date(from: DateComponents(year: next.year, month: next.month, day: next.day))?
                .timeIntervalSince1970
                ?? Double(day.dayNumber + 1) * 86_400
        }

        func flush() {
            defer { summary = nil; startSpec = nil; endSpec = nil; isCompleted = false; currentIsTodo = false }
            guard let title = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
                let start = startSpec
            else { return }
            let kind: CalendarTask.Kind = (currentIsTodo || hostIsTodoProvider) ? .todo : .event
            let lastDay: CalendarDay = if let end = endSpec, end.isAfter(start) {
                (end.isDateOnly || end.isMidnight) && end.day > start.day ? end.day.advanced(by: -1) : end.day
            } else { start.day }
            let span = min(Int(lastDay.dayNumber - start.day.dayNumber) + 1, 366)
            for offset in 0..<max(span, 0) {
                let day = start.day.advanced(by: offset)
                let sliceEnd: TimeInterval? =
                    if kind == .event {
                        if offset == span - 1, let end = endSpec, !end.isDateOnly, !end.isMidnight, let ts = end.timestamp {
                            ts
                        } else if offset == span - 1, endSpec == nil, !start.isDateOnly, let ts = start.timestamp {
                            ts
                        } else {
                            endOfDayTimestamp(day)
                        }
                    } else { nil }

                result[day, default: []].append(
                    CalendarTask(
                        title: title,
                        completed: isCompleted,
                        source: .subscription,
                        kind: kind,
                        sourceHost: sourceHost,
                        endTime: sliceEnd
                    )
                )
            }
        }

        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let header = String(line[..<colon]), value = String(line[line.index(after: colon)...])
            let name = header.split(separator: ";", maxSplits: 1).first.map { $0.uppercased() } ?? ""
            if name == "BEGIN" {
                let comp = value.trimmingCharacters(in: .whitespaces).uppercased()
                if (comp == "VEVENT" || comp == "VTODO") && !inItem {
                    inItem = true; nestedDepth = 0; currentIsTodo = (comp == "VTODO")
                    summary = nil; startSpec = nil; endSpec = nil; isCompleted = false
                } else if inItem { nestedDepth += 1 }
            } else if name == "END" {
                let comp = value.trimmingCharacters(in: .whitespaces).uppercased()
                if (comp == "VEVENT" || comp == "VTODO") && inItem && nestedDepth == 0 { flush(); inItem = false }
                else if inItem && nestedDepth > 0 { nestedDepth -= 1 }
            } else if inItem && nestedDepth == 0 {
                switch name {
                case "SUMMARY": summary = unescapeICS(value)
                case "DTSTART": startSpec = parseICSDate(header: header, value: value, calendar: calendar)
                case "DUE": if startSpec == nil { startSpec = parseICSDate(header: header, value: value, calendar: calendar) }
                case "DTEND": endSpec = parseICSDate(header: header, value: value, calendar: calendar)
                case "STATUS":
                    if value.trimmingCharacters(in: .whitespaces).uppercased() == "COMPLETED" { isCompleted = true }
                case "PERCENT-COMPLETE":
                    if Int(value.trimmingCharacters(in: .whitespaces)) == 100 { isCompleted = true }
                default: break
                }
            }
        }
        return result
    }

    nonisolated static func merge(
        fresh: [CalendarDay: [CalendarTask]],
        existing: [CalendarDay: [CalendarTask]]
    ) -> [CalendarDay: [CalendarTask]] {
        var merged = fresh
        for (day, oldList) in existing {
            var list = merged[day] ?? []

            // Preserve local completed checkmarks for recurring/persistent external events (e.g. CalDAV meetings).
            let locallyCompletedKeys = Set(
                oldList.filter { $0.source == .subscription && $0.completed }.map { "\($0.sourceHost ?? "")|\($0.title)" }
            )
            let locallyCompletedTitles = Set(
                oldList.filter { $0.source == .subscription && $0.completed }.map(\.title)
            )
            for idx in list.indices where list[idx].source == .subscription && !list[idx].completed {
                let key = "\(list[idx].sourceHost ?? "")|\(list[idx].title)"
                if locallyCompletedKeys.contains(key) || locallyCompletedTitles.contains(list[idx].title) {
                    list[idx].completed = true
                }
            }

            // Preserve all manual tasks as-is.
            list.append(contentsOf: oldList.filter { $0.source == .manual })

            // Keep previously synced subscription tasks that disappeared from the feed (e.g. completed in Dida365) as completed.
            let freshTitles = Set(list.filter { $0.source == .subscription }.map(\.title))
            for old in oldList where old.source == .subscription && !freshTitles.contains(old.title) {
                var done = old; done.completed = true; list.append(done)
            }
            if !list.isEmpty { merged[day] = list }
        }
        return merged
    }

    // MARK: - Private Helpers

    private struct ICSDate {
        let day: CalendarDay, timestamp: TimeInterval?, isDateOnly: Bool, isMidnight: Bool
        func isAfter(_ other: ICSDate) -> Bool {
            if let a = timestamp, let b = other.timestamp { return a > b }
            return day > other.day
        }
    }

    private nonisolated static func parseICSDate(header: String, value: String, calendar: Calendar) -> ICSDate? {
        let bytes = Array(value.trimmingCharacters(in: .whitespaces).utf8)
        func digits(_ start: Int, _ len: Int) -> Int? {
            guard start + len <= bytes.count else { return nil }
            var acc = 0
            for i in start..<(start + len) {
                guard bytes[i] >= 48 && bytes[i] <= 57 else { return nil }
                acc = acc * 10 + Int(bytes[i] - 48)
            }
            return acc
        }
        guard let y = digits(0, 4), let m = digits(4, 2), let d = digits(6, 2),
            (1...12).contains(m), (1...31).contains(d)
        else { return nil }
        if bytes.count == 8 {
            return ICSDate(day: CalendarDay(year: y, month: m, day: d), timestamp: nil, isDateOnly: true, isMidnight: true)
        }
        guard bytes.count >= 15, bytes[8] == UInt8(ascii: "T"),
            let hh = digits(9, 2), let mm = digits(11, 2), let ss = digits(13, 2)
        else { return nil }

        let sourceTZ: TimeZone? =
            if bytes.count >= 16 && bytes[15] == UInt8(ascii: "Z") {
                TimeZone(secondsFromGMT: 0)
            } else if let r = header.range(of: "TZID=", options: .caseInsensitive) {
                TimeZone(identifier: String(header[r.upperBound...].prefix(while: { $0 != ";" && $0 != ":" })).trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
            } else { nil }

        if let tz = sourceTZ {
            var srcCal = Calendar(identifier: .gregorian); srcCal.timeZone = tz
            if let date = srcCal.date(from: DateComponents(timeZone: tz, year: y, month: m, day: d, hour: hh, minute: mm, second: ss)) {
                let tc = calendar.dateComponents([.hour, .minute, .second], from: date)
                return ICSDate(
                    day: CalendarDay(date: date, calendar: calendar),
                    timestamp: date.timeIntervalSince1970,
                    isDateOnly: false,
                    isMidnight: tc.hour == 0 && tc.minute == 0 && tc.second == 0
                )
            }
        }
        let day = CalendarDay(year: y, month: m, day: d)
        return ICSDate(
            day: day,
            timestamp: Double(day.dayNumber) * 86_400 + Double(hh * 3600 + mm * 60 + ss),
            isDateOnly: false,
            isMidnight: hh == 0 && mm == 0 && ss == 0
        )
    }

    private nonisolated static func unescapeICS(_ text: String) -> String {
        text.replacingOccurrences(of: "\\n", with: " ")
            .replacingOccurrences(of: "\\N", with: " ")
            .replacingOccurrences(of: "\\,", with: ",")
            .replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    private struct FeedError: Error, Sendable { let message: String }

    private nonisolated static func fetchFeed(
        _ urlString: String, session: URLSession, calendar: Calendar
    ) async -> Result<(String, [CalendarDay: [CalendarTask]], Int), FeedError> {
        guard let normalized = normalizeSubscriptionURL(urlString), let url = URL(string: normalized) else {
            return .failure(FeedError(message: "无效的订阅地址：\(urlString)"))
        }
        let host = url.host ?? normalized
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .failure(FeedError(message: "拉取失败（HTTP \(http.statusCode)）：\(host)"))
            }
            guard let text = String(data: data, encoding: .utf8) else {
                return .failure(FeedError(message: "订阅返回无效编码：\(host)"))
            }
            guard let parsed = parseICS(text, calendar: calendar, sourceHost: url.host) else {
                return .failure(FeedError(message: "ICS 解析失败：\(host)"))
            }
            return .success((normalized, parsed, parsed.values.reduce(0) { $0 + $1.count }))
        } catch is CancellationError {
            return .failure(FeedError(message: ""))
        } catch {
            return .failure(FeedError(message: "拉取失败：\(host) — \(error.localizedDescription)"))
        }
    }

    private func loadState() {
        if let saved = defaults.array(forKey: Key.urls) as? [String] { urls = saved }
        if let data = defaults.data(forKey: Key.caldav),
            let saved = try? JSONDecoder().decode([CalDAVAccount].self, from: data)
        { calDAVAccounts = saved }
        if let ts = defaults.object(forKey: Key.lastUpdated) as? TimeInterval { lastUpdated = Date(timeIntervalSince1970: ts) }
        if let dict = defaults.dictionary(forKey: Key.cacheV2) as? [String: Data] {
            let decoder = JSONDecoder()
            eventsByDate = dict.reduce(into: [:]) { acc, pair in
                if let day = CalendarDay(storageKey: pair.key),
                    let items = try? decoder.decode([CalendarTask].self, from: pair.value), !items.isEmpty
                { acc[day] = items }
            }
        } else if let dict = defaults.dictionary(forKey: Key.cacheV1) as? [String: [String]] {
            eventsByDate = dict.reduce(into: [:]) { acc, pair in
                if let day = CalendarDay(storageKey: pair.key), !pair.value.isEmpty {
                    acc[day] = pair.value.map { CalendarTask(title: $0, source: .subscription) }
                }
            }
        }
    }

    private func saveCalDAVAccounts() {
        if let data = try? JSONEncoder().encode(calDAVAccounts) { defaults.set(data, forKey: Key.caldav) }
    }

    private func saveCache() {
        let encoder = JSONEncoder()
        var out: [String: Data] = [:]
        out.reserveCapacity(eventsByDate.count)
        for (day, items) in eventsByDate where !items.isEmpty {
            if let data = try? encoder.encode(items) { out[day.storageKey] = data }
        }
        defaults.set(out, forKey: Key.cacheV2)
        if let lastUpdated { defaults.set(lastUpdated.timeIntervalSince1970, forKey: Key.lastUpdated) }
    }

    private func presentError(_ message: String) {
        guard !message.isEmpty else { return }
        lastErrorMessage = message
        showError = true
    }
}

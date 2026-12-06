import Foundation
import Security

struct CalDAVAccount: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    var server: String
    var username: String
    var displayName: String

    init(id: UUID = UUID(), server: String, username: String, displayName: String? = nil) {
        self.id = id
        self.server = server
        self.username = username
        self.displayName = displayName ?? "\(username)@\(server)"
    }
}

/// Minimal iOS Keychain wrapper for storing CalDAV passwords securely (never in UserDefaults).
enum KeychainStore {
    private static var service: String {
        (Bundle.main.bundleIdentifier ?? "OnlyCalendar") + ".caldav"
    }

    static func save(password: String, for accountID: UUID) {
        let account = accountID.uuidString
        let data = Data(password.utf8)
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func password(for accountID: UUID) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: accountID.uuidString,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(for accountID: UUID) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: accountID.uuidString,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Zero-dependency RFC 4791 / RFC 6764 CalDAV client (supports DingTalk, iCloud, Fastmail, Nextcloud, etc.).
enum CalDAVClient {
    struct ClientError: LocalizedError, Sendable {
        let message: String
        var errorDescription: String? { message }
    }

    static func normalizeServer(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard let c = URLComponents(string: s),
            let scheme = c.scheme?.lowercased(), scheme == "https" || scheme == "http",
            let host = c.host, !host.isEmpty
        else { return nil }
        return c.port.map { "\(host):\($0)" } ?? host
    }

    static func fetchEvents(
        server: String,
        username: String,
        password: String,
        calendar: Calendar = .autoupdatingCurrent
    ) async throws -> [CalendarDay: [CalendarTask]] {
        guard let host = normalizeServer(server),
            let baseURL = URL(string: "https://\(host)")
        else {
            throw ClientError(message: "CalDAV 服务器地址无效")
        }

        let authHeader = "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
        let delegate = RedirectPreservingDelegate(authHeader: authHeader)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        // Step 1: Discover current-user-principal via /.well-known/caldav (with root fallback).
        let principalQuery = """
            <?xml version="1.0" encoding="utf-8"?>
            <d:propfind xmlns:d="DAV:"><d:prop><d:current-user-principal/></d:prop></d:propfind>
            """
        let wellKnownURL = baseURL.appendingPathComponent(".well-known/caldav")
        let principalXML: Data
        do {
            principalXML = try await davRequest(
                session: session, method: "PROPFIND", url: wellKnownURL,
                auth: authHeader, depth: "0", body: principalQuery
            )
        } catch let err as ClientError where err.message.contains("401") {
            throw err
        } catch {
            principalXML = try await davRequest(
                session: session, method: "PROPFIND", url: baseURL,
                auth: authHeader, depth: "0", body: principalQuery
            )
        }

        guard let principalHref = DAVXMLParser.firstHref(in: principalXML, insideElement: "current-user-principal"),
            let principalURL = URL(string: principalHref, relativeTo: baseURL)?.absoluteURL
        else {
            throw ClientError(message: "无法发现 CalDAV 用户主目录，请检查服务器地址")
        }

        // Step 2: Discover calendar-home-set.
        let homeQuery = """
            <?xml version="1.0" encoding="utf-8"?>
            <d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
              <d:prop><c:calendar-home-set/></d:prop>
            </d:propfind>
            """
        let homeXML = try await davRequest(
            session: session, method: "PROPFIND", url: principalURL,
            auth: authHeader, depth: "0", body: homeQuery
        )
        guard let homeHref = DAVXMLParser.firstHref(in: homeXML, insideElement: "calendar-home-set"),
            let homeURL = URL(string: homeHref, relativeTo: principalURL)?.absoluteURL
        else {
            throw ClientError(message: "无法发现 CalDAV 日历列表路径")
        }

        // Step 3: Enumerate all calendar collections.
        let listQuery = """
            <?xml version="1.0" encoding="utf-8"?>
            <d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
              <d:prop><d:resourcetype/><d:displayname/></d:prop>
            </d:propfind>
            """
        let listXML = try await davRequest(
            session: session, method: "PROPFIND", url: homeURL,
            auth: authHeader, depth: "1", body: listQuery
        )
        let calURLs = DAVXMLParser.calendarCollectionHrefs(in: listXML).compactMap {
            URL(string: $0, relativeTo: homeURL)?.absoluteURL
        }
        guard !calURLs.isEmpty else { return [:] }

        // Step 4: REPORT calendar-query across all discovered calendars (-90d ... +365d).
        let today = CalendarDay.today(calendar: calendar)
        let startStamp = caldavTimestamp(for: today.advanced(by: -90))
        let endStamp = caldavTimestamp(for: today.advanced(by: 365))

        let expandBody = """
            <?xml version="1.0" encoding="utf-8"?>
            <c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
              <d:prop><d:getetag/><c:calendar-data><c:expand start="\(startStamp)" end="\(endStamp)"/></c:calendar-data></d:prop>
              <c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT">
                <c:time-range start="\(startStamp)" end="\(endStamp)"/>
              </c:comp-filter></c:comp-filter></c:filter>
            </c:calendar-query>
            """
        let plainBody = """
            <?xml version="1.0" encoding="utf-8"?>
            <c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
              <d:prop><d:getetag/><c:calendar-data/></d:prop>
              <c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT">
                <c:time-range start="\(startStamp)" end="\(endStamp)"/>
              </c:comp-filter></c:comp-filter></c:filter>
            </c:calendar-query>
            """

        var merged: [CalendarDay: [CalendarTask]] = [:]
        for calURL in calURLs {
            let reportXML: Data
            do {
                reportXML = try await davRequest(
                    session: session, method: "REPORT", url: calURL,
                    auth: authHeader, depth: "1", body: expandBody
                )
            } catch {
                reportXML = try await davRequest(
                    session: session, method: "REPORT", url: calURL,
                    auth: authHeader, depth: "1", body: plainBody
                )
            }

            for icsBlob in DAVXMLParser.calendarDataBlobs(in: reportXML) {
                if let parsed = CalendarStore.parseICS(icsBlob, calendar: calendar, sourceHost: host) {
                    for (day, tasks) in parsed {
                        merged[day, default: []].append(contentsOf: tasks)
                    }
                }
            }
        }
        return merged
    }

    private static func caldavTimestamp(for day: CalendarDay) -> String {
        let (y, m, d) = day.components
        return String(format: "%04d%02d%02dT000000Z", y, m, d)
    }

    private static func davRequest(
        session: URLSession,
        method: String,
        url: URL,
        auth: String,
        depth: String,
        body: String
    ) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(auth, forHTTPHeaderField: "Authorization")
        req.setValue(depth, forHTTPHeaderField: "Depth")
        req.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("OnlyCalendar/1.5", forHTTPHeaderField: "User-Agent")
        req.httpBody = Data(body.utf8)

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw ClientError(message: "CalDAV 认证失败（HTTP \(http.statusCode)），请检查用户名和密码")
            }
            guard (200..<300).contains(http.statusCode) else {
                throw ClientError(message: "CalDAV 请求失败（HTTP \(http.statusCode)）")
            }
        }
        return data
    }
}

/// Preserves PROPFIND/REPORT method, body, Depth, and Authorization across 301/302 redirects (required by DingTalk).
private final class RedirectPreservingDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let authHeader: String
    init(authHeader: String) { self.authHeader = authHeader }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let targetURL = request.url, let orig = task.originalRequest else { return request }
        var redirected = URLRequest(url: targetURL)
        redirected.httpMethod = orig.httpMethod
        redirected.httpBody = orig.httpBody
        redirected.setValue(authHeader, forHTTPHeaderField: "Authorization")
        if let depth = orig.value(forHTTPHeaderField: "Depth") {
            redirected.setValue(depth, forHTTPHeaderField: "Depth")
        }
        if let ct = orig.value(forHTTPHeaderField: "Content-Type") {
            redirected.setValue(ct, forHTTPHeaderField: "Content-Type")
        }
        redirected.setValue("OnlyCalendar/1.5", forHTTPHeaderField: "User-Agent")
        return redirected
    }
}

/// Lightweight namespace-agnostic WebDAV / CalDAV XML extractor using Foundation's `XMLParser`.
enum DAVXMLParser {
    static func firstHref(in data: Data, insideElement containerLocalName: String) -> String? {
        let handler = Handler(mode: .containerHref(containerLocalName.lowercased()))
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = handler
        parser.parse()
        return handler.results.first
    }

    static func calendarCollectionHrefs(in data: Data) -> [String] {
        let handler = Handler(mode: .calendarCollections)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = handler
        parser.parse()
        return handler.results
    }

    static func calendarDataBlobs(in data: Data) -> [String] {
        let handler = Handler(mode: .calendarData)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = handler
        parser.parse()
        return handler.results
    }

    private final class Handler: NSObject, XMLParserDelegate {
        enum Mode {
            case containerHref(String)
            case calendarCollections
            case calendarData
        }

        let mode: Mode
        var results: [String] = []
        private var stack: [String] = []
        private var buffer = ""
        private var currentResponseHref: String?
        private var currentResponseIsCalendar = false

        init(mode: Mode) { self.mode = mode }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let local = Self.localName(elementName)
            stack.append(local)
            buffer = ""
            if case .calendarCollections = mode {
                if local == "response" {
                    currentResponseHref = nil
                    currentResponseIsCalendar = false
                } else if local == "calendar" && stack.contains("resourcetype") {
                    currentResponseIsCalendar = true
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            buffer.append(string)
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let local = Self.localName(elementName)
            let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)

            switch mode {
            case .containerHref(let target):
                if local == "href", stack.dropLast().contains(target), !trimmed.isEmpty {
                    results.append(trimmed)
                }
            case .calendarCollections:
                if local == "href", stack.dropLast().last == "response", !trimmed.isEmpty {
                    currentResponseHref = trimmed
                } else if local == "response" {
                    if currentResponseIsCalendar, let href = currentResponseHref {
                        results.append(href)
                    }
                    currentResponseHref = nil
                    currentResponseIsCalendar = false
                }
            case .calendarData:
                if local == "calendar-data", !trimmed.isEmpty {
                    results.append(buffer)
                }
            }

            if !stack.isEmpty { stack.removeLast() }
            buffer = ""
        }

        private static func localName(_ raw: String) -> String {
            raw.split(separator: ":").last.map { $0.lowercased() } ?? raw.lowercased()
        }
    }
}

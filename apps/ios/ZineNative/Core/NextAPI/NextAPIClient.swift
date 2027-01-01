import Foundation

enum NextAPIError: Error, Equatable, LocalizedError {
    case missingSession
    case invalidResponse
    /// Getting the sign-in token failed before any request was sent.
    case token(String)
    /// The request never got an answer from the server.
    case transport(path: String, code: Int, description: String)
    case service(status: Int, code: String, message: String, requestID: String?)

    var errorDescription: String? {
        switch self {
        case .missingSession: "Your session ended. Sign in again."
        case .invalidResponse: "Zine sent a response this version of the app cannot read."
        case let .token(detail): "Your sign-in token could not be fetched (\(detail))."
        case let .transport(path, code, description): "No answer for \(path): \(description) (\(code))."
        case let .service(_, _, message, _): message
        }
    }
}

/// The format filters, as the new API names content types. Home and Library offer them all, in
/// this order.
enum NextContentFilter: String, CaseIterable, Hashable, Sendable {
    case all, videos, podcasts, articles, posts, books

    /// Home's pages. Books come last (Erik, 23 Dec 2026).
    static let home = allCases

    var types: [String] {
        switch self {
        case .all: []
        case .articles: ["article"]
        case .videos: ["video"]
        case .podcasts: ["podcast_episode"]
        case .posts: ["post", "thread"]
        case .books: ["book"]
        }
    }
}

/// The new API (`apps/api`, `/v1`). Home reads through it; the bookmark page's calls, including
/// its few changes, are in `NextAPIClient+Bookmark.swift`.
struct NextAPIClient: Sendable {
    typealias TokenProvider = @Sendable () async throws -> String

    static let pageSize = 30

    let baseURL: URL
    let tokenProvider: TokenProvider
    var session: URLSession = .shared
    /// Called when the service answers 401: the token is forgotten (`NextTokenCache.invalidate`)
    /// and the request is sent once more with a new one.
    var tokenRejected: (@Sendable () -> Void)?
    /// Where People's answers are kept for its next first frame; nil keeps nothing.
    var peopleCache: NextPeopleCache?

    /// `GET /v1/home`: the composed edition, including what you have started.
    func home() async throws -> NextHome {
        try await homeResponse().value
    }

    /// `GET /v1/home` with the bytes it came in, which Home keeps on disk (`NextHomeCache`).
    func homeResponse() async throws -> NextResponse<NextHome> {
        try await fetch("/v1/home")
    }

    /// Open saves (not archived, not finished), newest first as the API orders them; with
    /// `options`, a format page's own sort and the finished and archived saves it shows.
    func openSaves(
        filter: NextContentFilter = .all, options: NextHomeListOptions = .standard, cursor: String? = nil
    ) async throws -> NextItemPage {
        try await openSavesResponse(filter: filter, options: options, cursor: cursor).value
    }

    /// The inbox's first page.
    func inbox() async throws -> NextItemPage {
        try await inboxResponse().value
    }

    func openSavesResponse(
        filter: NextContentFilter = .all, options: NextHomeListOptions = .standard, cursor: String? = nil
    ) async throws -> NextResponse<NextItemPage> {
        // The Books page is grouped by reading state, so it needs them all (`NextHomeStore.fetch`).
        let limit = filter == .books ? Self.maxPageSize : Self.pageSize
        var query = options.queryItems(types: filter.types, limit: limit, cursor: cursor)
        // Posts are drawn from more than a card's fields (`NextPostFacts`).
        if filter == .posts { query.append(URLQueryItem(name: "include", value: "post")) }
        // A card's "7 min read"; the list leaves it out unless asked (Erik, 1 Jan 2027).
        if filter == .articles { query.append(URLQueryItem(name: "include", value: "readMinutes")) }
        return try await fetch("/v1/items", query: query)
    }

    /// The first page of what waits in the inbox, with its bytes.
    func inboxResponse() async throws -> NextResponse<NextItemPage> {
        try await fetch("/v1/items", query: [
            URLQueryItem(name: "status", value: "received"),
            URLQueryItem(name: "archived", value: "false"),
            URLQueryItem(name: "limit", value: String(Self.pageSize)),
        ])
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try await send("GET", path, query: query)
    }

    /// A GET, decoded, with the bytes it was decoded from.
    func fetch<T: Decodable & Sendable>(_ path: String, query: [URLQueryItem] = []) async throws -> NextResponse<T> {
        let data = try await exchange("GET", path, query: query)
        return NextResponse(value: try Self.decode(T.self, from: data, method: "GET", path: path), data: data)
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data, method: String, path: String) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            log("unreadable \(T.self) for \(method) \(path): \(String(reflecting: error))")
            report(NextAPIFailure(kind: .decode, method: method, path: path))
            throw NextAPIError.invalidResponse
        }
    }

    /// Sends a request with an optional JSON body and decodes the answer. `path` is already
    /// percent-encoded (see `pathSegment`); query values are encoded here, strictly enough that a
    /// `+` or `&` inside a value (a URL, a cursor, a creator's name) reaches the server intact.
    func send<T: Decodable>(
        _ method: String, _ path: String, query: [URLQueryItem] = [], body: (any Encodable & Sendable)? = nil
    ) async throws -> T {
        let data = try await exchange(method, path, query: query, body: body)
        return try Self.decode(T.self, from: data, method: method, path: path)
    }

    /// Sends a change whose answer the caller does not read. A 2xx status means the change landed,
    /// whatever the body says, so the body is not decoded: a change that happened is never reported
    /// as failed because its answer has a shape this build does not know.
    func change(
        _ method: String, _ path: String, body: (any Encodable & Sendable)? = nil
    ) async throws {
        _ = try await exchange(method, path, body: body)
    }

    /// Sends the request and returns the body of a 2xx answer; any other status throws `.service`.
    private func exchange(
        _ method: String, _ path: String, query: [URLQueryItem] = [], body: (any Encodable & Sendable)? = nil,
        retrying: Bool = false
    ) async throws -> Data {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        var basePath = components.percentEncodedPath
        if basePath.hasSuffix("/") { basePath.removeLast() }
        components.percentEncodedPath = basePath + path
        if !query.isEmpty {
            components.percentEncodedQueryItems = query.map {
                URLQueryItem(name: Self.queryEncoded($0.name), value: $0.value.map(Self.queryEncoded))
            }
        }
        var request = URLRequest(url: components.url!)
        // Timing for `-next-perf-log` (see `NextPerf`): one line per request, with duplicates.
        let perfKey = "\(method) \(path)" + (components.percentEncodedQuery.map { "?" + $0 } ?? "")
        let perfStart = NextPerf.now()
        let duplicate = NextPerf.requestStarted(perfKey)
        var perfStatus = "transport-error", perfBytes = 0, perfToken = 0.0
        defer {
            NextPerf.requestFinished(perfKey, ms: NextPerf.now() - perfStart, detail:
                "\(perfKey) status=\(perfStatus) bytes=\(perfBytes) token=\(String(format: "%.0f", perfToken)) dup=\(duplicate)")
        }
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let token: String
        do {
            token = try await tokenProvider()
        } catch let error as NextAPIError {
            throw error
        } catch {
            Self.log("token failed for \(path): \(String(reflecting: error))")
            if !(error is CancellationError) { Self.report(NextAPIFailure(kind: .token, method: method, path: path)) }
            throw NextAPIError.token(Self.describe(error))
        }
        perfToken = NextPerf.now() - perfStart
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            Self.log("request failed for \(path) (task cancelled: \(Task.isCancelled)): \(String(reflecting: error))")
            let code = (error as? URLError)?.errorCode ?? (error as NSError).code
            if !(error is CancellationError), code != NSURLErrorCancelled {
                Self.report(NextAPIFailure(kind: .transport, method: method, path: path, status: code))
            }
            throw NextAPIError.transport(path: path, code: code, description: Self.describe(error))
        }
        guard let http = response as? HTTPURLResponse else { throw NextAPIError.invalidResponse }
        perfStatus = String(http.statusCode)
        perfBytes = data.count
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 { Self.log("401 for \(path); token claims: \(Self.claimSummary(token))") }
            if http.statusCode == 401, !retrying, let tokenRejected {
                tokenRejected()
                return try await exchange(method, path, query: query, body: body, retrying: true)
            }
            let body = (try? JSONDecoder().decode(NextErrorEnvelope.self, from: data))?.error
            Self.report(NextAPIFailure(
                kind: .service, method: method, path: path, status: http.statusCode, code: body?.code))
            throw NextAPIError.service(
                status: http.statusCode,
                code: body?.code ?? "request_failed",
                message: body?.message ?? "The request could not be completed (\(http.statusCode)).",
                requestID: http.value(forHTTPHeaderField: "x-request-id")
            )
        }
        return data
    }
}

extension NextAPIClient {
    private static let queryAllowed = CharacterSet(charactersIn:
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~,")
    private static let segmentAllowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))

    static func queryEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? value
    }

    /// One path segment, with `/` and anything else unsafe in a path percent-encoded.
    static func pathSegment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: segmentAllowed) ?? value
    }

    static func describe(_ error: Error) -> String {
        if error is CancellationError { return "cancelled by the app" }
        let error = error as NSError
        return "\(error.domain) \(error.code): \(error.localizedDescription)"
    }

    /// Which party the token was issued to and which claims it carries. Never the token itself.
    static func claimSummary(_ jwt: String) -> String {
        let parts = jwt.split(separator: ".")
        guard parts.count == 3 else { return "not a JWT" }
        var base64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return "unreadable" }
        let azp = claims["azp"].map { "\($0)" } ?? "absent"
        return "azp=\(azp) sid=\(claims["sid"] != nil) aud=\(claims["aud"] != nil) keys=\(claims.keys.sorted())"
    }

    /// Told of every failed request (`app_error`), set by the signed-in app. Failures of
    /// `/v1/activity` itself are left out, so reporting can never feed on its own failures.
    nonisolated(unsafe) static var failureObserver: (@Sendable (NextAPIFailure) -> Void)?

    static func report(_ failure: NextAPIFailure) {
        guard !failure.route.hasPrefix("/v1/activity") else { return }
        failureObserver?(failure)
    }

    /// Printed so a device console (`devicectl ... --console`) shows what went wrong.
    static func log(_ message: String) {
        print("[NextAPI] \(message)")
    }
}

/// A decoded answer and the bytes it came in.
struct NextResponse<Value: Sendable>: Sendable {
    var value: Value
    var data: Data
}

/// Keeps the sign-in token between requests, in memory only, until shortly before it expires, so
/// a request does not wait for a busy main thread to hand it one (Clerk's `getToken` runs on the
/// main actor even when its own cache answers). Concurrent requests that find no usable token
/// share one fetch. The token is never logged or written anywhere.
final class NextTokenCache: @unchecked Sendable {
    typealias Fetch = @Sendable () async throws -> String

    /// A token is used until this many seconds before it expires (Clerk's own margin is 10).
    static let margin: TimeInterval = 15

    private let fetch: Fetch
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var token: String?
    private var expiresAt: Date?
    private var refresh: Task<String, Error>?

    init(now: @escaping @Sendable () -> Date = Date.init, fetch: @escaping Fetch) {
        self.now = now
        self.fetch = fetch
    }

    func token() async throws -> String {
        let (cached, task): (String?, Task<String, Error>?) = lock.withLock {
            if let token, let expiresAt, expiresAt.timeIntervalSince(now()) > Self.margin { return (token, nil) }
            if let refresh { return (nil, refresh) }
            let fetch = self.fetch
            let task = Task { try await fetch() }
            refresh = task
            return (nil, task)
        }
        if let cached { return cached }
        guard let task else { throw NextAPIError.missingSession }
        do {
            let value = try await task.value
            lock.withLock {
                if refresh == task { refresh = nil }
                // A token whose expiry cannot be read is used once and not kept.
                if let expiry = Self.expiry(of: value) {
                    token = value
                    expiresAt = expiry
                }
            }
            return value
        } catch {
            lock.withLock { if refresh == task { refresh = nil } }
            throw error
        }
    }

    /// Forgets the token, so the next request fetches a new one.
    func invalidate() {
        lock.withLock {
            token = nil
            expiresAt = nil
        }
    }

    /// The `exp` claim of a JWT.
    static func expiry(of jwt: String) -> Date? {
        let parts = jwt.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var base64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = (claims["exp"] as? NSNumber)?.doubleValue
        else { return nil }
        return Date(timeIntervalSince1970: exp)
    }

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var current: (user: String, cache: NextTokenCache)?

    /// One cache per signed-in user for the whole process, whichever copy of the shell asks: a
    /// different user gets a new, empty one, so a token never crosses accounts.
    static func shared(for userID: String, fetch: @escaping Fetch) -> NextTokenCache {
        registryLock.withLock {
            if let current, current.user == userID { return current.cache }
            let cache = NextTokenCache(fetch: fetch)
            current = (userID, cache)
            return cache
        }
    }

    /// Signing out forgets every token.
    static func reset() {
        registryLock.withLock {
            current?.cache.invalidate()
            current = nil
        }
    }
}

/// The new API's error body: `{ "error": { "code", "message" } }`.
private struct NextErrorEnvelope: Decodable {
    struct Body: Decodable { var code: String?; var message: String? }
    var error: Body?
}

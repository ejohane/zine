import Foundation

/// The share extension's and Add bookmark sheet's calls to the new API (`apps/api`, `/v1`).
struct BookmarkShareClient: Sendable {
    typealias SharedTextProvider = @MainActor @Sendable () async -> String?
    typealias TokenProvider = @MainActor @Sendable () async throws -> String

    var preview: @Sendable (_ url: URL) async throws -> BookmarkSharePreview
    var listTags: @Sendable () async throws -> [BookmarkShareTag]
    /// `idempotencyKey` must be reused when retrying the same save, and changed with the payload.
    var save: @Sendable (_ url: URL, _ tags: [String], _ idempotencyKey: String) async throws -> BookmarkShareSaveResult

    static func live(
        baseURL: URL,
        session: URLSession = .shared,
        tokenProvider: @escaping TokenProvider,
        sharedTextProvider: @escaping SharedTextProvider = { nil }
    ) -> BookmarkShareClient {
        let transport = BookmarkShareTransport(
            baseURL: baseURL,
            session: session,
            tokenProvider: tokenProvider
        )

        return BookmarkShareClient(
            preview: { url in
                let response: PreviewResponse = try await transport.post(
                    path: "/v1/saves/preview",
                    body: PreviewBody(url: url.absoluteString, sharedText: await sharedTextProvider())
                )
                return response.preview
            },
            listTags: {
                let response: TagsResponse = try await transport.get(path: "/v1/tags")
                return response.tags
            },
            save: { url, tags, idempotencyKey in
                // The shared text only helps the preview; `POST /v1/saves` takes url and tags.
                let response: SaveResponse = try await transport.post(
                    path: "/v1/saves",
                    body: SaveBody(url: url.absoluteString, tags: tags),
                    headers: ["Idempotency-Key": idempotencyKey]
                )
                // Reddit refuses Zine's server but not the phone, so a new Reddit save gets its
                // picture and text from here. Best effort: the save already succeeded.
                if response.save.outcome == .created, RedditLinkDetails.isRedditLink(url) {
                    await RedditLinkDetails.contribute(
                        itemID: response.item.id,
                        url: url,
                        session: session,
                        transport: transport
                    )
                }
                return BookmarkShareSaveResult(
                    status: response.save.outcome,
                    itemID: response.item.id,
                    saveID: response.save.id
                )
            }
        )
    }
}

private struct BookmarkShareTransport: Sendable {
    let baseURL: URL
    let session: URLSession
    let tokenProvider: BookmarkShareClient.TokenProvider

    func get<Response: Decodable & Sendable>(path: String) async throws -> Response {
        let request = try await authorizedRequest(path: path, method: "GET")
        return try await execute(request)
    }

    func post<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Body,
        headers: [String: String] = [:]
    ) async throws -> Response {
        var request = try await authorizedRequest(path: path, method: "POST")
        request.httpBody = try JSONEncoder().encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }

        return try await execute(request)
    }

    private func authorizedRequest(path: String, method: String) async throws -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let token = try await tokenProvider()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func execute<Response: Decodable & Sendable>(
        _ request: URLRequest
    ) async throws -> Response {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BookmarkShareError.invalidResponse
        }

        guard (200..<300).contains(http.statusCode) else {
            switch http.statusCode {
            case 401, 403:
                throw BookmarkShareError.signedOut
            case 422:
                throw BookmarkShareError.unsupportedURL
            default:
                let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data)
                throw BookmarkShareError.server(
                    status: http.statusCode,
                    message: envelope?.error.message
                        ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
                )
            }
        }

        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw BookmarkShareError.invalidResponse
        }
    }
}

/// Synthesized encoding leaves a nil `sharedText` out, which the strict request schema needs.
private struct PreviewBody: Encodable, Sendable {
    let url: String
    let sharedText: String?
}

private struct SaveBody: Encodable, Sendable {
    let url: String
    let tags: [String]
}

private struct PreviewResponse: Decodable, Sendable {
    let preview: BookmarkSharePreview
}

private struct TagsResponse: Decodable, Sendable {
    let tags: [BookmarkShareTag]
}

private struct SaveResponse: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        let id: String
    }

    struct Save: Decodable, Sendable {
        let id: String
        let outcome: BookmarkShareSaveStatus
    }

    let item: Item
    let save: Save
}

/// The `/v1` error envelope: `{ "error": { "code", "message" } }`.
private struct ErrorEnvelope: Decodable {
    struct Body: Decodable {
        let code: String
        let message: String
    }

    let error: Body
}

/// What a Reddit post page tells the phone that Reddit won't tell Zine's server.
struct RedditLinkDetails: Equatable, Sendable {
    var imageURL: URL?
    var text: String?

    static func isRedditLink(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        let isReddit = host == "reddit.com" || host.hasSuffix(".reddit.com") || host == "redd.it"
        // Posts (/r/x/comments/id), share links (/r/x/s/code) and redd.it short links.
        return isReddit && (host == "redd.it" || url.path().contains("/comments/") || url.path().contains("/s/"))
    }

    /// Reads `og:image` and `og:description` from a Reddit post page.
    static func parse(html: String) -> RedditLinkDetails {
        var details = RedditLinkDetails()
        if let image = meta("og:image", in: html), let url = URL(string: image), url.scheme == "https",
           !image.contains("redditstatic.com") {
            details.imageURL = url
        }
        if let text = meta("og:description", in: html)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty, !text.hasPrefix("Posted by "), !text.hasPrefix("Explore this post") {
            details.text = String(text.prefix(4000))
        }
        return details
    }

    static func meta(_ property: String, in html: String) -> String? {
        let name = NSRegularExpression.escapedPattern(for: property)
        let content = #"content=(?:"([^"]*)"|'([^']*)')"#
        let key = #"(?:property|name)=["']\#(name)["']"#
        for pattern in [#"<meta\s[^>]*\#(key)[^>]*\#(content)"#, #"<meta\s[^>]*\#(content)[^>]*\#(key)"#] {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html))
            else { continue }
            for group in 1...2 {
                if let range = Range(match.range(at: group), in: html) {
                    let value = decodeEntities(String(html[range]))
                    if !value.isEmpty { return value }
                }
            }
        }
        return nil
    }

    private static func decodeEntities(_ value: String) -> String {
        var result = value
        for (entity, character) in [
            ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&"),
        ] {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        return result
    }

    fileprivate static func contribute(
        itemID: String,
        url: URL,
        session: URLSession,
        transport: BookmarkShareTransport
    ) async {
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        guard let fetched = try? await session.data(for: request),
              let http = fetched.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let html = String(data: fetched.0.prefix(3_000_000), encoding: .utf8)
        else { return }
        let details = parse(html: html)
        let source = (http.url ?? url).absoluteString
        if let image = details.imageURL {
            await post(itemID: itemID, field: "thumbnail", value: image.absoluteString, source: source, transport: transport)
        }
        if let text = details.text {
            await post(itemID: itemID, field: "description", value: text, source: source, transport: transport)
        }
    }

    private static func post(
        itemID: String,
        field: String,
        value: String,
        source: String,
        transport: BookmarkShareTransport
    ) async {
        let body = ContributionBody(
            field: field,
            value: value,
            provenance: .init(sourceUrl: source, method: "device-link-preview")
        )
        let _: IgnoredResponse? = try? await transport.post(
            path: "/v1/items/\(itemID)/enrichment",
            body: body
        )
    }
}

private struct ContributionBody: Encodable, Sendable {
    struct Provenance: Encodable, Sendable {
        let sourceUrl: String
        let method: String
    }

    let field: String
    let value: String
    let category = "source"
    let provenance: Provenance
}

private struct IgnoredResponse: Decodable, Sendable {}

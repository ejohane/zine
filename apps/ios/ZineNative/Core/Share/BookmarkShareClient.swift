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

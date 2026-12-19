import Foundation
import Testing
import UniformTypeIdentifiers
#if canImport(ZineCore)
@testable import ZineCore
#else
@testable import ZineNative
#endif

/// Serialized: the live-client tests share one stub URL protocol handler.
@MainActor
@Suite(.serialized)
struct BookmarkShareTests {
    @Test
    func readsRedditPostPictureAndTextFromThePage() throws {
        let html = """
        <html><head><title>Reddit</title>
        <meta property="og:title" content="Tennis player gets her serve interrupted">
        <meta property="og:image" content="https://preview.redd.it/abc.jpeg?width=1080&amp;s=123">
        <meta content="It&#39;s the best thing I&#x27;ve seen today" property="og:description">
        </head></html>
        """
        let details = RedditLinkDetails.parse(html: html)
        #expect(details.imageURL?.absoluteString == "https://preview.redd.it/abc.jpeg?width=1080&s=123")
        #expect(details.text == "It's the best thing I've seen today")

        let shell = RedditLinkDetails.parse(html: "<html><head><title>Reddit</title></head></html>")
        #expect(shell == RedditLinkDetails())
        let generic = RedditLinkDetails.parse(html: """
        <meta property="og:image" content="https://www.redditstatic.com/icon.png">
        <meta name="og:description" content="Posted by u/someone - 42 votes and 3 comments">
        """)
        #expect(generic == RedditLinkDetails())
    }

    @Test
    func recognisesRedditPostLinks() throws {
        for link in [
            "https://www.reddit.com/r/MadeMeSmile/comments/1yndz62/tennis/",
            "https://www.reddit.com/r/MadeMeSmile/s/kkSxeGRyTn",
            "https://old.reddit.com/r/swift/comments/abc123/",
            "https://redd.it/abc123",
        ] {
            #expect(RedditLinkDetails.isRedditLink(try #require(URL(string: link))))
        }
        for link in ["https://www.reddit.com/r/swift/", "https://example.com/comments/1", "https://notreddit.com/r/x/comments/1"] {
            #expect(!RedditLinkDetails.isRedditLink(try #require(URL(string: link))))
        }
    }

    @Test
    func extractsURLFromJoinedKindleShareText() throws {
        let text = "I think you might like this book: The Devil's Chessboard: Allen Dulles, the CIA, and the Rise of America's Secret Government by David Talbothttps://www.amazon.com/dp/B00SFZB93Y?ref_=quick_view_ref_tag"
        #expect(SharedLinkText.url(in: text)?.absoluteString == "https://www.amazon.com/dp/B00SFZB93Y?ref_=quick_view_ref_tag")
        #expect(SharedLinkText.url(in: "A book\nhttps://www.amazon.com/dp/B00SFZB93Y")?.host == "www.amazon.com")
        #expect(SharedLinkText.url(in: "file:///tmp/book.epub") == nil)
        #expect(SharedLinkText.url(in: "There is no link here") == nil)
    }

    @Test
    func loadsKindleAttachmentsAndPreservesRichTextAlongsideURLOnlyAttachment() async throws {
        let text = "I think you might like this book: The Devil's Chessboard: Allen Dulles, the CIA, and the Rise of America's Secret Government by David Talbothttps://www.amazon.com/dp/B00SFZB93Y?ref_=quick_view_ref_tag"
        let url = try #require(URL(string: "https://www.amazon.com/dp/B00SFZB93Y?ref_=quick_view_ref_tag"))
        let item = NSExtensionItem()
        item.attachments = [
            NSItemProvider(item: url as NSURL, typeIdentifier: UTType.url.identifier),
            NSItemProvider(item: url.absoluteString as NSString, typeIdentifier: UTType.plainText.identifier),
            NSItemProvider(item: text as NSString, typeIdentifier: UTType.plainText.identifier),
        ]
        #expect(try await ShareItemLoader.url(from: [item]) == url)
        #expect(await ShareItemLoader.text(from: [item]) == text)
        item.attachments = [NSItemProvider(item: text as NSString, typeIdentifier: UTType.plainText.identifier)]
        #expect(try await ShareItemLoader.url(from: [item]) == url)
        item.attachments = nil
        item.attributedContentText = NSAttributedString(string: text)
        #expect(try await ShareItemLoader.url(from: [item]) == url)
        #expect(await ShareItemLoader.text(from: [item]) == text)
        item.attributedContentText = NSAttributedString(string: "Unrelated shared prose https://example.com")
        #expect(await ShareItemLoader.text(from: [item]) == nil)
        item.attributedContentText = NSAttributedString(string: text + String(repeating: "x", count: 4096))
        #expect(await ShareItemLoader.text(from: [item]) == nil)
    }

    @Test
    func loadsPreviewAndSavesCreatedBookmark() async throws {
        let preview = makeBookmarkSharePreview()
        let saves = SaveRecorder()
        let client = BookmarkShareClient(
            preview: { url in
                #expect(url.absoluteString == "https://example.com/story")
                return preview
            },
            listTags: {
                [
                    BookmarkShareTag(name: "Design", count: 3),
                    BookmarkShareTag(name: "Reading", count: 1),
                ]
            },
            save: { _, tags, key in
                await saves.record(tags: tags, key: key)
                return makeSaveResult()
            }
        )
        let store = BookmarkShareStore(
            loadURL: { URL(string: "https://example.com/story")! },
            client: client
        )

        await store.load()

        #expect(store.phase == .ready)
        #expect(store.preview == preview)
        #expect(store.availableTags.map(\.name) == ["Design", "Reading"])
        #expect(store.selectTag(named: " design "))
        #expect(store.selectTag(named: "Product   Research"))
        #expect(store.selectedTags == ["Design", "Product Research"])
        #expect(await store.save())
        #expect(store.phase == .saved)
        #expect(store.saveStatus == .created)
        // The save response has no metadata: the loaded preview stays on screen.
        #expect(store.preview == preview)
        #expect(await saves.attempts.map(\.tags) == [["Design", "Product Research"]])
        #expect(await saves.attempts.first?.key.isEmpty == false)
    }

    @Test
    func retryingTheSameSaveReusesItsIdempotencyKeyAndAChangedSaveGetsANewOne() async throws {
        let saves = SaveRecorder()
        var generated = 0
        let client = BookmarkShareClient(
            preview: { _ in makeBookmarkSharePreview() },
            listTags: { [] },
            save: { _, tags, key in
                await saves.record(tags: tags, key: key)
                // The first two attempts lose their response; the third succeeds.
                if await saves.attempts.count < 3 {
                    throw URLError(.networkConnectionLost)
                }
                return makeSaveResult(status: .alreadySaved)
            }
        )
        let store = BookmarkShareStore(
            loadURL: { URL(string: "https://example.com/story")! },
            client: client,
            makeIdempotencyKey: {
                generated += 1
                return "key-\(generated)"
            }
        )

        await store.load()
        #expect(store.selectTag(named: "Design"))
        #expect(!(await store.save()))
        #expect(store.phase == .failed)

        await store.retry()
        #expect(store.phase == .ready)
        #expect(!(await store.save()))

        await store.retry()
        #expect(store.selectTag(named: "Reading"))
        #expect(await store.save())
        #expect(store.saveStatus == .alreadySaved)

        let attempts = await saves.attempts
        #expect(attempts.map(\.key) == ["key-1", "key-1", "key-2"])
        #expect(attempts.map(\.tags) == [["Design"], ["Design"], ["Design", "Reading"]])
    }

    @Test
    func rejectsNonWebLinksBeforePreviewing() async {
        let client = BookmarkShareClient(
            preview: { _ in
                Issue.record("Preview should not be requested for a non-web URL")
                return makeBookmarkSharePreview()
            },
            listTags: {
                Issue.record("Tags should not be requested for a non-web URL")
                return []
            },
            save: { _, _, _ in
                Issue.record("Save should not be requested for a non-web URL")
                return makeSaveResult()
            }
        )
        let store = BookmarkShareStore(
            loadURL: { URL(string: "file:///tmp/story")! },
            client: client
        )

        await store.load()

        #expect(store.phase == .failed)
        #expect(store.errorMessage == BookmarkShareError.unsupportedURL.errorDescription)
    }

    @Test
    func tagLoadingFailureDoesNotBlockSaving() async {
        let client = BookmarkShareClient(
            preview: { _ in makeBookmarkSharePreview() },
            listTags: {
                throw BookmarkShareError.server(status: 500, message: "Unavailable")
            },
            save: { _, _, _ in makeSaveResult() }
        )
        let store = BookmarkShareStore(
            loadURL: { URL(string: "https://example.com/story")! },
            client: client
        )

        await store.load()

        #expect(store.phase == .ready)
        #expect(store.tagsErrorMessage != nil)
        #expect(store.selectTag(named: "Manual Tag"))
        #expect(await store.save())
    }

    @Test
    func normalizesAndLimitsSelectedTags() {
        let client = BookmarkShareClient(
            preview: { _ in makeBookmarkSharePreview() },
            listTags: { [] },
            save: { _, _, _ in makeSaveResult() }
        )
        let store = BookmarkShareStore(
            loadURL: { URL(string: "https://example.com/story")! },
            client: client
        )

        #expect(store.selectTag(named: "  Design   Systems "))
        #expect(store.selectTag(named: "design systems"))
        #expect(store.selectedTags == ["Design Systems"])
        #expect(store.availableTags.map(\.id) == ["Design Systems"])
        #expect(!store.selectTag(named: String(repeating: "a", count: 33)))

        for index in 1..<BookmarkShareStore.maximumTagCount {
            #expect(store.selectTag(named: "Tag \(index)"))
        }

        #expect(store.selectedTags.count == BookmarkShareStore.maximumTagCount)
        #expect(!store.selectTag(named: "One too many"))
    }

    @Test
    func formatsSaveOutcomesForTheConfirmationState() {
        #expect(BookmarkShareSaveStatus.created.confirmationTitle == "Saved to Zine")
        #expect(BookmarkShareSaveStatus.alreadySaved.confirmationTitle == "Already in your library")
        #expect(BookmarkShareSaveStatus.reactivated.confirmationTitle == "Added back to your library")
    }

    @Test
    func labelsV1ContentTypesAndLengths() {
        let article = makeBookmarkSharePreview()
        #expect(article.contentTypeLabel == "Article")
        #expect(article.lengthLabel == "5 min read")
        #expect(article.creatorLabel == "Example")
        #expect(article.isPodcast == false)

        let video = BookmarkSharePreview(
            url: "https://www.youtube.com/watch?v=1",
            platform: "youtube",
            type: "video",
            title: "A talk",
            durationSeconds: 3_900
        )
        #expect(video.contentTypeLabel == "Video")
        #expect(video.lengthLabel == "1 hr 5 min")
        #expect(video.creatorLabel == nil)
        #expect(video.sourceLabel == "youtube.com")

        #expect(BookmarkSharePreview(url: "https://x.com/a/1", platform: "x", type: "post").contentTypeLabel == "Post")
        #expect(BookmarkSharePreview(url: "https://x.com/a/2", platform: "x", type: "thread").contentTypeLabel == "Thread")
    }

    @Test
    func podcastPreviewClearlyLabelsMissingPublicMetadata() {
        let preview = BookmarkSharePreview(
            url: "https://overcast.fm/+episode",
            platform: "web",
            type: "podcast_episode",
            title: "Podcast episode",
            creator: "Unknown",
            siteName: "Overcast"
        )

        #expect(preview.contentTypeLabel == "Podcast")
        #expect(preview.creatorLabel == "Unknown show")
        #expect(preview.lengthLabel == "Duration unavailable")
        #expect(preview.sourceLabel == "Overcast")
        #expect(preview.isPodcast)
    }

    @Test
    func liveClientSendsTheV1ShareRequests() async throws {
        let recorder = RequestRecorder()
        BookmarkShareURLProtocol.handler = { request in
            await recorder.record(request)
            switch request.url?.path {
            case "/v1/saves/preview":
                return (Self.response(for: request, status: 200), Data(Self.fullPreviewPayload.utf8))
            case "/v1/tags":
                return (Self.response(for: request, status: 200), Data(Self.tagsPayload.utf8))
            default:
                return (Self.response(for: request, status: 201), Data(Self.savePayload(outcome: "created").utf8))
            }
        }
        let client = Self.liveClient(
            sharedText: "I think you might like this book: A Book by An Authorhttps://example.com/story"
        )
        let url = try #require(URL(string: "https://example.com/story"))

        _ = try await client.preview(url)
        _ = try await client.listTags()
        let saved = try await client.save(url, ["Design", "Reading"], "key-1")
        // A retry of the same save sends the same key.
        _ = try await client.save(url, ["Design", "Reading"], "key-1")

        let requests = await recorder.requests
        #expect(requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" } == [
            "POST /v1/saves/preview",
            "GET /v1/tags",
            "POST /v1/saves",
            "POST /v1/saves",
        ])
        #expect(requests.allSatisfy { $0.url?.host == "localhost" && $0.url?.port == 8790 })
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer clerk-token" })
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Accept") == "application/json" })
        #expect(requests[0].value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(requests[0].value(forHTTPHeaderField: "Idempotency-Key") == nil)
        #expect(requests[1].value(forHTTPHeaderField: "Idempotency-Key") == nil)
        #expect(requests[2].value(forHTTPHeaderField: "Idempotency-Key") == "key-1")
        #expect(requests[3].value(forHTTPHeaderField: "Idempotency-Key") == "key-1")

        let bodies = await recorder.bodies
        let previewPayload = try #require(bodies[0].flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(Set(previewPayload.keys) == ["url", "sharedText"])
        #expect(previewPayload["url"] as? String == "https://example.com/story")
        #expect(previewPayload["sharedText"] as? String == "I think you might like this book: A Book by An Authorhttps://example.com/story")
        #expect(bodies[1] == nil)
        let savePayload = try #require(bodies[2].flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(Set(savePayload.keys) == ["url", "tags"])
        #expect(savePayload["url"] as? String == "https://example.com/story")
        #expect(savePayload["tags"] as? [String] == ["Design", "Reading"])
        #expect(saved == BookmarkShareSaveResult(status: .created, itemID: "itm_1", saveID: "sav_1"))
    }

    @Test
    func previewRequestOmitsSharedTextWhenThereIsNone() async throws {
        let recorder = RequestRecorder()
        BookmarkShareURLProtocol.handler = { request in
            await recorder.record(request)
            return (Self.response(for: request, status: 200), Data(Self.nullPreviewPayload.utf8))
        }

        _ = try await Self.liveClient().preview(URL(string: "https://example.com/story")!)

        let body = try #require(await recorder.bodies.first ?? nil)
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(Set(payload.keys) == ["url"])
    }

    @Test
    func decodesAFullPreview() async throws {
        BookmarkShareURLProtocol.handler = { request in
            (Self.response(for: request, status: 200), Data(Self.fullPreviewPayload.utf8))
        }

        let preview = try await Self.liveClient().preview(URL(string: "https://example.com/story?utm=1")!)

        #expect(preview == BookmarkSharePreview(
            url: "https://example.com/story",
            platform: "web",
            type: "article",
            title: "A useful story",
            creator: "Ada Writer",
            creatorImageUrl: "https://img.example/ada.jpg",
            thumbnailUrl: "https://img.example/story.jpg",
            siteName: "Example Weekly",
            description: "A story worth saving.",
            durationSeconds: nil,
            readingTimeMinutes: 7
        ))
        #expect(preview.title == "A useful story")
        #expect(preview.creatorLabel == "Ada Writer")
        #expect(preview.sourceLabel == "Example Weekly")
        #expect(preview.contentTypeLabel == "Article")
        #expect(preview.lengthLabel == "7 min read")
        #expect(preview.thumbnailURL?.absoluteString == "https://img.example/story.jpg")
    }

    @Test
    func decodesAPreviewWithOnlyRequiredFields() async throws {
        BookmarkShareURLProtocol.handler = { request in
            (Self.response(for: request, status: 200), Data(Self.nullPreviewPayload.utf8))
        }

        let preview = try await Self.liveClient().preview(URL(string: "https://www.example.com/thin")!)

        #expect(preview.url == "https://www.example.com/thin")
        #expect(preview.rawTitle == nil)
        #expect(preview.creator == nil)
        #expect(preview.thumbnailURL == nil)
        #expect(preview.title == "example.com")
        #expect(preview.sourceLabel == "example.com")
        #expect(preview.creatorLabel == nil)
        #expect(preview.lengthLabel == nil)
        #expect(preview.contentTypeLabel == "Article")
    }

    @Test
    func mapsEachSaveOutcomeToItsConfirmationTitle() async throws {
        let expected: [(String, Int, BookmarkShareSaveStatus, String)] = [
            ("created", 201, .created, "Saved to Zine"),
            ("already_saved", 200, .alreadySaved, "Already in your library"),
            ("reactivated", 200, .reactivated, "Added back to your library"),
        ]

        for (outcome, status, saveStatus, title) in expected {
            BookmarkShareURLProtocol.handler = { request in
                (Self.response(for: request, status: status), Data(Self.savePayload(outcome: outcome).utf8))
            }
            let result = try await Self.liveClient().save(URL(string: "https://example.com/story")!, [], "key")
            #expect(result.status == saveStatus)
            #expect(result.status.confirmationTitle == title)
        }
    }

    @Test
    func decodesTags() async throws {
        BookmarkShareURLProtocol.handler = { request in
            (Self.response(for: request, status: 200), Data(Self.tagsPayload.utf8))
        }

        let tags = try await Self.liveClient().listTags()

        #expect(tags == [BookmarkShareTag(name: "design", count: 12), BookmarkShareTag(name: "reading", count: 3)])
        #expect(tags.map(\.id) == ["design", "reading"])
    }

    @Test
    func mapsV1ErrorsToShareErrors() async throws {
        let cases: [(Int, BookmarkShareError)] = [
            (401, .signedOut),
            (403, .signedOut),
            (422, .unsupportedURL),
            (500, .server(status: 500, message: "The preview service is down.")),
            (409, .server(status: 409, message: "The preview service is down.")),
        ]

        for (status, expected) in cases {
            BookmarkShareURLProtocol.handler = { request in
                let envelope = #"{"error":{"code":"upstream_failed","message":"The preview service is down."}}"#
                return (Self.response(for: request, status: status), Data(envelope.utf8))
            }
            await #expect(throws: expected) {
                _ = try await Self.liveClient().preview(URL(string: "https://example.com/story")!)
            }
        }

        BookmarkShareURLProtocol.handler = { request in
            (Self.response(for: request, status: 502), Data("<html>Bad gateway</html>".utf8))
        }
        await #expect(throws: BookmarkShareError.server(
            status: 502,
            message: HTTPURLResponse.localizedString(forStatusCode: 502)
        )) {
            _ = try await Self.liveClient().listTags()
        }
    }

    @Test
    func localTokenAppliesOnlyToLoopbackHTTP() throws {
        let local = try #require(URL(string: "http://localhost:8790"))
        #expect(NextAPILocalToken.resolve(" local-token ", for: local) == "local-token")
        #expect(NextAPILocalToken.resolve("local-token", for: URL(string: "http://127.0.0.1:8790")!) == "local-token")
        #expect(NextAPILocalToken.resolve("", for: local) == nil)
        #expect(NextAPILocalToken.resolve(nil, for: local) == nil)
        #expect(NextAPILocalToken.resolve("local-token", for: URL(string: "https://localhost:8790")!) == nil)
        #expect(NextAPILocalToken.resolve("local-token", for: URL(string: "https://api-next.myzine.app")!) == nil)
        #expect(NextAPILocalToken.resolve("local-token", for: URL(string: "http://100.64.0.1:8790")!) == nil)
    }

    // MARK: - Live-client stubs

    private static func liveClient(sharedText: String? = nil) -> BookmarkShareClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BookmarkShareURLProtocol.self]
        return BookmarkShareClient.live(
            baseURL: URL(string: "http://localhost:8790")!,
            session: URLSession(configuration: configuration),
            tokenProvider: { "clerk-token" },
            sharedTextProvider: { sharedText }
        )
    }

    nonisolated private static func response(for request: URLRequest, status: Int) -> HTTPURLResponse {
        HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
    }

    nonisolated private static let fullPreviewPayload = """
        {
          "preview": {
            "url": "https://example.com/story",
            "platform": "web",
            "type": "article",
            "title": "A useful story",
            "creator": "Ada Writer",
            "creatorImageUrl": "https://img.example/ada.jpg",
            "thumbnailUrl": "https://img.example/story.jpg",
            "siteName": "Example Weekly",
            "description": "A story worth saving.",
            "durationSeconds": null,
            "readingTimeMinutes": 7
          },
          "existing": { "itemId": "itm_1", "status": "saved", "archived": false }
        }
        """

    nonisolated private static let nullPreviewPayload = """
        {
          "preview": {
            "url": "https://www.example.com/thin",
            "platform": "web",
            "type": "article",
            "title": null,
            "creator": null,
            "creatorImageUrl": null,
            "thumbnailUrl": null,
            "siteName": null,
            "description": null,
            "durationSeconds": null,
            "readingTimeMinutes": null
          },
          "existing": null
        }
        """

    nonisolated private static let tagsPayload =
        #"{"tags":[{"name":"design","count":12},{"name":"reading","count":3}]}"#

    nonisolated private static func savePayload(outcome: String) -> String {
        """
        {
          "item": { "id": "itm_1", "contentId": "cnt_1", "status": "saved", "archived": false, "url": "https://example.com/story" },
          "save": { "id": "sav_1", "outcome": "\(outcome)" },
          "enrichment": { "status": "queued" }
        }
        """
    }
}

private func makeBookmarkSharePreview() -> BookmarkSharePreview {
    BookmarkSharePreview(
        url: "https://example.com/story",
        platform: "web",
        type: "article",
        title: "A useful story",
        creator: "Example",
        siteName: "Example",
        description: "A story worth saving.",
        readingTimeMinutes: 5
    )
}

private func makeSaveResult(status: BookmarkShareSaveStatus = .created) -> BookmarkShareSaveResult {
    BookmarkShareSaveResult(status: status, itemID: "itm_1", saveID: "sav_1")
}

private actor RequestRecorder {
    private(set) var requests: [URLRequest] = []
    private(set) var bodies: [Data?] = []

    func record(_ request: URLRequest) {
        requests.append(request)
        bodies.append(Self.bodyData(from: request))
    }

    private static func bodyData(from request: URLRequest) -> Data? {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else { return nil }

        stream.open()
        defer { stream.close() }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1_024)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

private actor SaveRecorder {
    struct Attempt: Equatable {
        let tags: [String]
        let key: String
    }

    private(set) var attempts: [Attempt] = []

    func record(tags: [String], key: String) {
        attempts.append(Attempt(tags: tags, key: key))
    }
}

private final class BookmarkShareURLProtocol: URLProtocol, @unchecked Sendable {
    static var handler: (@Sendable (URLRequest) async throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Task {
            do {
                guard let handler = Self.handler else {
                    throw BookmarkShareError.invalidResponse
                }
                let (response, data) = try await handler(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }

    override func stopLoading() {}
}

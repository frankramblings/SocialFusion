import XCTest
@testable import SocialFusion

/// Coverage for FetchQuotePostView's failure classifier. The view itself owns
/// the `static func classify(error:) -> QuotePostUnavailableView.Reason`
/// method (rather than living in a separate `QuoteFailureClassifier` type) —
/// these tests pin the classifier's behavior so refactors that touch the
/// failure-routing logic don't silently lose categories.
final class QuotePostFallbackTests: XCTestCase {

    // MARK: - Network errors

    func testNotConnectedToInternetMapsToNetwork() {
        let error = URLError(.notConnectedToInternet)
        XCTAssertEqual(FetchQuotePostView.classify(error: error), .network)
    }

    func testTimeoutMapsToNetwork() {
        let error = URLError(.timedOut)
        XCTAssertEqual(FetchQuotePostView.classify(error: error), .network)
    }

    func testConnectionLostMapsToNetwork() {
        let error = URLError(.networkConnectionLost)
        XCTAssertEqual(FetchQuotePostView.classify(error: error), .network)
    }

    func testDNSFailureMapsToNetwork() {
        let error = URLError(.dnsLookupFailed)
        XCTAssertEqual(FetchQuotePostView.classify(error: error), .network)
    }

    // MARK: - Deleted

    func testHTTP404CodeMapsToDeleted() {
        let error = NSError(
            domain: "FetchQuotePostView",
            code: 404,
            userInfo: [NSLocalizedDescriptionKey: "Not Found"]
        )
        XCTAssertEqual(FetchQuotePostView.classify(error: error), .deleted)
    }

    func testHTTP410CodeMapsToDeleted() {
        let error = NSError(
            domain: "FetchQuotePostView",
            code: 410,
            userInfo: [NSLocalizedDescriptionKey: "Gone"]
        )
        XCTAssertEqual(FetchQuotePostView.classify(error: error), .deleted)
    }

    func testNotFoundInLocalizedDescriptionMapsToDeleted() {
        let error = NSError(
            domain: "FetchQuotePostView",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Post not found (404)"]
        )
        XCTAssertEqual(FetchQuotePostView.classify(error: error), .deleted)
    }

    // MARK: - Blocked / unauthorized

    func testHTTP403CodeMapsToBlocked() {
        let error = NSError(
            domain: "FetchQuotePostView",
            code: 403,
            userInfo: [NSLocalizedDescriptionKey: "Forbidden"]
        )
        XCTAssertEqual(FetchQuotePostView.classify(error: error), .blocked)
    }

    func testHTTP401CodeMapsToBlocked() {
        let error = NSError(
            domain: "FetchQuotePostView",
            code: 401,
            userInfo: [NSLocalizedDescriptionKey: "Unauthorized"]
        )
        XCTAssertEqual(FetchQuotePostView.classify(error: error), .blocked)
    }

    func testForbiddenStringInDescriptionMapsToBlocked() {
        let error = NSError(
            domain: "FetchQuotePostView",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Forbidden: account is private"]
        )
        XCTAssertEqual(FetchQuotePostView.classify(error: error), .blocked)
    }

    // MARK: - Malformed

    func testCocoaJSONErrorMapsToMalformed() {
        // NSCocoaErrorDomain 3840 = NSPropertyListReadCorruptError / JSON parse error
        let error = NSError(
            domain: NSCocoaErrorDomain,
            code: 3840,
            userInfo: [NSLocalizedDescriptionKey: "JSON parse failure"]
        )
        XCTAssertEqual(FetchQuotePostView.classify(error: error), .malformed)
    }

    func testDecodingErrorMapsToMalformed() {
        // Synthesize a DecodingError via a minimal failure path.
        struct Sample: Decodable { let x: Int }
        let badJSON = Data("{}".utf8)
        do {
            _ = try JSONDecoder().decode(Sample.self, from: badJSON)
            XCTFail("Expected decode to throw")
        } catch {
            XCTAssertEqual(FetchQuotePostView.classify(error: error), .malformed)
        }
    }

    // MARK: - Unknown / nil

    func testNilErrorMapsToUnknown() {
        XCTAssertEqual(FetchQuotePostView.classify(error: nil), .unknown)
    }

    func testUnrecognizedErrorMapsToUnknown() {
        struct Mystery: Error {}
        XCTAssertEqual(FetchQuotePostView.classify(error: Mystery()), .unknown)
    }

    // MARK: - Quotes that arrive with the post

    /// A status with a native quote, as a Mastodon 4.7 server sends it
    /// (names and text replaced).
    private static let mastodonQuoteStatusJSON = #"""
{"id":"117775207965755079","created_at":"2026-12-12T20:24:11.000Z","in_reply_to_id":null,"in_reply_to_account_id":null,"sensitive":false,"spoiler_text":"","visibility":"public","language":"en","uri":"https://example.social/@quoter/117775207965755079","url":"https://example.social/@quoter/117775207965755079","replies_count":1,"reblogs_count":0,"favourites_count":0,"quotes_count":0,"edited_at":null,"content":"<p class=\"quote-inline\">RE: <a href=\"https://example.social/@quoted/117775204880606167\">https://example.social/@quoted/117775204880606167</a></p><p>Quoting this.</p>","reblog":null,"account":{"id":"116222310011665021","username":"quoter","acct":"quoter","display_name":"quoter","locked":false,"bot":false,"discoverable":true,"indexable":true,"group":false,"created_at":"2025-12-08T00:00:00.000Z","note":"","url":"https://example.social/@quoter","uri":"https://example.social/@quoter","avatar":"https://example.social/a.png","avatar_static":"https://example.social/a.png","avatar_description":"","header":"https://example.social/a.png","header_static":"https://example.social/a.png","header_description":"","followers_count":335,"following_count":286,"statuses_count":10236,"last_status_at":"2026-12-12","hide_collections":false,"show_media":true,"show_media_replies":true,"show_featured":true,"feature_approval":{"automatic":["public"],"manual":[],"current_user":"denied"},"emojis":[],"fields":[],"roles":[]},"media_attachments":[],"mentions":[],"tags":[],"emojis":[],"tagged_collections":[],"quote":{"state":"accepted","quoted_status":{"id":"117775204880606167","created_at":"2026-12-12T20:23:28.000Z","in_reply_to_id":"117775156456644763","in_reply_to_account_id":"116222310011665021","sensitive":false,"spoiler_text":"","visibility":"public","language":"en","uri":"https://example.social/@quoted/117775204880606167","url":"https://example.social/@quoted/117775204880606167","replies_count":0,"reblogs_count":0,"favourites_count":0,"quotes_count":1,"edited_at":null,"content":"<p>The quoted words.</p>","reblog":null,"account":{"id":"115589596671638601","username":"quoted","acct":"quoted","display_name":"quoted","locked":false,"bot":false,"discoverable":false,"indexable":false,"group":false,"created_at":"2025-07-18T00:00:00.000Z","note":"","url":"https://example.social/@quoted","uri":"https://example.social/@quoted","avatar":"https://example.social/a.png","avatar_static":"https://example.social/a.png","avatar_description":"","header":"https://example.social/a.png","header_static":"https://example.social/a.png","header_description":"","followers_count":329,"following_count":208,"statuses_count":3171,"last_status_at":"2026-12-12","hide_collections":false,"show_media":true,"show_media_replies":true,"show_featured":true,"feature_approval":{"automatic":["disabled"],"manual":[],"current_user":"denied"},"emojis":[],"fields":[],"roles":[]},"media_attachments":[],"mentions":[],"tags":[],"emojis":[],"tagged_collections":[],"quote":null,"card":null,"poll":null,"quote_approval":{"automatic":["public"],"manual":[],"current_user":"denied"}}},"card":null,"poll":null,"quote_approval":{"automatic":["public"],"manual":[],"current_user":"denied"}}
"""#

    func testMastodonNativeQuoteIsConvertedWithThePost() throws {
        let status = try JSONDecoder().decode(
            MastodonStatus.self, from: Data(Self.mastodonQuoteStatusJSON.utf8))
        XCTAssertNotNil(status.quote?.quotedStatus)

        let post = MastodonService().convertMastodonStatusToPost(status)

        XCTAssertEqual(post.quotedPost?.authorUsername, "quoted")
        XCTAssertTrue(post.quotedPost?.content.contains("The quoted words.") ?? false)
        XCTAssertFalse(post.content.contains("RE:"), "the inline RE: line is hidden when the quote is shown")
        XCTAssertTrue(post.content.contains("Quoting this."))
    }

    func testMastodonQuoteOfUnexpectedShapeDoesNotBreakTheStatus() throws {
        let broken = Self.mastodonQuoteStatusJSON.replacingOccurrences(
            of: "\"quoted_status\":{", with: "\"quoted_status\":7,\"was\":{")
        XCTAssertNotEqual(broken, Self.mastodonQuoteStatusJSON)
        let status = try JSONDecoder().decode(MastodonStatus.self, from: Data(broken.utf8))
        XCTAssertNil(status.quote?.quotedStatus)
        XCTAssertEqual(status.account.acct, "quoter")
    }

    func testBlueskyQuotedPostMediaAndLinkCardAreReadFromEmbeds() {
        let viewRecord: [String: Any] = [
            "uri": "at://did:plc:x/app.bsky.feed.post/abc",
            "embeds": [
                [
                    "$type": "app.bsky.embed.images#view",
                    "images": [
                        [
                            "fullsize": "https://cdn.example/full.jpg",
                            "thumb": "https://cdn.example/thumb.jpg",
                            "alt": "A photo",
                            "aspectRatio": ["width": 1200, "height": 800],
                        ]
                    ],
                ],
                [
                    "$type": "app.bsky.embed.external#view",
                    "external": [
                        "uri": "https://www.youtube.com/watch?v=4wrNFDxCRzU",
                        "title": "don mclean - vincent",
                        "description": "",
                        "thumb": "https://cdn.example/yt.jpg",
                    ],
                ],
            ],
        ]

        let content = BlueskyService.quotedEmbedContent(from: viewRecord)

        XCTAssertEqual(content.attachments.count, 1)
        XCTAssertEqual(content.attachments.first?.url, "https://cdn.example/full.jpg")
        XCTAssertEqual(content.attachments.first?.width, 1200)
        XCTAssertEqual(content.attachments.first?.height, 800)
        XCTAssertEqual(content.linkURL?.absoluteString, "https://www.youtube.com/watch?v=4wrNFDxCRzU")
        XCTAssertEqual(content.linkTitle, "don mclean - vincent")
    }

    func testBlueskyQuoteWithQuotersOwnMediaIsFound() {
        let quoted: [String: Any] = ["uri": "at://did:plc:x/app.bsky.feed.post/abc"]
        let plain: [String: Any] = ["$type": "app.bsky.embed.record#view", "record": quoted]
        let withMedia: [String: Any] = [
            "$type": "app.bsky.embed.recordWithMedia#view",
            "record": ["record": quoted],
        ]
        let images: [String: Any] = ["$type": "app.bsky.embed.images#view", "images": []]

        XCTAssertEqual(BlueskyService.quotedViewRecord(in: plain)?["uri"] as? String, quoted["uri"] as? String)
        XCTAssertEqual(BlueskyService.quotedViewRecord(in: withMedia)?["uri"] as? String, quoted["uri"] as? String)
        XCTAssertNil(BlueskyService.quotedViewRecord(in: images))
    }
}

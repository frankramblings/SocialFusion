import NaturalLanguage
import Translation
import Foundation
import SwiftUI
import UIKit  // Required for NSAttributedString
import WebKit

// MARK: - Environment Keys

private struct PreventNestedQuotesKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

extension EnvironmentValues {
    var preventNestedQuotes: Bool {
        get { self[PreventNestedQuotesKey.self] }
        set { self[PreventNestedQuotesKey.self] = newValue }
    }
}

// Use the shared HTMLString and EmojiTextApp from Utilities/HTMLString.swift

// Add extension to String for repairedUTF8 (can be removed since we're not using it)
// extension String {
//     var repairedUTF8: String {
//         return self
//     }
// }

extension Post {
    /// Extract first URL from post content
    public var firstURL: URL? {
        let htmlString = HTMLString(raw: content)
        return htmlString.extractFirstURL
    }

    /// Extract plain text from HTML content for Mastodon posts
    public var plainTextContent: String {
        if platform == .mastodon {
            let htmlString = HTMLString(raw: content)
            return htmlString.plainText
        }
        return content
    }

    /// Creates an AttributedString with links for URLs and hashtags
    fileprivate func createTextWithLinks(from text: String) -> AttributedString {
        var attributedString = AttributedString(text)

        // Apply default styling that's guaranteed to be visible
        attributedString.font = .system(.body, design: .default)
        attributedString.foregroundColor = .primary

        // Add link detection for URLs
        if let detector = try? NSDataDetector(
            types: NSTextCheckingResult.CheckingType.link.rawValue)
        {
            let nsString = text as NSString
            let matches = detector.matches(
                in: text, options: [],
                range: NSRange(location: 0, length: nsString.length))

            for match in matches {
                if let url = match.url {
                    // Extract the URL text
                    let urlText = nsString.substring(with: match.range)

                    // Find this text in our AttributedString and make it a link
                    if let range = attributedString.range(of: urlText) {
                        attributedString[range].link = url
                        attributedString[range].foregroundColor = .accentColor
                    }
                }
            }
        }

        // Add hashtag detection
        let hashtagPattern = "#[\\w]+"
        if let regex = try? NSRegularExpression(pattern: hashtagPattern, options: []) {
            let nsString = text as NSString
            let matches = regex.matches(
                in: text, options: [],
                range: NSRange(location: 0, length: nsString.length))

            for match in matches {
                // Extract the hashtag
                let hashtag = nsString.substring(with: match.range)
                let tagName = String(hashtag.dropFirst())  // Remove # symbol

                // Create a URL for the hashtag
                if let tagURL = URL(string: "socialfusion://tag/\(tagName)") {
                    // Find this hashtag in our AttributedString
                    if let range = attributedString.range(of: hashtag) {
                        attributedString[range].link = tagURL
                        attributedString[range].foregroundColor = .accentColor
                    }
                }
            }
        }

        // Add mention detection for Mastodon
        let mentionPattern = "@[\\w.]+"
        if let regex = try? NSRegularExpression(pattern: mentionPattern, options: []) {
            let nsString = text as NSString
            let matches = regex.matches(
                in: text, options: [],
                range: NSRange(location: 0, length: nsString.length))

            for match in matches {
                // Extract the mention
                let mention = nsString.substring(with: match.range)
                let username = String(mention.dropFirst())  // Remove @ symbol

                // Create a URL for the mention
                if let mentionURL = URL(string: "socialfusion://user/\(username)") {
                    // Find this mention in our AttributedString
                    if let range = attributedString.range(of: mention) {
                        attributedString[range].link = mentionURL
                        attributedString[range].foregroundColor = .accentColor
                    }
                }
            }
        }

        return attributedString
    }

    /// Renders post content, handling Mastodon HTML & custom emoji.
    @ViewBuilder
    public func contentView(
        lineLimit: Int? = nil,
        showLinkPreview: Bool = true,
        font: Font = .body,
        onQuotePostTap: ((Post) -> Void)? = nil,
        allowTruncation: Bool = true
    ) -> some View {
        TranslatablePostContent(
            postID: id,
            plainText: platform == .mastodon ? HTMLString(raw: content).plainText : content,
            linkify: { self.createTextWithLinks(from: $0) },
            original: contentBody(
                lineLimit: lineLimit, showLinkPreview: showLinkPreview, font: font,
                onQuotePostTap: onQuotePostTap, allowTruncation: allowTruncation)
        )
    }

    @ViewBuilder
    fileprivate func contentBody(
        lineLimit: Int?, showLinkPreview: Bool, font: Font,
        onQuotePostTap: ((Post) -> Void)?, allowTruncation: Bool
    ) -> some View {
        ExpandableTextView(
            content: content,
            platform: platform,
            customEmoji: customEmoji,
            mentions: mentions,
            tags: tags,
            font: font,
            lineLimit: lineLimit,
            showLinkPreview: showLinkPreview,
            onQuotePostTap: onQuotePostTap,
            allowTruncation: allowTruncation,
            createTextWithLinksCallback: { self.createTextWithLinks(from: $0) },
            post: self
        )
    }

    // MARK: - Private Views

    @ViewBuilder
    fileprivate var regularLinkPreviewsOnly: some View {
        // CRITICAL: When media attachments are present, prioritize media and suppress link preview cards
        // This matches Mastodon/Ivory/Ice Cubes behavior where media takes visual priority
        // Links remain tappable in the text content, but don't get rich preview cards
        if attachments.isEmpty {
            let plainText = platform == .mastodon ? HTMLString(raw: content).plainText : content
            // For Mastodon, also extract URLs from HTML href attributes
            let rawHTML: String? = platform == .mastodon ? content : nil
            let allLinks: [URL] = {
                var links = URLService.shared.extractLinks(from: plainText)
                if let html = rawHTML {
                    let htmlLinks = URLService.shared.extractURLsFromHTML(html)
                    for link in htmlLinks where !links.contains(link) {
                        links.append(link)
                    }
                }
                return links
            }()

            // Prioritize primaryLinkURL if available (from official embeds/cards)
            let primaryLink = primaryLinkURL
            // Filter out ALL social media post URLs - they should appear as quote posts, not link previews
            let socialMediaLinks = allLinks.filter { URLService.shared.isSocialMediaPostURL($0) }
            let youtubeLinks = allLinks.filter { URLService.shared.isYouTubeURL($0) }
            let regularLinks = allLinks.filter {
                !URLService.shared.isSocialMediaPostURL($0) && !URLService.shared.isYouTubeURL($0)
            }
            // A card that points at YouTube counts too: the text may carry
            // only a shortened form of the link.
            let firstYouTubeLink =
                youtubeLinks.first
                ?? primaryLink.flatMap { URLService.shared.isYouTubeURL($0) ? $0 : nil }

            // Calculate which link to preview
            let finalPreviewLink: URL? = {
                // NEVER render a social media post (fediverse/Bluesky) as a regular link preview
                // These should always appear as quote posts via quotePostViews
                if let primary = primaryLink,
                    !URLService.shared.isSocialMediaPostURL(primary),
                    !URLService.shared.isYouTubeURL(primary)
                {
                    return primary
                }
                let excludedLinks = [socialMediaLinks.first, firstYouTubeLink].compactMap { $0 }
                return regularLinks.first { !excludedLinks.contains($0) }
            }()

            // Show first YouTube video as inline player
            if let firstYouTubeLink = firstYouTubeLink,
                let videoID = URLService.shared.extractYouTubeVideoID(from: firstYouTubeLink)
            {
                YouTubeVideoPreview(
                    url: firstYouTubeLink, videoID: videoID, idealHeight: 200, fullScreenHeight: 500
                )
                .padding(.vertical, 12)
            }

            // Limit to ONE preview total (excluding YouTube which is handled as a player)
            // This mirrors Ivory/Bluesky behavior of showing one primary rich card
            if let finalPreview = finalPreviewLink {
                StabilizedLinkPreview(
                    url: finalPreview,
                    title: finalPreview == primaryLinkURL ? primaryLinkTitle : nil,
                    description: finalPreview == primaryLinkURL ? primaryLinkDescription : nil,
                    thumbnailURL: finalPreview == primaryLinkURL ? primaryLinkThumbnailURL : nil,
                    idealHeight: 200
                )
                .padding(.vertical, 12)
            }
        }
    }

    @ViewBuilder
    fileprivate func quotePostViews(
        onQuotePostTap: ((Post) -> Void)? = nil, preventNestedQuotes: Bool = false
    ) -> some View {
        if preventNestedQuotes {
            EmptyView()
        } else if let quotedPost = quotedPost {
            // The quote came with the post, so draw it as is. Re-fetching it
            // and swapping the result in changed the row's height after it
            // was on screen.
            QuotedPostView(post: quotedPost) {
                if let onQuotePostTap = onQuotePostTap {
                    onQuotePostTap(quotedPost)
                }
            }
            .padding(.top, 8)
        } else if let quotedPostURL = self.quotedPostURL {
            FetchQuotePostView(
                url: quotedPostURL,
                onQuotePostTap: onQuotePostTap
            )
            .padding(.top, 8)
        } else {
            // Use the enhanced quote extraction that prioritizes RE: prefix convention
            // This handles Mastodon's "RE: [url]" quote format as well as inline post URLs
            // Wrap in a computed closure to ensure safe evaluation
            let firstSocialLink: URL? = {
                let plainText = platform == .mastodon ? HTMLString(raw: content).plainText : content
                // For Mastodon, also pass the raw HTML to extract URLs from href attributes
                let rawHTML: String? = platform == .mastodon ? content : nil

                // Skip empty content
                guard !plainText.isEmpty else { return nil }

                // Extract quote URLs (includes RE: prefix detection and HTML href extraction)
                let quoteURLs = URLService.shared.extractQuotePostURLs(from: plainText, rawHTML: rawHTML)

                // Build candidate list
                var candidateLinks = quoteURLs
                if let primary = primaryLinkURL, URLService.shared.isSocialMediaPostURL(primary) {
                    if !candidateLinks.contains(primary) {
                        candidateLinks.insert(primary, at: 0)
                    }
                }

                // Find first non-self link
                return candidateLinks.first(where: { $0.absoluteString != self.originalURL })
            }()

            if let firstSocialLink = firstSocialLink {
                FetchQuotePostView(
                    url: firstSocialLink,
                    onQuotePostTap: onQuotePostTap
                )
                .padding(.top, 8)
            }
        }
    }

    @ViewBuilder
    private var linkAndQuotePostViews: some View {
        // This method is now deprecated in favor of the separated approach above
        EmptyView()
    }
}

// Protocol for Bluesky official quote detection
private protocol BlueskyQuotedPostProvider {
    var quotedPostURL: URL? { get }
}

// MARK: - Bluesky Quoted Post Provider Implementation
extension Post: BlueskyQuotedPostProvider {
    var quotedPostURL: URL? {
        guard platform == .bluesky,
            let uri = quotedPostUri,
            let handle = quotedPostAuthorHandle
        else {
            // REMOVED: Debug print statements that were causing AttributeGraph cycles
            // during view rendering when checking for quote data
            return nil
        }

        let postId = uri.split(separator: "/").last ?? ""
        let urlString = "https://bsky.app/profile/\(handle)/post/\(postId)"
        // REMOVED: Debug print statement that was causing AttributeGraph cycles
        return URL(string: urlString)
    }
}

// MARK: - YouTube Video Preview Component

/// A component that displays YouTube videos as playable inline previews with enhanced UX
struct YouTubeVideoPreview: View {
    let url: URL
    let videoID: String
    let idealHeight: CGFloat
    let fullScreenHeight: CGFloat

    @State private var thumbnailURL: URL?
    @State private var videoTitle: String?
    @State private var channelName: String?
    @State private var duration: String?
    @State private var viewCount: String?
    @State private var isLoadingMetadata = true
    @State private var thumbnailLoadFailed = false
    @Environment(\.colorScheme) private var colorScheme

    init(url: URL, videoID: String, idealHeight: CGFloat = 220, fullScreenHeight: CGFloat = 320) {
        self.url = url
        self.videoID = videoID
        self.idealHeight = idealHeight
        self.fullScreenHeight = fullScreenHeight
    }

    var body: some View {
        enhancedThumbnailView
            .frame(height: idealHeight)
            .cornerRadius(12)
            .contextMenu {
                Button(action: shareVideo) {
                    Label("Share Video", systemImage: "square.and.arrow.up")
                }

                Button(action: copyVideoLink) {
                    Label("Copy Link", systemImage: "doc.on.doc")
                }
            }
            .onTapGesture {
                openInYouTube()
            }
            .onAppear {
                loadVideoData()
            }
    }

    // MARK: - Enhanced Views

    private var enhancedThumbnailView: some View {
        ZStack {
            // Background thumbnail
            Group {
                if let thumbnailURL = thumbnailURL, !thumbnailLoadFailed {
                    AsyncImage(url: thumbnailURL) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        case .failure(let error):
                            fallbackThumbnail
                                .onAppear {
                                    thumbnailLoadFailed = true
                                    #if DEBUG
                                    print(
                                        "[YouTube] AsyncImage failed for \(videoID): \(error.localizedDescription)"
                                    )
                                    #endif
                                }
                        case .empty:
                            loadingThumbnail
                        @unknown default:
                            fallbackThumbnail
                                .onAppear {
                                    #if DEBUG
                                    print("[YouTube] Unknown AsyncImage state for \(videoID)")
                                    #endif
                                }
                        }
                    }
                } else if thumbnailURL == nil {
                    // Still testing thumbnail URLs
                    loadingThumbnail
                        .onAppear {
                            #if DEBUG
                            print("[YouTube] Testing thumbnail qualities for \(videoID)...")
                            #endif
                        }
                } else {
                    // All thumbnail qualities failed or thumbnailLoadFailed is true
                    fallbackThumbnail
                        .onAppear {
                            #if DEBUG
                            print("[YouTube] Using fallback thumbnail for \(videoID)")
                            #endif
                        }
                }
            }
            .clipped()

            // Enhanced gradient overlay for better text readability across more area
            LinearGradient(
                colors: [
                    Color.black.opacity(0.0),
                    Color.black.opacity(0.1),
                    Color.black.opacity(0.4),
                    Color.black.opacity(0.7),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // Content overlay
            VStack {
                Spacer()

                // Video info overlay with improved text layout
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        // YouTube logo with external link indicator
                        Image(systemName: "play.rectangle.fill")
                            .foregroundColor(.red)
                            .font(.caption)

                        Text("YouTube")
                            .font(.caption2)
                            .fontWeight(.medium)
                            .foregroundColor(.white)
                            .shadow(color: .black.opacity(0.6), radius: 1, x: 0, y: 0.5)

                        // External link indicator
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundColor(.white.opacity(0.8))
                            .shadow(color: .black.opacity(0.6), radius: 1, x: 0, y: 0.5)

                        Spacer()

                        // Duration badge
                        if let duration = duration {
                            Text(duration)
                                .font(.caption2)
                                .fontWeight(.medium)
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.7))
                                .cornerRadius(4)
                        }
                    }

                    // Video title with improved spacing and constraints
                    if let title = videoTitle {
                        Text(title)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundColor(.white)
                            .lineLimit(3)  // Increased from 2 to 3 lines
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)  // Allow text to expand vertically
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .shadow(color: .black.opacity(0.8), radius: 2, x: 0, y: 1)  // Text shadow for better readability
                    } else if isLoadingMetadata {
                        HStack {
                            ProgressView()
                                .scaleEffect(0.7)
                                .tint(.white)
                            Text("Loading video info...")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.8))
                        }
                    }

                    // Channel and view count
                    HStack {
                        if let channelName = channelName {
                            Text(channelName)
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.9))
                                .lineLimit(1)
                                .shadow(color: .black.opacity(0.6), radius: 1, x: 0, y: 0.5)
                        }

                        if let viewCount = viewCount {
                            Text("•")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.7))
                                .shadow(color: .black.opacity(0.6), radius: 1, x: 0, y: 0.5)

                            Text(viewCount)
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.9))
                                .lineLimit(1)
                                .shadow(color: .black.opacity(0.6), radius: 1, x: 0, y: 0.5)
                        }
                    }
                }
                .padding(.horizontal, 16)  // Increased from 12 to 16 for better margins
                .padding(.vertical, 16)  // Increased vertical padding and made it symmetric
                .background(
                    // Dedicated text area gradient for maximum readability
                    LinearGradient(
                        colors: [
                            Color.black.opacity(0.1),
                            Color.black.opacity(0.6),
                            Color.black.opacity(0.9),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }

            // Play button overlay - opens in YouTube app
            Button(action: openInYouTube) {
                ZStack {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .frame(width: 60, height: 60)

                    Image(systemName: "play.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(.primary)
                        .offset(x: 2)  // Slight offset to center the play icon visually
                }
            }
        }
        .background(Color(.systemGray5))
    }

    private var loadingThumbnail: some View {
        ZStack {
            Rectangle()
                .fill(Color(.systemGray5))

            VStack(spacing: 8) {
                ProgressView()
                    .scaleEffect(1.2)

                Text("Loading video...")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var fallbackThumbnail: some View {
        ZStack {
            // YouTube-themed gradient background
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color.red.opacity(0.8),
                            Color.red.opacity(0.6),
                            Color.red.opacity(0.4),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            VStack(spacing: 12) {
                // YouTube play button design
                ZStack {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 60, height: 60)

                    Image(systemName: "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.red)
                        .offset(x: 2)  // Slight offset for visual centering
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("YouTube Video")
                        .font(.headline)
                        .fontWeight(.semibold)
                        .foregroundColor(.white)

                    if let title = videoTitle {
                        Text(title)
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.9))
                            .lineLimit(3)  // Increased from 2 to 3 lines for consistency
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)  // Allow text to expand vertically
                            .padding(.horizontal, 20)  // Slightly more padding for better readability
                    }

                    if let channelName = channelName {
                        Text(channelName)
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.8))
                            .padding(.top, 2)
                    }
                }
            }
        }
    }

    // MARK: - Enhanced Functions

    private func loadVideoData() {
        // Load thumbnail with cascading fallback quality system
        loadThumbnailWithFallback()

        // Load enhanced video metadata
        loadEnhancedVideoMetadata()
    }

    private func loadThumbnailWithFallback() {
        // Try multiple thumbnail qualities in order of preference
        let qualities: [YouTubeThumbnailQuality] = [.high, .medium, .standard, .default]

        func tryNextQuality(_ index: Int = 0) {
            guard index < qualities.count else {
                // All qualities failed, use fallback
                #if DEBUG
                print("[YouTube] All thumbnail qualities failed for video: \(videoID)")
                #endif
                return
            }

            let quality = qualities[index]
            guard
                let testURL = URLService.shared.getYouTubeThumbnailURL(
                    videoID: videoID, quality: quality)
            else {
                tryNextQuality(index + 1)
                return
            }

            // Test if this thumbnail URL actually exists
            var request = URLRequest(url: testURL)
            request.httpMethod = "HEAD"  // Only check headers, don't download image data
            request.timeoutInterval = 5.0

            URLSession.shared.dataTask(with: request) { _, response, error in
                DispatchQueue.main.async {
                    if let httpResponse = response as? HTTPURLResponse,
                        httpResponse.statusCode == 200
                    {
                        // This quality works, use it
                        self.thumbnailURL = testURL
                        #if DEBUG
                        print(
                            "[YouTube] Using \(quality) quality thumbnail for video: \(self.videoID)"
                        )
                        #endif
                    } else {
                        // This quality failed, try next one
                        #if DEBUG
                        print(
                            "[YouTube] \(quality) quality failed for video: \(self.videoID), trying next..."
                        )
                        #endif
                        tryNextQuality(index + 1)
                    }
                }
            }.resume()
        }

        // Start the fallback process
        tryNextQuality()
    }

    private func loadEnhancedVideoMetadata() {
        // Use YouTube oEmbed API to get comprehensive video info
        let oEmbedURL = "https://www.youtube.com/oembed?url=\(url.absoluteString)&format=json"

        guard let apiURL = URL(string: oEmbedURL) else { return }

        URLSession.shared.dataTask(with: apiURL) { data, response, error in
            DispatchQueue.main.async {
                isLoadingMetadata = false

                guard let data = data,
                    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else {
                    // Fallback metadata
                    videoTitle = "YouTube Video"
                    channelName = "YouTube"
                    return
                }

                videoTitle = json["title"] as? String ?? "YouTube Video"
                channelName = json["author_name"] as? String ?? "YouTube"

                // Extract duration from thumbnail URL if available
                if json["thumbnail_url"] != nil {
                    // Sometimes duration info is embedded in the response
                    duration = extractDurationFromMetadata(json)
                }
            }
        }.resume()
    }

    private func extractDurationFromMetadata(_ json: [String: Any]) -> String? {
        // This is a simplified duration extraction
        // In a real app, you might want to use YouTube Data API for more detailed info
        return nil  // Placeholder - would need YouTube Data API key for accurate duration
    }

    private func openInYouTube() {
        // Tap feedback before the app context switches — without
        // this, tapping the play button on a feed video felt mute
        // compared to every other tap-to-open in the app.
        HapticEngine.tap.trigger()

        // Try to open in YouTube app first, then fallback to web
        let youtubeAppURL = URL(string: "youtube://watch?v=\(videoID)")

        if let youtubeAppURL = youtubeAppURL, UIApplication.shared.canOpenURL(youtubeAppURL) {
            UIApplication.shared.open(youtubeAppURL)
        } else {
            UIApplication.shared.open(url)
        }
    }

    private func shareVideo() {
        let activityVC = UIActivityViewController(activityItems: [url], applicationActivities: nil)

        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
            let window = windowScene.windows.first,
            let rootVC = window.rootViewController
        {

            // For iPad, set up popover presentation
            if let popover = activityVC.popoverPresentationController {
                popover.sourceView = window
                popover.sourceRect = CGRect(
                    x: window.bounds.midX, y: window.bounds.midY, width: 0, height: 0)
                popover.permittedArrowDirections = []
            }

            rootVC.present(activityVC, animated: true)
        }
    }

    private func copyVideoLink() {
        UIPasteboard.general.string = url.absoluteString
        HapticEngine.tap.trigger()
        Task { @MainActor in
            ToastManager.shared.show("Link copied", severity: .success, duration: 1.4)
        }
        #if DEBUG
        print("📋 [YouTubeVideoPreview] Copied video link to clipboard: \(url.absoluteString)")
        #endif
    }
}

/// Enhanced WebView for playing YouTube videos inline
struct YouTubeWebView: UIViewRepresentable {
    let videoID: String
    @Binding var isPlaying: Bool

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []

        // Enhanced configuration for better performance
        configuration.allowsAirPlayForMediaPlayback = true

        // JavaScript is enabled by default in iOS 14+
        if #available(iOS 14.0, *) {
            // WKWebpagePreferences.allowsContentJavaScript is set per-navigation in modern iOS
        } else {
            configuration.preferences.javaScriptEnabled = true
        }

        // Add message handlers for YouTube player errors
        configuration.userContentController.add(context.coordinator, name: "youtubeError")
        configuration.userContentController.add(context.coordinator, name: "openInYouTube")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.isOpaque = false
        webView.backgroundColor = UIColor.clear

        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard webView.url == nil else { return }

        let embedHTML = """
            <!DOCTYPE html>
            <html>
            <head>
                <meta name="viewport" content="width=device-width, initial-scale=1.0, user-scalable=no">
                <style>
                    body {
                        margin: 0;
                        padding: 0;
                        background: #000;
                        overflow: hidden;
                        font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;
                    }
                    .video-container {
                        position: relative;
                        width: 100%;
                        height: 100vh;
                        display: flex;
                        align-items: center;
                        justify-content: center;
                    }
                    iframe {
                        width: 100%;
                        height: 100%;
                        border: none;
                        border-radius: 12px;
                    }
                    #error-overlay {
                        position: absolute;
                        top: 0;
                        left: 0;
                        right: 0;
                        bottom: 0;
                        background: rgba(0, 0, 0, 0.9);
                        display: none;
                        flex-direction: column;
                        align-items: center;
                        justify-content: center;
                        padding: 20px;
                        text-align: center;
                        border-radius: 12px;
                    }
                    .error-icon {
                        font-size: 48px;
                        margin-bottom: 16px;
                    }
                    .error-title {
                        color: #fff;
                        font-size: 18px;
                        font-weight: 600;
                        margin-bottom: 8px;
                    }
                    .error-message {
                        color: #aaa;
                        font-size: 14px;
                        margin-bottom: 20px;
                        line-height: 1.4;
                    }
                    .open-youtube-btn {
                        background: #FF0000;
                        color: white;
                        border: none;
                        padding: 12px 24px;
                        border-radius: 8px;
                        font-size: 16px;
                        font-weight: 600;
                        cursor: pointer;
                    }
                </style>
            </head>
            <body>
                <div class="video-container">
                    <iframe
                        id="youtube-player"
                        src="https://www.youtube.com/embed/\(videoID)?autoplay=1&playsinline=1&rel=0&modestbranding=1&controls=1&showinfo=0&fs=1&enablejsapi=1"
                        frameborder="0"
                        allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
                        allowfullscreen>
                    </iframe>
                    <div id="error-overlay">
                        <div class="error-icon">⚠️</div>
                        <div class="error-title">Can't Play This Video</div>
                        <div class="error-message" id="error-text">This video can't be played in the embedded player.</div>
                        <button class="open-youtube-btn" onclick="openInYouTube()">Open in YouTube</button>
                    </div>
                </div>
                <script src="https://www.youtube.com/iframe_api"></script>
                <script>
                    var player;
                    function onYouTubeIframeAPIReady() {
                        player = new YT.Player('youtube-player', {
                            events: {
                                'onError': onPlayerError
                            }
                        });
                    }

                    function onPlayerError(event) {
                        console.log('YouTube Player Error:', event.data);
                        var errorOverlay = document.getElementById('error-overlay');
                        var errorText = document.getElementById('error-text');

                        switch(event.data) {
                            case 2:
                                errorText.textContent = 'Invalid video ID or parameter.';
                                break;
                            case 5:
                                errorText.textContent = 'HTML5 player error occurred.';
                                break;
                            case 100:
                                errorText.textContent = 'This video was not found or is private.';
                                break;
                            case 101:
                            case 150:
                            case 151:
                            case 152:
                                errorText.textContent = 'The video owner has restricted playback on mobile devices or embedded players.';
                                break;
                            default:
                                errorText.textContent = 'An unknown error occurred while loading the video.';
                        }

                        errorOverlay.style.display = 'flex';

                        // Notify Swift that an error occurred
                        window.webkit.messageHandlers.youtubeError.postMessage({
                            code: event.data,
                            message: errorText.textContent
                        });
                    }

                    function openInYouTube() {
                        window.webkit.messageHandlers.openInYouTube.postMessage('\(videoID)');
                    }
                </script>
            </body>
            </html>
            """

        // Use YouTube's URL as base to avoid security restrictions
        let baseURL = URL(string: "https://www.youtube.com")
        webView.loadHTMLString(embedHTML, baseURL: baseURL)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let parent: YouTubeWebView

        init(_ parent: YouTubeWebView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            #if DEBUG
            print("✅ [YouTubeWebView] Navigation finished successfully for video: \(parent.videoID)")
            #endif
            parent.isPlaying = true
        }

        func webView(
            _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error
        ) {
            #if DEBUG
            print("❌ [YouTubeWebView] Navigation failed: \(error.localizedDescription)")
            #endif
            #if DEBUG
            print("❌ [YouTubeWebView] Error code: \((error as NSError).code)")
            #endif
            #if DEBUG
            print("❌ [YouTubeWebView] Error domain: \((error as NSError).domain)")
            #endif
            parent.isPlaying = false
        }

        func webView(
            _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
        ) {
            #if DEBUG
            print("❌ [YouTubeWebView] Provisional navigation failed: \(error.localizedDescription)")
            #endif
            #if DEBUG
            print("❌ [YouTubeWebView] Error code: \((error as NSError).code)")
            #endif
            #if DEBUG
            print("❌ [YouTubeWebView] Error domain: \((error as NSError).domain)")
            #endif
            parent.isPlaying = false
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            #if DEBUG
            print("🔄 [YouTubeWebView] Started loading video: \(parent.videoID)")
            #endif
        }

        // MARK: - WKScriptMessageHandler

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            switch message.name {
            case "youtubeError":
                if let errorData = message.body as? [String: Any],
                   let code = errorData["code"] as? Int,
                   let errorMessage = errorData["message"] as? String {
                    #if DEBUG
                    print("⚠️ [YouTubeWebView] YouTube Player Error \(code): \(errorMessage)")
                    #endif
                }

            case "openInYouTube":
                #if DEBUG
                print("📱 [YouTubeWebView] Opening video in YouTube app: \(parent.videoID)")
                #endif
                // Tap haptic matches the openInYouTube path on the
                // feed thumbnail (f19a35a). The tap originated inside
                // the WebView's embedded player, so we add the haptic
                // here as the native-side handler.
                HapticEngine.tap.trigger()
                let youtubeAppURL = URL(string: "youtube://watch?v=\(parent.videoID)")
                let youtubeWebURL = URL(string: "https://www.youtube.com/watch?v=\(parent.videoID)")!

                if let youtubeAppURL = youtubeAppURL, UIApplication.shared.canOpenURL(youtubeAppURL) {
                    UIApplication.shared.open(youtubeAppURL)
                } else {
                    UIApplication.shared.open(youtubeWebURL)
                }

            default:
                break
            }
        }
    }
}

// MARK: - Expandable Text View

struct ExpandableTextView: View {
    let content: String
    let platform: SocialPlatform
    let customEmoji: [String: URL]?
    let mentions: [String]?
    let tags: [String]?
    let font: Font
    let lineLimit: Int?
    let showLinkPreview: Bool
    let onQuotePostTap: ((Post) -> Void)?
    let allowTruncation: Bool
    let createTextWithLinksCallback: (String) -> AttributedString
    let post: Post

    @State private var isExpanded: Bool = false
    @Environment(\.preventNestedQuotes) private var preventNestedQuotes
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shouldTruncate: Bool {
        // Never truncate if allowTruncation is false (anchor post)
        guard allowTruncation else { return false }

        let plainText = platform == .mastodon ? HTMLString(raw: content).plainText : content
        return plainText.count > 500
    }

    private var displayContent: String {
        var processedContent = content

        // Platform-specific URL handling strategy:
        // • Mastodon: Remove URLs from text when showing link previews (only if no media attachments)
        // • Bluesky: Always preserve URLs in text, even with link previews (matches native behavior)
        //   This allows users to click URLs directly OR interact with rich preview cards
        if platform == .mastodon && showLinkPreview {
            let plainText = HTMLString(raw: processedContent).plainText
            let allLinks = URLService.shared.extractLinks(from: plainText)
            let previewableLinks = allLinks.filter {
                !URLService.shared.isSocialMediaPostURL($0) && !URLService.shared.isYouTubeURL($0)
                    && !URLService.shared.isGIFURL($0)
            }

            // REMOVED: Print statements causing AttributeGraph cycles during view rendering
            // These were being called repeatedly during SwiftUI's view update cycle

            // CRITICAL: Only remove URLs if there are no attachments
            // This ensures that when posts have media attachments, URLs remain visible and clickable
            // When posts have no attachments, URLs are removed to avoid duplication with link previews
            if post.attachments.isEmpty && !previewableLinks.isEmpty {
                // Remove the first few previewable links from content since they'll be shown as previews
                for link in previewableLinks.prefix(2) {

                    // More comprehensive URL removal patterns for Mastodon HTML
                    let urlEscaped = NSRegularExpression.escapedPattern(for: link.absoluteString)
                    let patterns = [
                        // Remove complete anchor tags with this exact URL - more flexible matching
                        "<a\\s+[^>]*href\\s*=\\s*[\"']\(urlEscaped)[\"'][^>]*>.*?</a>",
                        // Remove anchor tags with HTML-escaped quotes
                        "<a\\s+[^>]*href\\s*=\\s*&quot;\(urlEscaped)&quot;[^>]*>.*?</a>",
                        // Remove the standalone URL text (this is often what shows up)
                        "\\b\(urlEscaped)\\b",
                        // Remove trailing/leading whitespace after removal
                        "\\s*\(urlEscaped)\\s*",
                    ]

                    for pattern in patterns {
                        let beforeCount = processedContent.count
                        processedContent = processedContent.replacingOccurrences(
                            of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
                        let afterCount = processedContent.count
                        if beforeCount != afterCount {
                            // REMOVED: Print statement causing AttributeGraph cycles
                            break  // Stop at first successful pattern to avoid over-removal
                        }
                    }

                    // Clean up extra whitespace
                    processedContent = processedContent.replacingOccurrences(
                        of: "\\s+", with: " ", options: .regularExpression
                    )
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                    // REMOVED: Print statements causing AttributeGraph cycles
                    // Content processing happens silently to avoid view update side effects
                }
            } else if !post.attachments.isEmpty {
                // REMOVED: Print statement causing AttributeGraph cycles
                // URLs are preserved when post has attachments
            }
            // REMOVED: Print statements causing AttributeGraph cycles during view rendering
        }

        if shouldTruncate && !isExpanded {
            let plainText =
                platform == .mastodon
                ? HTMLString(raw: processedContent).plainText : processedContent
            let truncatedText = String(plainText.prefix(500))
            return platform == .mastodon ? truncatedText : truncatedText
        }
        return processedContent
    }

    // Computed property to determine content to display
    private var contentToDisplay: String {
        let htmlString = HTMLString(raw: displayContent)
        let plainText = htmlString.plainText.trimmingCharacters(in: .whitespacesAndNewlines)

        let originalHtmlString = HTMLString(raw: content)
        let originalPlainText = originalHtmlString.plainText.trimmingCharacters(
            in: .whitespacesAndNewlines)

        // Use original content if displayContent was stripped too aggressively
        // This is especially important for Mastodon posts that might have only URLs or HTML entities
        if plainText.isEmpty && !originalPlainText.isEmpty {
            return content
        }

        // For Mastodon, if both are empty but raw content exists, use raw content
        // This handles cases where HTML might not convert to plain text but still has content
        if platform == .mastodon && plainText.isEmpty && originalPlainText.isEmpty {
            let rawContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawContent.isEmpty {
                return content
            }
        }

        return displayContent
    }

    // Computed property to check if content exists
    // For Mastodon, be more lenient - check if there's any meaningful content
    // even if it's just HTML entities or whitespace that might render as visible text
    // Also consider posts with media, quote posts, or link previews as having content
    private var hasContent: Bool {
        // First check processed content
        let htmlString = HTMLString(raw: displayContent)
        let plainText = htmlString.plainText.trimmingCharacters(in: .whitespacesAndNewlines)

        // Check original content as fallback
        let originalHtmlString = HTMLString(raw: content)
        let originalPlainText = originalHtmlString.plainText.trimmingCharacters(
            in: .whitespacesAndNewlines)

        // For Mastodon, also check if the raw HTML has any non-whitespace content
        // This catches cases where HTML entities or tags might render as visible content
        let hasRawContent = !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        // Check for other content types that indicate the post has meaningful content
        // Use the post's attachments (which should be displayPost when called from PostCardView)
        let hasMedia = !post.attachments.isEmpty
        let hasQuotePost = post.quotedPost != nil || post.quotedPostUri != nil

        // Check for link previews if enabled
        var hasLinkPreview = false
        if showLinkPreview {
            let plainTextForLinks =
                platform == .mastodon ? HTMLString(raw: content).plainText : content
            let allLinks = URLService.shared.extractLinks(from: plainTextForLinks)
            let previewableLinks = allLinks.filter {
                !URLService.shared.isSocialMediaPostURL($0) && !URLService.shared.isYouTubeURL($0)
                    && !URLService.shared.isGIFURL($0)
            }
            hasLinkPreview = !previewableLinks.isEmpty
        }

        // Content exists if:
        // 1. Plain text is not empty (after HTML processing), OR
        // 2. Original plain text is not empty, OR
        // 3. Raw content exists (for Mastodon posts that might have HTML-only content), OR
        // 4. Post has media attachments, OR
        // 5. Post has a quote post, OR
        // 6. Post has link previews
        return !plainText.isEmpty || !originalPlainText.isEmpty
            || (platform == .mastodon && hasRawContent)
            || hasMedia || hasQuotePost || hasLinkPreview
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasContent {
                // Use different text rendering based on platform
                if platform == .mastodon {
                    // Mastodon: Use EmojiTextApp for HTML content with existing links
                    EmojiTextApp(
                        htmlString: HTMLString(raw: contentToDisplay),
                        customEmoji: customEmoji ?? [:],
                        font: font,
                        foregroundColor: .primary,
                        lineLimit: shouldTruncate && !isExpanded ? nil : lineLimit,
                        mentions: mentions ?? [],
                        tags: tags ?? []
                    )
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    // Bluesky: Use createTextWithLinks for plain text with URL detection
                    Text(createTextWithLinksCallback(displayContent))
                        .font(font)
                        .foregroundColor(.primary)
                        .lineLimit(shouldTruncate && !isExpanded ? nil : lineLimit)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Show More button
            if shouldTruncate && !isExpanded {
                Button(action: {
                    HapticEngine.tap.trigger()
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        isExpanded = true
                    }
                }) {
                    Text("SHOW MORE")
                        .font(.caption)
                        .fontWeight(.medium)
                        // Tracks accentColor so the affordance respects
                        // the user's app-level tint. Was fixed .blue.
                        .foregroundColor(.accentColor)
                        .textCase(.uppercase)
                        .tracking(0.3)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Expands the full post text")
            }

            // CRITICAL: Always show quote posts regardless of attachments or content
            // Quote posts must be rendered even when attachments are present
            // This ensures quote posts appear in feed view, matching detail view behavior
            post.quotePostViews(
                onQuotePostTap: onQuotePostTap, preventNestedQuotes: preventNestedQuotes)

            if showLinkPreview {
                post.regularLinkPreviewsOnly
            }
        }
    }
}

// MARK: - Translation

// MARK: - Detection + cache

/// On-device language detection and a small in-memory cache of finished translations.
@MainActor
final class PostTranslationStore {
    static let shared = PostTranslationStore()

    private var translations: [String: String] = [:]
    private var detected: [String: String?] = [:]

    func translation(for postID: String) -> String? { translations[postID] }
    func save(_ text: String, for postID: String) { translations[postID] = text }

    static let readLanguagesKey = "translationReadLanguages"  // comma-separated codes; empty = follow iOS
    static let targetLanguageKey = "translationTargetLanguage"  // code; empty = follow iOS

    func clearDetection() { detected.removeAll() }

    static var targetLanguage: Locale.Language {
        if let code = UserDefaults.standard.string(forKey: targetLanguageKey), !code.isEmpty {
            return Locale.Language(identifier: code)
        }
        if let first = Locale.preferredLanguages.first {
            return Locale.Language(identifier: first)
        }
        return Locale.current.language
    }

    /// Returns a language code if we're confident the text is in a language the user doesn't read.
    func foreignLanguage(for postID: String, text: String) -> String? {
        if let cached = detected[postID] { return cached }
        let result = Self.detectForeign(text)
        detected[postID] = .some(result)
        return result
    }

    nonisolated static func cleaned(_ text: String) -> String {
        var s = text
        let patterns = ["https?://\\S+", "@[\\w.@-]+", "#\\w+", ":[a-zA-Z0-9_]+:"]
        for p in patterns {
            s = s.replacingOccurrences(of: p, with: " ", options: .regularExpression)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func readerLanguages() -> Set<String> {
        let stored = (UserDefaults.standard.string(forKey: "translationReadLanguages") ?? "")
            .split(separator: ",").map(String.init).filter { !$0.isEmpty }
        if !stored.isEmpty {
            var set = Set(stored)
            if let target = UserDefaults.standard.string(forKey: "translationTargetLanguage"), !target.isEmpty {
                set.insert(target)
            }
            return set
        }
        var codes = Set(Locale.preferredLanguages.compactMap { Locale.Language(identifier: $0).languageCode?.identifier })
        if let current = Locale.current.language.languageCode?.identifier { codes.insert(current) }
        return codes
    }

    nonisolated static func detectForeign(_ text: String) -> String? {
        let body = cleaned(text)
        guard body.count >= 12 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(body)
        guard let dominant = recognizer.dominantLanguage, dominant != .undetermined else { return nil }
        let confidence = recognizer.languageHypotheses(withMaximum: 1)[dominant] ?? 0
        guard confidence >= 0.6 else { return nil }
        let code = Locale.Language(identifier: dominant.rawValue).languageCode?.identifier ?? dominant.rawValue
        return readerLanguages().contains(code) ? nil : dominant.rawValue
    }
}

// MARK: - View

/// Wraps a post's rendered body. Shows "Translate" under foreign-language text and swaps in the translation in place.
struct TranslatablePostContent<Original: View>: View {
    let postID: String
    let plainText: String
    let linkify: (String) -> AttributedString
    let original: Original

    @ObservedObject private var thread = ThreadTranslationCoordinator.shared

    @State private var phase: TranslationBridgeState = .idle
    @State private var showingOriginal = false
    @State private var foreign: String?
    @State private var showSystemSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if case .done(let text) = phase, !showingOriginal {
                Text(linkify(text))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                original
            }

            if foreign != nil || phase != .idle {
                controls
            }
        }
        .animation(.easeInOut(duration: 0.2), value: phase)
        .animation(.easeInOut(duration: 0.2), value: showingOriginal)
        .task(id: postID) {
            let store = PostTranslationStore.shared
            foreign = store.foreignLanguage(for: postID, text: plainText)
            if let cached = store.translation(for: postID) {
                phase = .done(cached)
            } else if thread.active, foreign != nil, phase == .idle {
                phase = .requested
            }
        }
        .onChange(of: thread.active) { _, active in
            if active, foreign != nil, phase == .idle { phase = .requested }
        }
        .modifier(
            SystemTranslationBridge(
                text: plainText.trimmingCharacters(in: .whitespacesAndNewlines),
                source: foreign,
                phase: $phase,
                showSystemSheet: $showSystemSheet
            )
        )
        .onChange(of: phase) { _, new in
            if case .done(let t) = new {
                PostTranslationStore.shared.save(t, for: postID)
                showingOriginal = false
            }
        }
    }

    @ViewBuilder
    private var controls: some View {
        HStack(spacing: 6) {
            switch phase {
            case .idle, .failed:
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    phase = .requested
                } label: {
                    Label(phase == .failed ? "Couldn't translate. Try again" : "Translate", systemImage: "translate")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            case .requested:
                ProgressView().controlSize(.small)
                Text("Translating…").font(.subheadline).foregroundStyle(.secondary)
            case .done:
                Image(systemName: "translate").font(.caption).foregroundStyle(.secondary)
                Text(showingOriginal ? "Original" : "Translated from \(languageName)")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button(showingOriginal ? "Show translation" : "Show original") {
                    showingOriginal.toggle()
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.top, 2)
    }

    private var languageName: String {
        guard let foreign else { return "another language" }
        return Locale.current.localizedString(forLanguageCode: foreign) ?? foreign
    }
}

/// "Translate thread" switch. While on, every foreign-language post in the open conversation translates as it appears.
@MainActor
final class ThreadTranslationCoordinator: ObservableObject {
    static let shared = ThreadTranslationCoordinator()
    @Published var active = false
}

enum TranslationBridgeState: Equatable {
    case idle
    case requested
    case done(String)
    case failed
}

/// iOS 18+: on-device Apple Translation, result returned as a string for in-place display.
/// iOS 17.4+: falls back to Apple's system translation sheet.
struct SystemTranslationBridge: ViewModifier {
    let text: String
    let source: String?
    @Binding var phase: TranslationBridgeState
    @Binding var showSystemSheet: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.modifier(ModernBridge(text: text, source: source, phase: $phase))
        } else if #available(iOS 17.4, *) {
            content
                .onChange(of: phase) { _, new in
                    if new == .requested {
                        showSystemSheet = true
                        phase = .idle
                    }
                }
                .translationPresentation(isPresented: $showSystemSheet, text: text)
        } else {
            content
        }
    }
}

@available(iOS 18.0, *)
private struct ModernBridge: ViewModifier {
    let text: String
    let source: String?
    @Binding var phase: TranslationBridgeState
    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        content
            .onChange(of: phase) { _, new in
                guard new == .requested else { return }
                let src = source.map { Locale.Language(identifier: $0) }
                let target = PostTranslationStore.targetLanguage
                if configuration == nil {
                    configuration = TranslationSession.Configuration(source: src, target: target)
                } else {
                    configuration?.invalidate()
                }
            }
            .translationTask(configuration) { session in
                do {
                    let response = try await session.translate(text)
                    await MainActor.run { phase = .done(response.targetText) }
                } catch {
                    await MainActor.run { phase = .failed }
                }
            }
    }
}

// MARK: - Alt text translation

/// Image description shown in the fullscreen viewer, with an in-place Translate control for foreign-language alt text.
struct TranslatableAltText: View {
    let attachmentID: String
    let text: String

    @State private var phase: TranslationBridgeState = .idle
    @State private var showingOriginal = false
    @State private var foreign: String?
    @State private var showSystemSheet = false

    private var key: String { "alt:" + attachmentID }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .done(let t) = phase, !showingOriginal {
                Text(t)
            } else {
                Text(text)
            }
            if foreign != nil || phase != .idle {
                controls
            }
        }
        .animation(.easeInOut(duration: 0.2), value: phase)
        .task(id: key) {
            let store = PostTranslationStore.shared
            foreign = store.foreignLanguage(for: key, text: text)
            if let cached = store.translation(for: key) { phase = .done(cached) }
        }
        .modifier(
            SystemTranslationBridge(
                text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                source: foreign,
                phase: $phase,
                showSystemSheet: $showSystemSheet
            )
        )
        .onChange(of: phase) { _, new in
            if case .done(let t) = new {
                PostTranslationStore.shared.save(t, for: key)
                showingOriginal = false
            }
        }
    }

    @ViewBuilder
    private var controls: some View {
        HStack(spacing: 6) {
            switch phase {
            case .idle, .failed:
                Button {
                    phase = .requested
                } label: {
                    Label(phase == .failed ? "Couldn't translate. Try again" : "Translate", systemImage: "translate")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.yellow)
            case .requested:
                ProgressView().controlSize(.small).tint(.white)
                Text("Translating…").font(.footnote).foregroundStyle(.white.opacity(0.7))
            case .done:
                Text(showingOriginal ? "Original" : "Translated from \(languageName)")
                    .font(.footnote).foregroundStyle(.white.opacity(0.7))
                Button(showingOriginal ? "Show translation" : "Show original") {
                    showingOriginal.toggle()
                }
                .buttonStyle(.plain)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.yellow)
            }
        }
    }

    private var languageName: String {
        guard let foreign else { return "another language" }
        return Locale.current.localizedString(forLanguageCode: foreign) ?? foreign
    }
}

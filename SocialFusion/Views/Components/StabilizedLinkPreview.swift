import LinkPresentation
import SwiftUI
import UIKit

/// A link preview component that maintains stable dimensions to prevent layout shifts
/// Mirrors the nuanced behaviors of Ivory and Bluesky.
///
/// **Server-First Hybrid Architecture:**
/// - Server card fields (title/description/thumbnailURL) are treated as sufficient for rich rendering
/// - LPLinkMetadata may enhance (e.g., add icon/image) but never downgrades the view
/// - LP timeouts/errors do not force fallback when server fields exist
struct StabilizedLinkPreview: View {
    let url: URL
    let title: String?
    let description: String?
    let thumbnailURL: URL?
    let idealHeight: CGFloat

    @State private var metadata: LPLinkMetadata?
    @State private var isLoading = true
    @State private var loadingFailed = false
    @State private var retryCount = 0
    @Environment(\.colorScheme) private var colorScheme

    private let maxRetries = 2

    /// Whether server-provided card fields are sufficient for rich rendering
    /// True if we have a title, description, OR thumbnail from the server card
    private var hasServerCardFields: Bool {
        (title != nil && !(title?.isEmpty ?? true)) ||
        (description != nil && !(description?.isEmpty ?? true)) ||
        thumbnailURL != nil
    }

    init(
        url: URL, title: String? = nil, description: String? = nil, thumbnailURL: URL? = nil,
        idealHeight: CGFloat = 200
    ) {
        self.url = url
        self.title = title
        self.description = description
        self.thumbnailURL = thumbnailURL
        self.idealHeight = idealHeight
    }

    var body: some View {
        contentView
            .frame(maxWidth: .infinity)
            // NO layout animation between loading and loaded states. Both states
            // now reserve identical heights (see linkPreviewTextSectionHeight),
            // so an animated transition would only smooth a non-existent
            // change. More importantly: animating layout DURING async load
            // pushes posts below the viewport, which is exactly the timeline
            // jump symptom users were seeing when scrolling through cards
            // that hadn't finished fetching their LP metadata yet.
            // DEBUG: Track layout shifts for link previews
            .trackLayoutShifts(id: "linkpreview-\(url.absoluteString.hashValue)", componentType: "LinkPreview")
            .onAppear {
                // Defer state updates to prevent AttributeGraph cycles
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_000_000)  // 0.001 seconds
                    // Prevent AttributeGraph cycles by checking if already loading
                    guard !isLoading || metadata == nil else { return }
                    loadMetadata()
                }
            }
            .onDisappear {
                // Defer cleanup to prevent AttributeGraph cycles
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_000_000)  // 0.001 seconds
                    MetadataProviderManager.shared.cancelProvider(for: url)
                }
            }
    }

    @ViewBuilder
    private var contentView: some View {
        // Server-First Hybrid Logic:
        // 1. If server card fields exist, use rich view immediately (no loading state)
        // 2. LP metadata enhances but never downgrades the view
        // 3. Only show loading/fallback when no server fields exist

        if hasServerCardFields {
            // Server card fields are sufficient - render rich content immediately
            // LP metadata may enhance (add icon/image) but view won't downgrade
            StabilizedLinkRichContentView(
                metadata: metadata,  // May be nil initially, enhances when loaded
                url: url,
                passedTitle: title,
                passedDescription: description,
                passedThumbnailURL: thumbnailURL
            )
        } else if LinkPreviewLayoutMemo.isPlainAtLaunch(url) {
            // Known from an earlier launch to have no preview: the small row,
            // for the whole session, whatever the fetch does this time.
            StabilizedLinkFallbackView(url: url)
        } else if isLoading && retryCount == 0 {
            StabilizedLinkLoadingView(height: idealHeight)
        } else {
            // Loaded, failed or timed out: always the full card, the same
            // size as the loading state. A row must never change height
            // because a fetch finished; that moves every post below it, and
            // the lazy stack replays the change each time the row is rebuilt.
            StabilizedLinkRichContentView(
                metadata: metadata,
                url: url,
                passedTitle: title,
                passedDescription: description,
                passedThumbnailURL: thumbnailURL
            )
        }
    }

    private func loadMetadata() {
        guard retryCount <= maxRetries else {
            isLoading = false
            loadingFailed = true
            // DEBUG: Log when retries exhausted (only on actual fallback/slow scenarios)
            #if DEBUG
            if !hasServerCardFields {
                print("[LinkPreview] FALLBACK: Retries exhausted for \(url.host ?? "unknown"), serverCardFields=\(hasServerCardFields)")
            }
            #endif
            return
        }

        isLoading = true
        let serverFieldsExist = hasServerCardFields

        // Reduced timeout to 5 seconds - LPMetadataProvider typically completes faster
        // This prevents showing generic fallback too quickly while still being responsive
        let timeoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)  // 5 seconds (reduced from 8)
            if self.isLoading {
                // Only show fallback if we're still loading after timeout
                // This means the metadata fetch is taking too long
                self.isLoading = false
                self.loadingFailed = true

                // DEBUG: Log timeout with decision outcome
                #if DEBUG
                if !serverFieldsExist {
                    print("[LinkPreview] TIMEOUT: LP fetch timed out for \(self.url.host ?? "unknown"), serverCardFields=\(serverFieldsExist), decision=fallback")
                }
                #endif
            }
        }

        let startTime = Date()
        MetadataProviderManager.shared.startFetchingMetadata(for: url) { metadata, error in
            timeoutTask.cancel()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_000_000)  // 0.001 seconds

                let elapsed = Date().timeIntervalSince(startTime)

                if let error = error {
                    if self.retryCount < self.maxRetries && self.isTransientError(error) {
                        self.retryCount += 1
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_000_000_000)  // 1 second
                            self.loadMetadata()
                        }
                        return
                    }
                    self.isLoading = false
                    self.loadingFailed = true
                    LinkPreviewLayoutMemo.record(self.url, hasPreview: false)

                    // DEBUG: Log errors with decision outcome (throttled to slow/fallback only)
                    #if DEBUG
                    if !serverFieldsExist {
                        print("[LinkPreview] ERROR: LP fetch failed for \(self.url.host ?? "unknown") in \(String(format: "%.2f", elapsed))s, serverCardFields=\(serverFieldsExist), decision=fallback, error=\(error.localizedDescription)")
                    }
                    #endif
                    return
                }

                // Always update metadata if we got it, even if timeout already fired
                // This ensures we show rich previews when metadata arrives late
                if let metadata = metadata {
                    self.metadata = metadata
                    self.isLoading = false
                    self.loadingFailed = false
                    LinkPreviewLayoutMemo.record(
                        self.url,
                        hasPreview: metadata.imageProvider != nil || metadata.iconProvider != nil
                            || metadata.title != nil)

                    // DEBUG: Log slow fetches only (> 3s threshold)
                    #if DEBUG
                    if elapsed > 3.0 && !serverFieldsExist {
                        print("[LinkPreview] SLOW: LP fetch took \(String(format: "%.2f", elapsed))s for \(self.url.host ?? "unknown"), serverCardFields=\(serverFieldsExist), decision=rich_from_lp")
                    }
                    #endif
                } else {
                    // No metadata and no error - show fallback
                    self.isLoading = false
                    self.loadingFailed = true
                    LinkPreviewLayoutMemo.record(self.url, hasPreview: false)

                    // DEBUG: Log empty response with decision outcome
                    #if DEBUG
                    let decision = serverFieldsExist ? "rich_from_server" : "fallback"
                    print("[LinkPreview] EMPTY: LP returned nil for \(self.url.host ?? "unknown"), serverCardFields=\(serverFieldsExist), decision=\(decision)")
                    #endif
                }
            }
        }
    }

    private func isTransientError(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain
            && (nsError.code == NSURLErrorTimedOut
                || nsError.code == NSURLErrorNetworkConnectionLost
                || nsError.code == NSURLErrorNotConnectedToInternet)
    }
}

// MARK: - Layout memo

/// Remembers links whose preview fetch came back empty, so the next launch can
/// give them the small row from the first frame. The set is read once at
/// launch and never changes while the app runs: a link's card style is fixed
/// for the session, which is what keeps timeline rows from changing height.
enum LinkPreviewLayoutMemo {
    private static let key = "linkPreview.plainLinks.v1"
    private static let limit = 400
    private static let lock = NSLock()
    private static let plainAtLaunch: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: key) ?? [])
    private static var stored: [String] = UserDefaults.standard.stringArray(forKey: key) ?? []

    static func isPlainAtLaunch(_ url: URL) -> Bool {
        plainAtLaunch.contains(url.absoluteString)
    }

    static func record(_ url: URL, hasPreview: Bool) {
        let value = url.absoluteString
        lock.lock()
        defer { lock.unlock() }
        let known = stored.contains(value)
        if hasPreview {
            guard known else { return }
            stored.removeAll { $0 == value }
        } else {
            guard !known else { return }
            stored.append(value)
            if stored.count > limit { stored.removeFirst(stored.count - limit) }
        }
        UserDefaults.standard.set(stored, forKey: key)
    }
}

// MARK: - Supporting Views

/// Fixed height constant for link preview image area - used by both loading and loaded states
/// ZERO LAYOUT SHIFT: Both states must use the same height to prevent reflow
private let linkPreviewImageHeight: CGFloat = 180

/// Fixed height reservations for the text section. Both loading skeletons
/// and loaded content reserve exactly these heights, so the card's total
/// height stays constant from skeleton → rich content. Numbers tuned to
/// fit 2-line subheadline + 2-line footnote + 1-line caption comfortably
/// using SF Pro at default Dynamic Type.
private let linkPreviewTitleReservedHeight: CGFloat = 40   // 2 lines of subheadline
private let linkPreviewDescReservedHeight: CGFloat = 34    // 2 lines of footnote
private let linkPreviewDomainReservedHeight: CGFloat = 18  // 1 line of caption + chrome

/// Loading state with shimmer effect - MUST match loaded state geometry exactly.
///
/// Uses TimelineView so the shimmer phase is driven by the system clock rather
/// than a `@State` + `withAnimation(.repeatForever)`. The latter pattern is
/// known to cause AttributeGraph cycles when used inside other view updates,
/// and matches what SkeletonPostCard does for the same reason.
private struct StabilizedLinkLoadingView: View {
    let height: CGFloat  // Kept for backward compatibility, but we use linkPreviewImageHeight
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                staticContent
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    let elapsed = context.date.timeIntervalSinceReferenceDate
                    let period: Double = 1.5
                    let phase = CGFloat(elapsed.truncatingRemainder(dividingBy: period) / period * 1.3)
                    layout(phase: phase)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
                .fill(AppTheme.raised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous).stroke(
                Color(.separator).opacity(0.3), lineWidth: 0.5)
        )
        .clipShape(
            RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
        )
        .accessibilityLabel("Loading link preview")
    }

    /// Static fallback used when reduce-motion is on — same layout, no shimmer.
    private var staticContent: some View {
        layout(phase: 0.5, animated: false)
    }

    @ViewBuilder
    private func layout(phase: CGFloat, animated: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // ZERO LAYOUT SHIFT: Image area uses same height as loaded state (180pt)
            Rectangle()
                // Reduce-motion fallback uses systemGray5 to stay
                // in the same gray family as light/dark backgrounds.
                // Color.gray.opacity reads as brown-tinted in dark
                // mode — the same fix the rest of the codebase
                // applies (see SkeletonPostCard, FetchQuotePostView).
                .fill(animated ? AnyShapeStyle(shimmerGradient(phase: phase)) : AnyShapeStyle(Color(.systemGray5)))
                .frame(maxWidth: .infinity)
                .frame(height: linkPreviewImageHeight)
                .clipShape(
                    UnevenRoundedRectangle(
                        cornerRadii: .init(
                            topLeading: MediaConstants.CornerRadius.feed,
                            bottomLeading: 0,
                            bottomTrailing: 0,
                            topTrailing: MediaConstants.CornerRadius.feed
                        )
                    )
                )

            // Text placeholder area — reserves the exact same heights as
            // the loaded rich content so the card never resizes during
            // metadata fetch. See linkPreviewTitleReservedHeight etc.
            //
            // All skeleton fills route through system grays. Color.gray
            // is a fixed device color that shifts brown in dark mode;
            // systemGray4/5 adapt cleanly. Same family as the rest of
            // the codebase's skeletons.
            let titleFill = Color(.systemGray4)
            let bodyFill = Color(.systemGray5)
            VStack(alignment: .leading, spacing: 4) {
                // Title placeholder — 2-line subheadline reservation.
                // Renders as one stacked pair of pills so the skeleton
                // hints at multi-line content without being a single
                // monolithic block.
                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(titleFill)
                        .frame(height: 14)
                        .frame(maxWidth: .infinity)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(titleFill)
                        .frame(height: 14)
                        .frame(maxWidth: 220)
                }
                .frame(height: linkPreviewTitleReservedHeight, alignment: .topLeading)

                // Description placeholder — 2-line footnote reservation.
                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(bodyFill)
                        .frame(height: 12)
                        .frame(maxWidth: .infinity)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(bodyFill)
                        .frame(height: 12)
                        .frame(maxWidth: 180)
                }
                .frame(height: linkPreviewDescReservedHeight, alignment: .topLeading)

                // URL/domain placeholder — 1-line caption reservation.
                HStack(spacing: 4) {
                    Circle()
                        .fill(bodyFill)
                        .frame(width: 10, height: 10)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(bodyFill)
                        .frame(width: 80, height: 12)
                }
                .frame(height: linkPreviewDomainReservedHeight, alignment: .leading)
            }
            .padding(12)
        }
    }

    private func shimmerGradient(phase: CGFloat) -> LinearGradient {
        // System grays adapt to light/dark mode. Same shimmer
        // pattern SkeletonPostCard uses for visual consistency
        // across all loading surfaces in the app.
        LinearGradient(
            stops: [
                .init(color: Color(.systemGray5).opacity(0.6), location: phase - 0.3),
                .init(color: Color(.systemGray4), location: phase),
                .init(color: Color(.systemGray5).opacity(0.6), location: phase + 0.3),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

/// Rich Large Content View (Image on top)
/// Supports server-first hybrid rendering where metadata may be nil initially
private struct StabilizedLinkRichContentView: View {
    let metadata: LPLinkMetadata?  // Optional: may be nil when rendering from server card fields only
    let url: URL
    let passedTitle: String?
    let passedDescription: String?
    let passedThumbnailURL: URL?
    @State private var imageURL: URL?
    @State private var iconURL: URL?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            HapticEngine.tap.trigger()
            UIApplication.shared.open(url)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                // Image Section - ZERO LAYOUT SHIFT: Always use fixed height
                ZStack {
                    if let imageURL = imageURL ?? passedThumbnailURL {
                        GeometryReader { geo in
                            AsyncImage(url: imageURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: geo.size.width, height: linkPreviewImageHeight)
                                        .clipped()
                                default:
                                    imagePlaceholder
                                }
                            }
                        }
                        .frame(height: linkPreviewImageHeight)
                    } else if let iconURL = iconURL {
                        // Use icon in large slot if no featured image (Bluesky/Ivory style)
                        ZStack {
                            Color(.systemGray6)

                            AsyncImage(url: iconURL) { phase in
                                if let image = phase.image {
                                    image
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: 80, height: 80)
                                        .cornerRadius(12)
                                        .shadow(color: .black.opacity(0.1), radius: 10)
                                } else {
                                    imagePlaceholder
                                }
                            }
                        }
                        .frame(height: linkPreviewImageHeight)
                    } else {
                        imagePlaceholder
                    }
                }
                .clipShape(
                    UnevenRoundedRectangle(
                        cornerRadii: .init(
                            topLeading: MediaConstants.CornerRadius.feed,
                            bottomLeading: 0,
                            bottomTrailing: 0,
                            topTrailing: MediaConstants.CornerRadius.feed
                        )
                    )
                )

                // Text Section
                // ZERO LAYOUT SHIFT: every row reserves a fixed height
                // matching the skeleton state. Short titles / missing
                // descriptions render whitespace in the reserved space
                // rather than collapsing — which means scrolling never
                // sees the card resize as LP metadata trickles in.
                VStack(alignment: .leading, spacing: 4) {
                    // Title row — always reserves 2-line subheadline height.
                    let title = passedTitle ?? metadata?.title
                    Group {
                        if let title = title, !title.isEmpty, title != url.host {
                            Text(title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(2)
                                .foregroundColor(.primary)
                                .multilineTextAlignment(.leading)
                        } else {
                            Color.clear
                        }
                    }
                    .frame(height: linkPreviewTitleReservedHeight, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // Description row — always reserves 2-line footnote height.
                    let description = passedDescription ?? metadata.flatMap { extractDescription(from: $0) }
                    Group {
                        if let description = description, !description.isEmpty {
                            Text(description)
                                .font(.footnote)
                                .lineLimit(2)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.leading)
                        } else {
                            Color.clear
                        }
                    }
                    .frame(height: linkPreviewDescReservedHeight, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // Domain row — reserves caption-sized vertical space.
                    HStack(spacing: 4) {
                        Image(systemName: "link")
                            .font(.caption2)
                        Text(url.host?.replacingOccurrences(of: "www.", with: "") ?? "Link")
                            .font(.caption)
                    }
                    .foregroundColor(.secondary)
                    .frame(height: linkPreviewDomainReservedHeight, alignment: .leading)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
                    .fill(AppTheme.raised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous).stroke(
                    Color(.separator).opacity(0.3), lineWidth: 1))
            .clipShape(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
            )
        }
        .buttonStyle(LinkPreviewPressStyle())
        .onAppear {
            if imageURL == nil && iconURL == nil {
                loadMedia()
            }
        }
    }

    private var imagePlaceholder: some View {
        // ZERO LAYOUT SHIFT: Placeholder uses same height as loaded images
        Rectangle()
            .fill(Color(.systemGray6))
            .frame(height: linkPreviewImageHeight)
            .overlay(
                Image(systemName: "link")
                    .font(.title)
                    .foregroundColor(.secondary.opacity(0.3))
            )
    }

    private func loadMedia() {
        // Try to load image from LP metadata first (enhances server card)
        if let imageProvider = metadata?.imageProvider {
            if let cached = LinkPreviewCache.shared.getImageURL(for: url) {
                self.imageURL = cached
            } else {
                imageProvider.loadObject(ofClass: UIImage.self) { image, _ in
                    guard let image = image as? UIImage else { return }
                    Task { @MainActor in
                        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(
                            UUID().uuidString + ".jpg")
                        if let data = image.jpegData(compressionQuality: 0.8) {
                            try? data.write(to: tempURL)
                            LinkPreviewCache.shared.cacheImage(url: tempURL, for: self.url)
                            self.imageURL = tempURL
                        }
                    }
                }
            }
        }

        // Also try to load icon as fallback from LP metadata
        if let iconProvider = metadata?.iconProvider {
            iconProvider.loadObject(ofClass: UIImage.self) { image, _ in
                guard let image = image as? UIImage else { return }
                Task { @MainActor in
                    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(
                        UUID().uuidString + ".png")
                    if let data = image.pngData() {
                        try? data.write(to: tempURL)
                        self.iconURL = tempURL
                    }
                }
            }
        }
    }
}

/// Compact Content View (Horizontal)
private struct StabilizedLinkCompactContentView: View {
    let metadata: LPLinkMetadata
    let url: URL
    let passedTitle: String?
    @State private var iconURL: URL?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            HapticEngine.tap.trigger()
            UIApplication.shared.open(url)
        } label: {
            HStack(spacing: 12) {
                // Icon Section
                if let iconURL = iconURL {
                    AsyncImage(url: iconURL) { phase in
                        if let image = phase.image {
                            image.resizable().aspectRatio(contentMode: .fit)
                        } else {
                            Image(systemName: "link").foregroundColor(.secondary)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .background(Color(.systemGray6))
                    .cornerRadius(8)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(.systemGray6))
                        Image(systemName: "link").foregroundColor(.secondary)
                    }
                    .frame(width: 44, height: 44)
                }

                VStack(alignment: .leading, spacing: 2) {
                    let title = passedTitle ?? metadata.title ?? url.host ?? "Link"
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .foregroundColor(.primary)

                    Text(url.host?.replacingOccurrences(of: "www.", with: "") ?? "External Link")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
                    .fill(AppTheme.raised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous).stroke(
                    Color(.separator).opacity(0.3), lineWidth: 0.5))
            .clipShape(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
            )
        }
        .buttonStyle(LinkPreviewPressStyle())
        .onAppear {
            if iconURL == nil { loadIcon() }
        }
    }

    private func loadIcon() {
        guard let provider = metadata.iconProvider else { return }
        provider.loadObject(ofClass: UIImage.self) { image, _ in
            guard let image = image as? UIImage else { return }
            Task { @MainActor in
                let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(
                    UUID().uuidString + ".png")
                if let data = image.pngData() {
                    try? data.write(to: tempURL)
                    self.iconURL = tempURL
                }
            }
        }
    }
}

/// Fallback Content View
private struct StabilizedLinkFallbackView: View {
    let url: URL
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            HapticEngine.tap.trigger()
            UIApplication.shared.open(url)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "link.circle.fill")
                    .font(.title2)
                    .foregroundColor(.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(url.host?.replacingOccurrences(of: "www.", with: "") ?? "Link")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.primary)

                    Text("External Link")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
                    .fill(AppTheme.raised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous).stroke(
                    Color(.separator).opacity(0.3), lineWidth: 0.5))
            .clipShape(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
            )
        }
        .buttonStyle(LinkPreviewPressStyle())
    }
}

/// Subtle press feedback for link previews — they're large tappable cards, so
/// a small scale + dim makes the tap feel intentional without being theatrical.
private struct LinkPreviewPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(.interactiveSpring(response: 0.25, dampingFraction: 0.85), value: configuration.isPressed)
    }
}

// MARK: - Utilities

private func extractDescription(from metadata: LPLinkMetadata) -> String? {
    // Try some common internal keys since LPMetadataProvider's public API is limited
    if let summary = metadata.value(forKey: "_summary") as? String { return summary }
    if let selectedText = metadata.value(forKey: "selectedText") as? String { return selectedText }
    return nil
}

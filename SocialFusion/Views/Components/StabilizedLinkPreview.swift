import LinkPresentation
import SwiftUI
import UIKit

/// A link card whose size is decided once, from what the post itself carries,
/// and never changes afterwards.
///
/// A timeline row that changes height after it is placed moves every post
/// below it, and the lazy stack replays the change each time it rebuilds the
/// row. So nothing fetched later is allowed to affect layout:
///
/// - Server card with an image: image on top, title and description below.
/// - Server card without an image: title and description only.
/// - No server card: a one-line row. The page title and a thumbnail are
///   fetched on the device and fill that row in place when they arrive.
struct StabilizedLinkPreview: View {
    let url: URL
    let title: String?
    let description: String?
    let thumbnailURL: URL?
    let idealHeight: CGFloat

    @State private var metadata: LPLinkMetadata?
    @State private var retryCount = 0

    private let maxRetries = 2

    /// Whether the server sent card text for this link.
    private var hasServerCardFields: Bool {
        !(title ?? "").isEmpty || !(description ?? "").isEmpty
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
        Group {
            if hasServerCardFields || thumbnailURL != nil {
                StabilizedLinkCardView(
                    url: url, title: title, description: description, thumbnailURL: thumbnailURL)
            } else {
                StabilizedLinkCompactRow(url: url, metadata: metadata)
                    .onAppear {
                        // Defer state updates to prevent AttributeGraph cycles
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_000_000)
                            guard metadata == nil else { return }
                            loadMetadata()
                        }
                    }
                    .onDisappear {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_000_000)
                            MetadataProviderManager.shared.cancelProvider(for: url)
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .trackLayoutShifts(
            id: "linkpreview-\(url.absoluteString.hashValue)", componentType: "LinkPreview")
    }

    /// Fetches the page's own title and thumbnail for a link the server sent
    /// no card for. The result only fills the compact row; it never resizes it.
    private func loadMetadata() {
        guard retryCount <= maxRetries else { return }
        MetadataProviderManager.shared.startFetchingMetadata(for: url) { metadata, error in
            Task { @MainActor in
                if let error = error {
                    if self.retryCount < self.maxRetries && self.isTransientError(error) {
                        self.retryCount += 1
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                        self.loadMetadata()
                    }
                    return
                }
                if let metadata = metadata {
                    self.metadata = metadata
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

// MARK: - Supporting Views

/// Height of the image area of a link card. Fixed, so the card is the same
/// size before, during and after the image loads.
private let linkPreviewImageHeight: CGFloat = 180

private func linkPreviewHost(_ url: URL) -> String {
    url.host?.replacingOccurrences(of: "www.", with: "") ?? "Link"
}

/// A card drawn from the server's own card data. Its text comes only from the
/// post, so its height is known on first layout.
private struct StabilizedLinkCardView: View {
    let url: URL
    let title: String?
    let description: String?
    let thumbnailURL: URL?

    var body: some View {
        Button {
            HapticEngine.tap.trigger()
            UIApplication.shared.open(url)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                if let thumbnailURL = thumbnailURL {
                    image(thumbnailURL)
                }

                VStack(alignment: .leading, spacing: 4) {
                    if let title = title, !title.isEmpty, title != url.host {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .foregroundColor(.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let description = description, !description.isEmpty {
                        Text(description)
                            .font(.footnote)
                            .lineLimit(2)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 4) {
                        Image(systemName: "link")
                            .font(.caption2)
                        Text(linkPreviewHost(url))
                            .font(.caption)
                            .lineLimit(1)
                    }
                    .foregroundColor(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
                    .fill(AppTheme.raised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
                    .stroke(Color(.separator).opacity(0.3), lineWidth: 1)
            )
            .clipShape(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
            )
        }
        .buttonStyle(LinkPreviewPressStyle())
    }

    private func image(_ imageURL: URL) -> some View {
        // The grey block takes the proposed width and the fixed height; the
        // image is drawn over it, so its own size never reaches layout.
        Color(.systemGray6)
            .frame(maxWidth: .infinity)
            .frame(height: linkPreviewImageHeight)
            .overlay(
                CachedAsyncImage(
                    url: imageURL, priority: .high,
                    onImageLoad: { _ in LinkCardImageLog.record(imageURL, "loaded") }
                ) { image in
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } placeholder: {
                    Color(.systemGray6)
                }
            )
            .clipped()
    }
}

/// The one-line row for a link the server sent no card for. Always the same
/// height: it shows the domain at once, and the page title and thumbnail
/// replace the placeholder in place if the device manages to fetch them.
private struct StabilizedLinkCompactRow: View {
    let url: URL
    let metadata: LPLinkMetadata?

    @State private var thumbnail: UIImage?
    @State private var thumbnailIsIcon = false
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 64

    private var title: String {
        if let title = metadata?.title, !title.isEmpty { return title }
        return linkPreviewHost(url)
    }

    var body: some View {
        Button {
            HapticEngine.tap.trigger()
            UIApplication.shared.open(url)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Color(.systemGray6)
                    if let thumbnail = thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: thumbnailIsIcon ? .fit : .fill)
                            .padding(thumbnailIsIcon ? 8 : 0)
                    } else {
                        Image(systemName: "link")
                            .foregroundColor(.secondary)
                    }
                }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .foregroundColor(.primary)

                    Text(linkPreviewHost(url))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .frame(height: rowHeight)
            .background(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
                    .fill(AppTheme.raised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
                    .stroke(Color(.separator).opacity(0.3), lineWidth: 0.5)
            )
            .clipShape(
                RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous)
            )
        }
        .buttonStyle(LinkPreviewPressStyle())
        .onChange(of: metadata == nil, initial: true) { _, _ in
            loadThumbnail()
        }
    }

    private func loadThumbnail() {
        guard thumbnail == nil, let metadata = metadata else { return }
        let isIcon = metadata.imageProvider == nil
        guard let provider = metadata.imageProvider ?? metadata.iconProvider else { return }
        provider.loadObject(ofClass: UIImage.self) { image, _ in
            guard let image = image as? UIImage else { return }
            Task { @MainActor in
                self.thumbnailIsIcon = isIcon
                self.thumbnail = image
            }
        }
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

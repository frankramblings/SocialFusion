import SwiftUI

/// Container view for media with STABLE height to prevent layout shifts.
/// Height is computed ONCE from the attachment's stableAspectRatio, never changed after load.
/// This prevents reflow caused by async image/video loading.
struct MediaContainerView: View {
  let attachment: Post.Attachment
  let snapshotAspectRatio: CGFloat?  // From snapshot (if available)
  let maxHeight: CGFloat
  let cornerRadius: CGFloat
  let onTap: () -> Void

  @Namespace private var mediaNamespace

  /// Stable aspect ratio computed ONCE at init time.
  /// Uses: snapshotAspectRatio > attachment.aspectRatio > URL inference > 3:2 default
  private let stableAspectRatio: CGFloat
  /// True when the ratio is the 3:2 default; the image then fills the frame.
  private let ratioIsGuess: Bool

  init(
    attachment: Post.Attachment,
    aspectRatio: CGFloat?,  // This is the snapshot aspect ratio
    maxHeight: CGFloat = 600,
    cornerRadius: CGFloat = 8,
    onTap: @escaping () -> Void = {}
  ) {
    self.attachment = attachment
    self.snapshotAspectRatio = aspectRatio
    self.maxHeight = maxHeight
    self.cornerRadius = cornerRadius
    self.onTap = onTap

    // Compute stable aspect ratio ONCE at init time
    // Order: snapshot > attachment dimensions > URL inference > default
    let layout = MediaLayoutMemo.shared.layout(for: attachment, snapshotRatio: aspectRatio)
    self.stableAspectRatio = layout.ratio
    self.ratioIsGuess = layout.isGuess
  }

  var body: some View {
    GeometryReader { geometry in
      let width = geometry.size.width
      // Height is ALWAYS computed from stableAspectRatio, never from loaded image size
      let reservedHeight = min(width / stableAspectRatio, maxHeight)

      // Always render media in the reserved space (no conditional based on aspectRatio)
      SmartMediaView(
        attachment: attachment,
        contentMode: .fit,
        maxWidth: width,
        maxHeight: reservedHeight,
        cornerRadius: cornerRadius,
        heroID: "media-\(attachment.id)",
        mediaNamespace: mediaNamespace,
        stableAspectRatio: stableAspectRatio,  // Pass stable ratio to prevent internal layout changes
        cropsToLayoutRatio: ratioIsGuess,
        onTap: onTap
      )
      .frame(width: width, height: reservedHeight)
    }
    // Use fixed frame height based on stable aspect ratio
    // This is computed using aspectRatio modifier which GeometryReader will fill
    .aspectRatio(stableAspectRatio, contentMode: .fit)
    .frame(maxHeight: maxHeight)
    .clipped()
    // DEBUG: Track layout shifts for media containers
    .trackLayoutShifts(id: "media-\(attachment.id)", componentType: "MediaContainer")
  }
}

/// The aspect ratio each media item was first laid out with, kept until the
/// app quits. Dimensions that arrive later (a size probe, a layout snapshot,
/// the loaded image) must not resize a row that has already been placed:
/// that moves every post below it. A guessed ratio is cropped to fill, and
/// the dimension cache makes the next launch start from the real one.
final class MediaLayoutMemo {
  static let shared = MediaLayoutMemo()

  struct Layout {
    let ratio: CGFloat
    let isGuess: Bool
  }

  private var layouts: [String: Layout] = [:]
  private let lock = NSLock()

  func layout(for attachment: Post.Attachment, snapshotRatio: CGFloat? = nil) -> Layout {
    lock.lock()
    defer { lock.unlock() }
    if let known = layouts[attachment.url] { return known }

    let layout: Layout
    if let payload = attachment.aspectRatio, payload > 0 {
      layout = Layout(ratio: CGFloat(payload), isGuess: false)
    } else if let snapshot = snapshotRatio, snapshot > 0 {
      layout = Layout(ratio: snapshot, isGuess: false)
    } else if let cached = Self.cachedRatio(for: attachment.url), cached > 0 {
      layout = Layout(ratio: cached, isGuess: false)
    } else {
      let fallback = attachment.stableAspectRatio
      layout = Layout(
        ratio: fallback, isGuess: fallback == Post.Attachment.defaultAspectRatio)
    }
    layouts[attachment.url] = layout
    return layout
  }

  private static func cachedRatio(for url: String) -> CGFloat? {
    guard Thread.isMainThread else { return nil }
    return MainActor.assumeIsolated { MediaDimensionCache.shared.getAspectRatio(for: url) }
  }
}

/// Grid container for multiple media items with stable layout
struct MediaGridContainerView: View {
  let attachments: [Post.Attachment]
  let mediaBlocks: [MediaBlockSnapshot]
  let maxHeight: CGFloat
  let onMediaTap: (Post.Attachment) -> Void
  
  @EnvironmentObject private var mediaCoordinator: FullscreenMediaCoordinator
  @Namespace private var mediaNamespace
  
  var body: some View {
    Group {
      switch attachments.count {
      case 0:
        EmptyView()
      case 1:
        if let block = mediaBlocks.first {
          MediaContainerView(
            attachment: attachments[0],
            aspectRatio: block.aspectRatio,
            maxHeight: maxHeight,
            onTap: {
              mediaCoordinator.present(
                media: attachments[0],
                allMedia: attachments,
                showAltTextInitially: false,
                mediaNamespace: mediaNamespace,
                thumbnailFrames: [:]
              )
            }
          )
        }
      case 2...4:
        // Multi-image grid with stable heights
        MultiImageStableGrid(
          attachments: attachments,
          mediaBlocks: mediaBlocks,
          mediaNamespace: mediaNamespace,
          isFullscreenPresented: mediaCoordinator.showFullscreen,
          selectedAttachmentID: mediaCoordinator.selectedMedia?.id,
          onTap: { att in
            mediaCoordinator.present(
              media: att,
              allMedia: attachments,
              showAltTextInitially: false,
              mediaNamespace: mediaNamespace,
              thumbnailFrames: [:]
            )
          },
          onAltTap: { att in
            mediaCoordinator.present(
              media: att,
              allMedia: attachments,
              showAltTextInitially: true,
              mediaNamespace: mediaNamespace,
              thumbnailFrames: [:]
            )
          }
        )
      default:
        MultiImageStableGrid(
          attachments: Array(attachments.prefix(4)),
          mediaBlocks: Array(mediaBlocks.prefix(4)),
          mediaNamespace: mediaNamespace,
          isFullscreenPresented: mediaCoordinator.showFullscreen,
          selectedAttachmentID: mediaCoordinator.selectedMedia?.id,
          onTap: { att in
            mediaCoordinator.present(
              media: att,
              allMedia: attachments,
              showAltTextInitially: false,
              mediaNamespace: mediaNamespace,
              thumbnailFrames: [:]
            )
          },
          onAltTap: { att in
            mediaCoordinator.present(
              media: att,
              allMedia: attachments,
              showAltTextInitially: true,
              mediaNamespace: mediaNamespace,
              thumbnailFrames: [:]
            )
          },
          extraCount: attachments.count - 4
        )
      }
    }
  }
}

/// Stable multi-image grid that doesn't reflow
private struct MultiImageStableGrid: View {
  let attachments: [Post.Attachment]
  let mediaBlocks: [MediaBlockSnapshot]
  let mediaNamespace: Namespace.ID
  let isFullscreenPresented: Bool
  let selectedAttachmentID: String?
  let onTap: (Post.Attachment) -> Void
  var onAltTap: ((Post.Attachment) -> Void)? = nil
  var extraCount: Int = 0

  private let gridSize: CGFloat = 150
  private let spacing: CGFloat = 4

  var body: some View {
    HStack {
      Spacer()

      LazyVGrid(
        columns: [
          GridItem(.flexible(), spacing: spacing),
          GridItem(.flexible()),
        ],
        spacing: spacing
      ) {
        ForEach(Array(attachments.enumerated()), id: \.element.id) { index, attachment in
          if index < mediaBlocks.count {
            let block = mediaBlocks[index]
            StableGridImageView(
              attachment: attachment,
              aspectRatio: block.aspectRatio,
              gridSize: gridSize,
              mediaNamespace: mediaNamespace,
              isFullscreenPresented: isFullscreenPresented,
              selectedAttachmentID: selectedAttachmentID,
              onTap: onTap,
              onAltTap: onAltTap,
              extraCount: extraCount,
              isLast: attachment.id == attachments.last?.id
            )
          }
        }
      }
      .frame(maxWidth: gridSize * 2 + spacing)

      Spacer()
    }
    .frame(maxWidth: .infinity)
  }
}

/// Stable grid image view with fixed size
private struct StableGridImageView: View {
  let attachment: Post.Attachment
  let aspectRatio: CGFloat?
  let gridSize: CGFloat
  let mediaNamespace: Namespace.ID
  let isFullscreenPresented: Bool
  let selectedAttachmentID: String?
  let onTap: (Post.Attachment) -> Void
  var onAltTap: ((Post.Attachment) -> Void)? = nil
  let extraCount: Int
  let isLast: Bool
  
  var body: some View {
    ZStack(alignment: .bottomTrailing) {
      if aspectRatio != nil {
        // Grid items have fixed size, but pass stableAspectRatio for internal rendering consistency
        SmartMediaView(
          attachment: attachment,
          contentMode: .fill,
          maxWidth: gridSize,
          maxHeight: gridSize,
          cornerRadius: 8,
          heroID: "media-\(attachment.id)",
          mediaNamespace: mediaNamespace,
          stableAspectRatio: attachment.stableAspectRatio,
          onTap: { onTap(attachment) }
        )
        .frame(width: gridSize, height: gridSize)
        .clipped()
      } else {
        // Placeholder — systemGray6 adapts cleanly to dark mode.
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(Color(.systemGray6))
          .frame(width: gridSize, height: gridSize)
          .overlay(ProgressView().scaleEffect(0.8))
      }
      
      if let alt = attachment.altText, !alt.isEmpty {
        // No tap handler: the badge sits in the ZStack and lets taps
        // fall through to the SmartMediaView underneath, which opens
        // fullscreen — where the alt text can be revealed via the
        // info button. An empty onTapGesture here would consume the
        // tap and the badge would feel broken.
        AltTextBadge()
          .padding(4)
          .allowsHitTesting(false)
      }

      if extraCount > 0 && isLast {
        Rectangle()
          .fill(Color.black.opacity(0.7))
          .frame(width: gridSize, height: gridSize)
          .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
          .overlay(
            Text("+\(extraCount)")
              .font(.title2)
              .fontWeight(.semibold)
              .foregroundColor(.white)
          )
          .accessibilityHidden(true)
      }
    }
  }
}

/// Helper badge for alt text indication. Sits as an overlay on media; forces
/// dark color scheme so the white-on-black reads cleanly against any photo.
private struct AltTextBadge: View {
  var body: some View {
    HStack(spacing: 5) {
      Image(systemName: "text.bubble.fill")
        .font(.system(size: 11, weight: .semibold))
      Text("ALT")
        .font(.system(size: 12, weight: .bold))
    }
    .foregroundColor(.white)
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .background(
      Capsule()
        .fill(Color.black.opacity(0.35))
        .overlay(
          Capsule()
            .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5)
        )
    )
    .shadow(color: Color.black.opacity(0.4), radius: 3, x: 0, y: 1.5)
    .environment(\.colorScheme, .dark)
    .accessibilityLabel("Has image description")
    .accessibilityHint("This image includes alt text for screen readers")
  }
}

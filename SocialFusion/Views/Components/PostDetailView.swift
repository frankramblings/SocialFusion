import Foundation
import SwiftUI
import UIKit

// MARK: - Conditional Modifiers

/// Modifier that conditionally applies clipShape
private struct ConditionalClipShapeModifier: ViewModifier {
    let shouldClip: Bool

    func body(content: Content) -> some View {
        if shouldClip {
            content.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            content
        }
    }
}

/// Tracks the height of the 'selected post + below' block so the thread
/// view can add only as much trailing padding as it needs for the selected
/// post to reach the top of the viewport on initial scroll. Replaces the
/// old magic 400pt spacer with a measured, dynamic value.
private struct SelectedAndBelowHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - Main Post Detail View

/// Post detail view with Ivory-inspired visual hierarchy
struct PostDetailView: View {
    @ObservedObject private var threadTranslation = ThreadTranslationCoordinator.shared
    @ObservedObject var viewModel: PostViewModel
    let focusReplyComposer: Bool
    @EnvironmentObject var serviceManager: SocialServiceManager
    @EnvironmentObject var navigationEnvironment: PostNavigationEnvironment

    // Thread state management
    @State private var parentPosts: [Post] = []
    @State private var replyPosts: [Post] = []
    @State private var isLoadingThread: Bool = false
    @State private var threadError: Error?
    @State private var hasLoadedInitialThread: Bool = false
    @State private var activeReplyPost: Post?

    // Reply composer state
    @State private var isReplying: Bool = false
    @State private var isQuickReplyActive: Bool = false
    @State private var replyingToPost: Post? = nil
    @State private var quotingToPost: Post? = nil
    @State private var inlineReplyText: String = ""
    @State private var shareAsImageViewModel: ShareAsImageViewModel? = nil
    @State private var showShareAsImageSheet = false
    @State private var isSendingQuickReply: Bool = false
    @State private var quickReplyErrorMessage: String?
    @State private var showQuickReplyError: Bool = false
    @State private var selectedReplyAccountId: String?
    @FocusState private var isInlineReplyFocused: Bool

    // Reply loading state
    @State private var isLoadingReplies: Bool = false
    @State private var repliesError: Error?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // UI state
    @State private var hasScrolledToSelectedPost: Bool = false
    @State private var didInitialJump: Bool = false
    @State private var showParentIndicator: Bool = false
    @State private var scrollOffset: CGFloat = 0
    @State private var measuredTopInset: CGFloat = 0
    @State private var pendingInitialScrollTask: Task<Void, Never>?
    @State private var anchorReady: Bool = false
    @State private var isInitialPositioned: Bool = false
    @State private var scrollTargetID: String? = nil
    @State private var scrollTrigger: Int = 0
    @State private var selectedAndBelowHeight: CGFloat = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    // Thread scroll position keys
    private let selectedPostScrollID = "selected-post"
    private let topScrollID = "top-anchor"

    // Date formatter for detailed timestamp. Routes through
    // SharedFormatters so the formatter is allocated once for the
    // app, not per-view-instance (SwiftUI re-creates view structs
    // constantly).
    private var dateFormatter: DateFormatter { SharedFormatters.detailedDateTime }

    // Platform color via SocialPlatform.swiftUIColor (canonical hex
    // per 86a7ca5). Was hand-rolled RGB tuples that happened to
    // match the brand hex.
    private var platformColor: Color {
        let displayPost = viewModel.post.originalPost ?? viewModel.post
        return displayPost.platform.swiftUIColor
    }

    private func platformTint(for platform: SocialPlatform) -> Color {
        platform.swiftUIColor
    }

    init(viewModel: PostViewModel, focusReplyComposer: Bool = false) {
        self.viewModel = viewModel
        self.focusReplyComposer = focusReplyComposer
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                // Main content with ScrollViewReader for auto-scroll
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            threadContentView(
                                topInset: geometry.safeAreaInsets.top,
                                viewportHeight: geometry.size.height
                            )
                        }
                        .opacity(isInitialPositioned ? 1 : 0)
                    }
                    .background(alignment: .topLeading) {
                        if !parentPosts.isEmpty {
                            // Subtle thread continuation line hints at history above.
                            // Uses Color.secondary so the gradient adapts to dark
                            // mode (was Color.gray.opacity which reads brown-tinted).
                            LinearGradient(
                                colors: [
                                    Color.secondary.opacity(0.18),
                                    Color.secondary.opacity(0.08),
                                    Color.clear,
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(width: 2, height: 80)
                            .clipShape(Capsule())
                            .padding(.leading, 30)  // Perfectly centered in the 60pt column
                            .padding(.top, geometry.safeAreaInsets.top + 10)
                            .allowsHitTesting(false)
                        }
                    }
                    .background(
                        // Scroll offset tracking for the parent posts indicator
                        GeometryReader { geometry in
                            Color.clear
                                .preference(
                                    key: ScrollOffsetPreferenceKey.self,
                                    value: geometry.frame(in: .named("scrollView")).minY)
                        }
                    )
                    .coordinateSpace(name: "scrollView")
                    .onPreferenceChange(ScrollOffsetPreferenceKey.self) { offset in
                        Task { @MainActor in
                            updateScrollState(offset: offset)
                        }
                    }
                    .onChange(of: scrollTrigger) { _, _ in
                        if let targetID = scrollTargetID {
                            // Reduce-motion users land at the target
                            // without the smoothing ease — the scroll
                            // destination change is the user-visible
                            // signal, not the animation curve.
                            if reduceMotion {
                                proxy.scrollTo(targetID, anchor: .top)
                            } else {
                                withAnimation(.easeInOut(duration: 0.1)) {
                                    proxy.scrollTo(targetID, anchor: .top)
                                }
                            }
                        }
                    }
                    .onAppear {
                        loadThreadContext()
                    }
                }

                // Parent posts indicator (liquid glass)
                if showParentIndicator && !parentPosts.isEmpty {
                    VStack {
                        HStack {
                            Spacer()
                            parentPostsIndicator()
                            Spacer()
                        }
                        Spacer()
                    }
                    .padding(.top, 20)
                    .allowsHitTesting(true)
                }
            }
            .sheet(isPresented: $isReplying) {
                ComposeView(replyingTo: activeReplyPost ?? viewModel.post)
                    .environmentObject(serviceManager)
            }
        }
        .safeAreaInset(edge: .bottom) {
            inlineReplyBar
        }
        .background(AppTheme.surface.ignoresSafeArea())
        .background(postDetailKeyboardShortcuts)
        .toolbarBackground(.clear, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    postMenuItems
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.body.weight(.medium))
                        .foregroundColor(.primary)
                        .padding(8)
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel("Post actions")
                .accessibilityHint("Opens a menu with Open in Browser, Copy Link, Share, Share as Image, and Report Post.")
            }
        }
        .alert("Reply Couldn't Send", isPresented: $showQuickReplyError) {
            Button("OK", role: .cancel) {
                showQuickReplyError = false
            }
        } message: {
            Text(quickReplyErrorMessage ?? "Something went wrong while sending your reply.")
        }
        .sheet(item: $replyingToPost) { post in
            ComposeView(replyingTo: post)
                .environmentObject(serviceManager)
        }
        .sheet(item: $quotingToPost) { post in
            ComposeView(quotingTo: post)
                .environmentObject(serviceManager)
        }
        .sheet(isPresented: $showShareAsImageSheet) {
            if let viewModel = shareAsImageViewModel {
                ShareAsImageSheet(viewModel: viewModel)
            }
        }
        .onDisappear { threadTranslation.active = false }
        .onAppear {
            if focusReplyComposer && !isQuickReplyActive {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    activateQuickReply(for: viewModel.post, prefill: true)
                }
            }

            if FeatureFlagManager.isEnabled(.postActionsV2) {
                serviceManager.postActionStore.ensureState(for: viewModel.post)
                serviceManager.postActionCoordinator.refreshIfStale(for: viewModel.post)
            }
        }
        .onChange(of: inlineReplyRemaining) { oldValue, newValue in
            // Mirror the compose-view haptic vocabulary on the inline
            // quick-reply counter: tactile callout the moment a
            // threshold is *crossed*, so the user feels it without
            // looking at the count. Going back under stays silent —
            // the warning channel is for "watch out", not "you're ok now."
            if oldValue >= 0 && newValue < 0 {
                HapticEngine.warning.trigger()
            } else if oldValue >= 50 && newValue < 50 {
                HapticEngine.selection.trigger()
            }
        }
    }

    // MARK: - Thread Content View

    @ViewBuilder
    private func threadContentView(topInset: CGFloat, viewportHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 1. Initial Top Spacer (ensures clearance for transparent header)
            Color.clear
                .frame(height: topInset + 20)
                .id(topScrollID)

            // 2. Parent posts
            if !parentPosts.isEmpty {
                ForEach(Array(parentPosts.enumerated()), id: \.offset) { index, post in
                    NavigationLink(
                        destination:
                            PostDetailView(
                                viewModel: PostViewModel(
                                    post: post, serviceManager: serviceManager),
                                focusReplyComposer: false
                            )
                            .environmentObject(serviceManager)
                            .environmentObject(navigationEnvironment)
                    ) {
                        PostRow(
                            post: post,
                            rowType: .parent,
                            isLastParent: false,
                            showThreadLine: true,
                            onPostTap: { _ in },
                            onReply: { handleAction(.reply, for: post) },
                            onRepost: { handleAction(.repost, for: post) },
                            onLike: { handleAction(.like, for: post) },
                            onQuote: { handleAction(.quote, for: post) },
                            onShare: { handleAction(.share, for: post) },
                            postActionStore: serviceManager.postActionStore,
                            postActionCoordinator: serviceManager.postActionCoordinator
                        )
                    }
                    .buttonStyle(.plain)

                    // Note: No Dividers between connected thread items for a continuous look
                }
            }

            // 3-5. Selected post + replies header + reply posts —
            // wrapped in a measured container so the end-of-thread spacer
            // (item 6) can size dynamically rather than padding a fixed
            // 400pt that's either too much (short threads) or pointless
            // (long threads).
            VStack(alignment: .leading, spacing: 0) {
                // 3. Selected post section
                VStack(alignment: .leading, spacing: 0) {
                // Selected post content
                SelectedPostView(
                    post: viewModel.post,
                    showThreadLine: !parentPosts.isEmpty || !replyPosts.isEmpty,
                    dateFormatter: dateFormatter
                )
                .id(selectedPostScrollID)
                .onAppear {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 10_000_000)  // 0.01s delay to prevent AttributeGraph cycles
                        anchorReady = true
                    }
                }
                .layoutPriority(1000)

                // Action bar
                PostActionBarWithViewModel(
                    viewModel: viewModel,
                    isReplying: isReplying,
                    onReply: { handleAction(.reply) },
                    onRepost: { handleAction(.repost) },
                    onLike: { handleAction(.like) },
                    onShare: { handleAction(.share) },
                    onQuote: { handleAction(.quote) },
                    postActionStore: serviceManager.postActionStore,
                    postActionCoordinator: serviceManager.postActionCoordinator
                )
                .padding(.leading, 60)
                .padding(.trailing, 16)
                .padding(.top, 2)  // Reduced to close gap
                .padding(.bottom, 2)

                // Full timestamp and client attribution
                HStack(spacing: 8) {
                    Text(dateFormatter.string(from: viewModel.post.createdAt))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    
                    // Client/app attribution (e.g., "Ivory for Mac", "IceCubes for iOS")
                    // Only show for Mastodon posts (Bluesky doesn't provide this info in API)
                    // For boosts, show the originalPost's clientName (the actual content)
                    if viewModel.post.platform == .mastodon {
                        // Check originalPost first (for boosts), then fall back to wrapper post
                        let clientName = viewModel.post.originalPost?.clientName ?? viewModel.post.clientName
                        if let clientName = clientName,
                           !clientName.isEmpty,
                           clientName.trimmingCharacters(in: .whitespaces).count > 0 {
                            HStack(spacing: 4) {
                                Image(systemName: "globe")
                                    .font(.caption2)
                                    .foregroundColor(.secondary.opacity(0.7))
                                Text(clientName)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    
                    Spacer()
                }
                .padding(.leading, 60)
                .padding(.bottom, 12)

                Divider()
            }

            // 4. Replies header
            if !replyPosts.isEmpty {
                HStack {
                    Text("Replies")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.secondary)
                        .textCase(.uppercase)
                        .tracking(0.5)
                    Spacer()
                }
                .padding(.leading, 60)
                .padding(.vertical, 14)
                .background(Color.primary.opacity(0.03))

                Divider()
            }

            // 5. Reply posts
            if !replyPosts.isEmpty {
                ForEach(Array(replyPosts.enumerated()), id: \.offset) { index, post in
                    let isLastReply = index == replyPosts.count - 1
                    let isDeepReply = post.inReplyToID != nil && post.inReplyToID != viewModel.post.id

                    NavigationLink(
                        destination:
                            PostDetailView(
                                viewModel: PostViewModel(
                                    post: post, serviceManager: serviceManager),
                                focusReplyComposer: false
                            )
                            .environmentObject(serviceManager)
                            .environmentObject(navigationEnvironment)
                    ) {
                        PostRow(
                            post: post,
                            rowType: .reply,
                            isLastParent: false,
                            showThreadLine: true,
                            onPostTap: { _ in },
                            onReply: { handleAction(.reply, for: post) },
                            onRepost: { handleAction(.repost, for: post) },
                            onLike: { handleAction(.like, for: post) },
                            onQuote: { handleAction(.quote, for: post) },
                            onShare: { handleAction(.share, for: post) },
                            postActionStore: serviceManager.postActionStore,
                            postActionCoordinator: serviceManager.postActionCoordinator
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, isDeepReply ? 12 : 0)
                    .overlay(alignment: .leading) {
                        if isDeepReply {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(post.platform.swiftUIColor.opacity(0.4))
                                .frame(width: 2)
                                .padding(.vertical, 8)
                        }
                    }

                    if !isLastReply {
                        Divider()
                            .padding(.leading, isDeepReply ? 72 : 60)
                            .padding(.trailing, 16)
                    }
                }
            }
            }
            // Measure the height of the selected post + replies block so
            // the trailing spacer below can be sized just-enough.
            .background(
                GeometryReader { measureGeo in
                    Color.clear.preference(
                        key: SelectedAndBelowHeightKey.self,
                        value: measureGeo.size.height
                    )
                }
            )
            .onPreferenceChange(SelectedAndBelowHeightKey.self) { newHeight in
                selectedAndBelowHeight = newHeight
            }

            // 6. End-of-thread spacer — dynamic.
            // Sized so that the selected post can scroll to the top of the
            // viewport on initial render even when there are few or no
            // replies, without the magic 400pt overshoot that produced the
            // weird empty gap below short threads. When the thread is long
            // enough that replies already fill the viewport, this collapses
            // to zero and the user just scrolls naturally.
            Color.clear.frame(height: max(0, viewportHeight - selectedAndBelowHeight))
        }
    }

    // MARK: - Inline Reply Composer

    @ViewBuilder
    /// Cmd+R triggers the reply action — same mnemonic as Mail and as
    /// the Fused conversation view. Hidden zero-size button so the
    /// shortcut is discoverable in the system menu without putting
    /// duplicate UI in the toolbar.
    private var postDetailKeyboardShortcuts: some View {
        Button("Reply") {
            handleAction(.reply)
        }
        .keyboardShortcut("r", modifiers: .command)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var inlineReplyBar: some View {
        if let replyTarget = activeReplyPost,
            isQuickReplyActive,
            !isReplying
        {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    quickReplyAccountMenu(for: replyTarget.platform)

                    Spacer()

                    Text("\(inlineReplyRemaining)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundColor(
                            inlineReplyRemaining < 0
                                ? .red
                                : (inlineReplyRemaining < 50 ? .orange : .secondary)
                        )
                        .contentTransition(.numericText(value: Double(inlineReplyRemaining)))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: inlineReplyRemaining)

                    Button {
                        HapticEngine.tap.trigger()
                        openFullComposer(for: replyTarget)
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                            .padding(8)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color(.secondarySystemBackground))
                            )
                    }
                    .accessibilityLabel("Open full composer")
                    .accessibilityHint("Switches to the full composer with this reply")

                    Button {
                        HapticEngine.tap.trigger()
                        resetQuickReplyState()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Dismiss quick reply")
                }

                HStack(alignment: .center, spacing: 10) {
                    TextField(
                        "Reply to @\(replyTarget.authorUsername)…",
                        text: $inlineReplyText,
                        axis: .vertical
                    )
                    .focused($isInlineReplyFocused)
                    .lineLimit(1...4)
                    .submitLabel(.send)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color(.systemGray6))
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                            )
                    )
                    .onSubmit {
                        if canSendInlineReply {
                            sendInlineReply()
                        }
                    }

                    Button {
                        HapticEngine.tap.trigger()
                        sendInlineReply()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(
                                    canSendInlineReply
                                        ? AnyShapeStyle(platformTint(for: replyTarget.platform).gradient)
                                        : AnyShapeStyle(Color(.systemGray4))
                                )
                                .frame(width: 36, height: 36)
                                .shadow(
                                    color: canSendInlineReply
                                        ? platformTint(for: replyTarget.platform).opacity(0.3)
                                        : .clear,
                                    radius: 6,
                                    x: 0,
                                    y: 2
                                )

                            if isSendingQuickReply {
                                ProgressView()
                                    .scaleEffect(0.7)
                                    .tint(.white)
                            } else {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(.white)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                        }
                        .scaleEffect(canSendInlineReply ? 1.0 : 0.92)
                        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.78), value: canSendInlineReply)
                        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.78), value: isSendingQuickReply)
                        // 36pt visible, 44pt hit area — same recipe as
                        // the chat send button and other primary
                        // affordances in the app.
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSendInlineReply || isSendingQuickReply)
                    .accessibilityLabel(isSendingQuickReply ? "Sending reply" : "Send reply")
                    .accessibilityHint(canSendInlineReply
                                       ? "Posts your reply"
                                       : "Add text or stay under the character limit to enable")
                }
            }
            .padding(12)
            // Solid container fallback for Reduce Transparency. The
            // quick-reply card floats over the timeline, so without
            // this users with the setting on see post text bleed
            // through.
            .background(reduceTransparency
                        ? AnyShapeStyle(Color(.secondarySystemBackground))
                        : AnyShapeStyle(.ultraThinMaterial))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 4)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        } else {
            EmptyView()
        }
    }

    @ViewBuilder
    private func quickReplyAccountMenu(for platform: SocialPlatform) -> some View {
        let accounts = replyAccounts(for: platform)

        if accounts.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.orange.gradient)
                    .symbolRenderingMode(.hierarchical)
                Text("Add \(platform.rawValue.capitalized) account")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(Color.orange.opacity(0.12))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.orange.opacity(0.22), lineWidth: 0.5)
                    )
            )
        } else if accounts.count == 1, let account = accounts.first {
            HStack(spacing: 6) {
                PlatformLogoBadge(platform: platform, size: 16, shadowEnabled: false)
                EmojiDisplayNameText(
                    account.displayName ?? account.username,
                    emojiMap: account.displayNameEmojiMap,
                    font: .caption,
                    fontWeight: .semibold,
                    foregroundColor: .primary,
                    lineLimit: 1
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color(.secondarySystemBackground))
            .clipShape(Capsule())
        } else {
            Menu {
                ForEach(accounts, id: \.id) { account in
                    Button {
                        selectedReplyAccountId = account.id
                    } label: {
                        HStack {
                            EmojiDisplayNameText(
                                account.displayName ?? account.username,
                                emojiMap: account.displayNameEmojiMap,
                                font: .body,
                                fontWeight: .regular,
                                foregroundColor: .primary,
                                lineLimit: 1
                            )
                            if selectedReplyAccountId == account.id {
                                Spacer()
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    PlatformLogoBadge(platform: platform, size: 16, shadowEnabled: false)
                    if let account = selectedReplyAccount(for: platform) {
                        EmojiDisplayNameText(
                            account.displayName ?? account.username,
                            emojiMap: account.displayNameEmojiMap,
                            font: .caption,
                            fontWeight: .semibold,
                            foregroundColor: .primary,
                            lineLimit: 1
                        )
                    } else {
                        Text("Select account")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color(.secondarySystemBackground))
                .clipShape(Capsule())
            }
        }
    }

    // MARK: - Menu Items

    @ViewBuilder
    private var postMenuItems: some View {
        Button(action: { threadTranslation.active.toggle() }) {
            Label(
                threadTranslation.active ? "Stop Translating Thread" : "Translate Thread",
                systemImage: "translate")
        }

        Divider()

        Button(action: { handleAction(.openInBrowser) }) {
            Label("Open in Browser", systemImage: "safari")
        }

        Button(action: { handleAction(.copyLink) }) {
            Label("Copy Link", systemImage: "doc.on.doc")
        }

        Button(action: { handleAction(.shareSheet) }) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        
        Button(action: { handleAction(.shareAsImage) }) {
            Label("Share as Image…", systemImage: "photo")
        }

        Divider()

        Button(role: .destructive, action: { handleAction(.report) }) {
            Label("Report Post", systemImage: "exclamationmark.bubble")
        }
    }

    // MARK: - Actions

    private func handleAction(_ action: PostAction, for post: Post? = nil) {
        let targetPost = post ?? viewModel.post

        switch action {
        case .reply:
            activateQuickReply(for: targetPost, prefill: true)
        case .repost:
            if FeatureFlagManager.isEnabled(.postActionsV2) {
                serviceManager.postActionStore.ensureState(for: targetPost)
                serviceManager.postActionCoordinator.toggleRepost(for: targetPost)
            } else {
                if targetPost.id == viewModel.post.id {
                    Task { viewModel.repost() }
                } else {
                    Task {
                        do {
                            _ = try await serviceManager.repost(post: targetPost)
                        } catch {
                            NSLog(
                                "📊 PostDetailView: Failed to repost: %@", error.localizedDescription
                            )
                        }
                    }
                }
            }
        case .like:
            if FeatureFlagManager.isEnabled(.postActionsV2) {
                serviceManager.postActionStore.ensureState(for: targetPost)
                serviceManager.postActionCoordinator.toggleLike(for: targetPost)
            } else {
                if targetPost.id == viewModel.post.id {
                    Task { viewModel.like() }
                } else {
                    Task {
                        do {
                            _ = try await serviceManager.like(post: targetPost)
                        } catch {
                            NSLog(
                                "📊 PostDetailView: Failed to like: %@", error.localizedDescription)
                        }
                    }
                }
            }
        case .share:
            sharePost(targetPost)
        case .shareAsImage:
            Task {
                await handleShareAsImage(for: targetPost)
            }
        case .quote:
            quotingToPost = targetPost
        case .follow:
            Task {
                await viewModel.followUser()
            }
        case .mute:
            Task {
                await viewModel.muteUser()
            }
        case .block:
            Task {
                await viewModel.blockUser()
            }
        case .addToList:
            // Handled via separate UI path
            break
        case .openInBrowser:
            viewModel.post.openInBrowser()
        case .copyLink:
            viewModel.post.copyLink()
        case .shareSheet:
            viewModel.post.presentShareSheet()
        case .report:
            viewModel.post.report(via: serviceManager)
        @unknown default:
            break
        }
    }

    private func sharePost(_ post: Post) {
        post.presentShareSheet()
    }
    
    private func handleShareAsImage(for post: Post) async {
        let isReply = post.inReplyToID != nil
        let shareViewModel = await MainActor.run { () -> ShareAsImageViewModel in
            let model = ShareAsImageViewModel(
                post: post,
                threadContext: nil,
                isReply: isReply
            )
            shareAsImageViewModel = model
            showShareAsImageSheet = true
            return model
        }

        // Fetch thread context in the background and refresh once available.
        if let threadContext = try? await serviceManager.fetchThreadContext(for: post) {
            await MainActor.run {
                shareViewModel.updateThreadContext(threadContext)
            }
        }
    }

    // MARK: - Reply Composer Helpers

    private var inlineReplyRemaining: Int {
        guard let target = activeReplyPost else { return 0 }
        let limit = target.platform == .mastodon ? 500 : 300
        return limit - inlineReplyText.count
    }

    private var canSendInlineReply: Bool {
        guard let target = activeReplyPost else { return false }
        let content = inlineReplyText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !content.isEmpty
            && inlineReplyRemaining >= 0
            && !isSendingQuickReply
            && selectedReplyAccount(for: target.platform) != nil
    }

    private func activateQuickReply(for post: Post, prefill: Bool = false) {
        // When replying to a boost/repost, reply to the original post instead
        let targetPost = post.isReposted ? (post.originalPost ?? post) : post
        activeReplyPost = targetPost
        hydrateReplyAccountSelection(for: targetPost.platform)
        if prefill && inlineReplyText.isEmpty {
            inlineReplyText = "@\(targetPost.authorUsername) "
        }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            isQuickReplyActive = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            isInlineReplyFocused = true
        }
    }

    private func openFullComposer(for post: Post) {
        // When replying to a boost/repost, reply to the original post instead
        let targetPost = post.isReposted ? (post.originalPost ?? post) : post
        activeReplyPost = targetPost
        isQuickReplyActive = false
        isReplying = true
    }

    private func replyAccounts(for platform: SocialPlatform) -> [SocialAccount] {
        switch platform {
        case .mastodon:
            return serviceManager.mastodonAccounts
        case .bluesky:
            return serviceManager.blueskyAccounts
        }
    }

    private func hydrateReplyAccountSelection(for platform: SocialPlatform) {
        let accounts = replyAccounts(for: platform)
        guard !accounts.isEmpty else { return }
        if let selectedReplyAccountId,
            accounts.contains(where: { $0.id == selectedReplyAccountId })
        {
            return
        }
        selectedReplyAccountId = accounts.first?.id
    }

    private func selectedReplyAccount(for platform: SocialPlatform) -> SocialAccount? {
        let accounts = replyAccounts(for: platform)
        if let selectedReplyAccountId,
            let match = accounts.first(where: { $0.id == selectedReplyAccountId })
        {
            return match
        }
        return accounts.first
    }

    private func resetQuickReplyState() {
        inlineReplyText = ""
        isSendingQuickReply = false
        isQuickReplyActive = false
        isInlineReplyFocused = false
        activeReplyPost = nil
    }

    private func sendInlineReply() {
        guard canSendInlineReply, let target = activeReplyPost else { return }
        guard let account = selectedReplyAccount(for: target.platform) else {
            quickReplyErrorMessage = "Add a \(target.platform.accessibilityLabel) account to reply."
            showQuickReplyError = true
            return
        }

        let content = inlineReplyText.trimmingCharacters(in: .whitespacesAndNewlines)
        isSendingQuickReply = true
        HapticEngine.tap.trigger()

        Task {
            do {
                _ = try await serviceManager.replyToPost(
                    target,
                    content: content,
                    accountOverride: account
                )
                await MainActor.run {
                    HapticEngine.success.trigger()

                    // Register reply success with PostActionCoordinator
                    if FeatureFlagManager.isEnabled(.postActionsV2) {
                        serviceManager.postActionCoordinator.registerReplySuccess(for: target)
                    }
                    
                    resetQuickReplyState()
                    if target.id == viewModel.post.id {
                        viewModel.replyCount += 1
                        viewModel.post.replyCount = viewModel.replyCount
                        viewModel.post.isReplied = true
                    }
                    loadReplies()
                }
            } catch {
                await MainActor.run {
                    HapticEngine.error.trigger()
                    isSendingQuickReply = false
                    quickReplyErrorMessage = error.localizedDescription
                    showQuickReplyError = true
                }
            }
        }
    }

    // MARK: - Thread Loading

    private func loadThreadContext() {
        guard !hasLoadedInitialThread else { return }
        NSLog("📊 PostDetailView: Loading thread context for post %@", viewModel.post.id)
        isLoadingThread = true
        threadError = nil

        Task {
            do {
                let context = try await serviceManager.fetchThreadContext(for: viewModel.post)
                await MainActor.run {
                    // Update the selected post if a more hydrated version is available
                    if let hydratedPost = context.mainPost {
                        self.viewModel.updatePost(hydratedPost)
                    }

                    self.parentPosts = context.ancestors
                    self.replyPosts = context.descendants
                    self.isLoadingThread = false
                    self.hasLoadedInitialThread = true
                    NSLog(
                        "📊 PostDetailView: Thread context loaded - %d ancestors, %d descendants",
                        context.ancestors.count, context.descendants.count)
                    finalizeInitialPositioning()
                }
            } catch {
                await MainActor.run {
                    NSLog(
                        "📊 PostDetailView: Failed to load thread context: %@",
                        error.localizedDescription)
                    self.threadError = error
                    self.isLoadingThread = false
                    // The content stays at opacity 0 until the thread has
                    // loaded and positioned. If the fetch fails, reveal the
                    // tapped post instead of leaving a blank screen.
                    self.isInitialPositioned = true
                }
            }
        }
    }

    private func finalizeInitialPositioning() {
        if !didInitialJump {
            scheduleInitialScroll(animated: false)
            didInitialJump = true
        }
    }

    private func performScrollToSelected(animated: Bool) {
        guard hasLoadedInitialThread, anchorReady else {
            scheduleInitialScroll(animated: animated, delay: 150_000_000)
            return
        }

        NSLog("📊 PostDetailView: Triggering scroll to selected post %@", viewModel.post.id)

        // Triple-trigger strategy via state changes to avoid direct proxy access
        scrollTargetID = selectedPostScrollID
        scrollTrigger += 1

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 50_000_000)
            scrollTrigger += 1

            try? await Task.sleep(nanoseconds: 150_000_000)
            scrollTrigger += 1

            // Finally reveal the view
            withAnimation(reduceMotion ? nil : .easeIn(duration: 0.2)) {
                isInitialPositioned = true
            }
            hasScrolledToSelectedPost = true
        }
    }

    private func scheduleInitialScroll(animated: Bool, delay: UInt64 = 60_000_000) {
        pendingInitialScrollTask?.cancel()
        pendingInitialScrollTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delay)
            performScrollToSelected(animated: animated)
        }
    }

    private func refreshThreadContext() {
        hasLoadedInitialThread = false
        hasScrolledToSelectedPost = false
        didInitialJump = false
        isInitialPositioned = false
        pendingInitialScrollTask?.cancel()
        parentPosts = []
        replyPosts = []
        loadThreadContext()
    }

    private func loadReplies() {
        guard !isLoadingReplies else { return }
        isLoadingReplies = true
        repliesError = nil
        Task {
            do {
                let context = try await serviceManager.fetchThreadContext(for: viewModel.post)
                await MainActor.run {
                    if let hydratedPost = context.mainPost {
                        self.viewModel.updatePost(hydratedPost)
                    }
                    self.replyPosts = context.descendants
                    self.isLoadingReplies = false
                }
            } catch {
                self.repliesError = error
                self.isLoadingReplies = false
            }
        }
    }

    private func updateScrollState(offset: CGFloat) {
        scrollOffset = offset
        let shouldShow = offset < -120 && !parentPosts.isEmpty
        if showParentIndicator != shouldShow {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                showParentIndicator = shouldShow
            }
        }
    }

    @ViewBuilder
    private func parentPostsIndicator() -> some View {
        Button(action: {
            HapticEngine.tap.trigger()
            scrollTargetID = topScrollID
            scrollTrigger += 1
            showParentIndicator = false
        }) {
            ZStack {
                Circle()
                    // Solid fallback for Reduce Transparency — the
                    // floating "scroll up to parents" chevron should
                    // stay a distinct shape over the timeline.
                    .fill(reduceTransparency
                          ? AnyShapeStyle(Color(.secondarySystemBackground))
                          : AnyShapeStyle(.ultraThinMaterial))
                    .frame(width: 44, height: 44)
                    .overlay(Circle().stroke(Color.primary.opacity(0.1), lineWidth: 0.5))
                Image(systemName: "chevron.up")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)
            }
        }
        .buttonStyle(.plain)
        .shadow(color: .black.opacity(0.1), radius: 8, x: 0, y: 4)
        // Reduce Motion drops the scale pop-in — opacity fade alone.
        .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
        .accessibilityLabel("Scroll to parent posts")
        .accessibilityHint("Returns to the top of the thread")
    }
}

// MARK: - Selected Post View (Ivory-style)

struct SelectedPostView: View {
    let post: Post
    let showThreadLine: Bool
    let dateFormatter: DateFormatter

    @EnvironmentObject var serviceManager: SocialServiceManager
    @Environment(\.colorScheme) private var colorScheme

    // Platform color via SocialPlatform.swiftUIColor.
    private var platformColor: Color { post.platform.swiftUIColor }

    // Thread line color — uses Color.secondary so it adapts to dark mode.
    // Color.gray.opacity reads as brown-tinted against dark backgrounds.
    private var threadLineColor: Color {
        Color.secondary.opacity(0.35)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                // Column 1: Unified Thread/Avatar Column (60pt)
                ZStack(alignment: .top) {
                    if showThreadLine {
                        Rectangle()
                            .fill(threadLineColor)
                            .frame(width: 2)
                            .padding(.top, -40)  // Ensure continuity from parent post
                    }

                    PostAuthorImageView(
                        authorProfilePictureURL: post.authorProfilePictureURL,
                        platform: post.platform,
                        authorName: post.authorName
                    )
                    .frame(width: 48, height: 48)
                    .background(AppTheme.surface)  // Solid punch-out
                    .clipShape(Circle())
                }
                .frame(width: 60)

                // Column 2: Content Column
                VStack(alignment: .leading, spacing: 2) {
                    EmojiDisplayNameText(
                        post.authorName,
                        emojiMap: post.authorEmojiMap,
                        font: .headline,
                        fontWeight: .bold,
                        foregroundColor: .primary,
                        lineLimit: 1
                    )

                    Text("@\(post.authorUsername)")
                        .font(.subheadline)
                        .foregroundColor(post.platform.swiftUIColor)
                        .lineLimit(1)
                }
                .padding(.top, 4)

                Spacer()
            }
            .padding(.horizontal, 0)
            .padding(.top, 8)
            .padding(.bottom, 12)

            // Post content section
            VStack(alignment: .leading, spacing: 12) {
                post.contentView(
                    lineLimit: nil,
                    showLinkPreview: true,
                    font: .body,
                    onQuotePostTap: { _ in },
                    allowTruncation: false
                )
                .frame(maxWidth: .infinity, alignment: .leading)

                if !post.attachments.isEmpty {
                    // Check if any attachment is a GIF - if so, use taller maxHeight
                    // Balance: Allow taller GIFs but still maintain reasonable bounds
                    let hasGIF = post.attachments.contains { $0.type == .animatedGIF }
                    // Use 75% of screen height for GIFs in detail view (more space than feed)
                    let mediaMaxHeight = hasGIF ? min(UIScreen.main.bounds.height * 0.75, 900) : 600
                    
                    UnifiedMediaGridView(
                        attachments: post.attachments,
                        maxHeight: mediaMaxHeight
                    )
                    .frame(maxWidth: .infinity)
                    // Apply clipShape but UnifiedMediaGridView/SmartMediaView handle aspect ratio properly
                    // This prevents overflow while allowing GIFs to display at their natural aspect ratio
                    .clipShape(RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous))
                }

                // Poll section
                if let poll = post.poll {
                    PostPollView(
                        poll: poll,
                        allowsVoting: true,
                        onVote: { optionIndexes in
                            Task {
                                do {
                                    try await serviceManager.voteInPoll(
                                        post: post, choices: optionIndexes)
                                } catch {
                                    DebugLog.verbose("Failed to vote in poll: \(error.localizedDescription)")
                                }
                            }
                        }
                    )
                    .padding(.vertical, 8)
                }
            }
            .padding(.leading, 60)
            .padding(.trailing, 16)
            .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}

// MARK: - Post Row Component

struct PostRow: View {
    let post: Post
    let rowType: PostRowType
    let isLastParent: Bool
    let showThreadLine: Bool
    let onPostTap: (Post) -> Void

    @EnvironmentObject var serviceManager: SocialServiceManager

    // Action bar support
    var onReply: (() -> Void)? = nil
    var onRepost: (() -> Void)? = nil
    var onLike: (() -> Void)? = nil
    var onQuote: (() -> Void)? = nil
    var onShare: (() -> Void)? = nil
    @ObservedObject var postActionStore: PostActionStore
    let postActionCoordinator: PostActionCoordinator?

    @Environment(\.colorScheme) private var colorScheme

    // Thread line color — uses Color.secondary so it adapts to dark mode.
    // Color.gray.opacity reads as brown-tinted against dark backgrounds.
    private var threadLineColor: Color {
        Color.secondary.opacity(0.35)
    }

    // Content styling
    private var contentFont: Font {
        switch rowType {
        case .parent, .reply:
            return .subheadline
        case .selected:
            return .title3
        }
    }

    private var profileImageSize: CGFloat {
        switch rowType {
        case .parent: return 32.0
        case .reply: return 36.0
        case .selected: return 48.0
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // Column 1: Unified Thread/Avatar Column (60pt)
            // ZStack is .top-aligned so the avatar sits at the top of its
            // column — matching the feed's top-left placement and how
            // Ivory / Ice Cubes / Indigo render thread rows. Previously
            // .center was making the avatar float to the vertical middle
            // of the entire post (text + media), which the user never
            // asked for and which reads as visually weird.
            ZStack(alignment: .top) {
                if showThreadLine {
                    Rectangle()
                        .fill(threadLineColor)
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                }

                PostAuthorImageView(
                    authorProfilePictureURL: post.authorProfilePictureURL,
                    platform: post.platform,
                    authorName: post.authorName
                )
                .frame(width: profileImageSize, height: profileImageSize)
                .background(AppTheme.surface)  // Punch-out — hides the thread line behind the avatar circle
                .clipShape(Circle())
                // Push the avatar down to line up with the author name in
                // the adjacent content column. The content VStack has
                // .padding(.vertical, 12) below, so the name's top edge
                // lives 12pt down from the row's top. We mirror that here.
                .padding(.top, 12)
            }
            .frame(width: 60)

            // Column 2: Content Column
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    HStack(spacing: 4) {
                        EmojiDisplayNameText(
                            post.authorName,
                            emojiMap: post.authorEmojiMap,
                            font: .subheadline,
                            fontWeight: .semibold,
                            foregroundColor: .primary,
                            lineLimit: 1
                        )

                        Text("@\(post.authorUsername)")
                            .font(.caption)
                            .foregroundColor(post.platform.swiftUIColor)
                            .lineLimit(1)
                    }

                    Spacer()

                    Text(post.createdAt.timeAgoDisplay())
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                }

                post.contentView(
                    lineLimit: nil,
                    showLinkPreview: true,
                    font: contentFont,
                    onQuotePostTap: { onPostTap($0) },
                    allowTruncation: false
                )
                .frame(maxWidth: .infinity, alignment: .leading)

                if !post.attachments.isEmpty {
                    UnifiedMediaGridView(
                        attachments: post.attachments,
                        maxHeight: 300
                    )
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: MediaConstants.CornerRadius.feed, style: .continuous))
                }

                // Poll section
                if let poll = post.poll {
                    PostPollView(
                        poll: poll,
                        allowsVoting: true,
                        onVote: { optionIndexes in
                            Task {
                                do {
                                    try await serviceManager.voteInPoll(
                                        post: post, choices: optionIndexes)
                                } catch {
                                    DebugLog.verbose("Failed to vote in poll: \(error.localizedDescription)")
                                }
                            }
                        }
                    )
                    .padding(.top, 4)
                }

                // Optional action bar for context posts
                if onReply != nil {
                    SmallPostActionBar(
                        post: post,
                        onReply: { onReply?() },
                        onRepost: { onRepost?() },
                        onLike: { onLike?() },
                        onQuote: { onQuote?() },
                        onShare: { onShare?() },
                        postActionStore: postActionStore,
                        postActionCoordinator: postActionCoordinator
                    )
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 16)
            .padding(.vertical, 12)
        }
    }
}

// MARK: - Post Row Types

enum PostRowType {
    case parent
    case selected
    case reply
}

// MARK: - Supporting Types

struct RoundedCorner: Shape {
    var radius: CGFloat = .infinity
    var corners: UIRectCorner = .allCorners

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect: rect, byRoundingCorners: corners,
            cornerRadii: CGSize(width: radius, height: radius))
        return Path(path.cgPath)
    }
}

extension View {
    func cornerRadius(_ radius: CGFloat, corners: UIRectCorner) -> some View {
        clipShape(RoundedCorner(radius: radius, corners: corners))
    }
}

// MARK: - Extensions

extension Date {
    func timeAgoDisplay() -> String {
        SharedFormatters.relativeAbbreviated.localizedString(for: self, relativeTo: Date())
    }
}

// MARK: - Legacy Components (Kept for compatibility)

struct LegacyPostDetailView: View {
    @ObservedObject var viewModel: PostViewModel
    let focusReplyComposer: Bool
    @EnvironmentObject var serviceManager: SocialServiceManager
    @EnvironmentObject var navigationEnvironment: PostNavigationEnvironment
    @State private var isReplying: Bool = false
    @Environment(\.dismiss) private var dismiss

    private var dateFormatter: DateFormatter { SharedFormatters.detailedDateTime }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SelectedPostView(
                    post: viewModel.post, showThreadLine: false, dateFormatter: dateFormatter)
                Spacer()
            }
        }
        .navigationTitle("Post")
        .navigationBarTitleDisplayMode(.inline)
    }
}

import SwiftUI
import os.signpost

/// Simple empty state view for basic edge case handling - ConsolidatedTimeline version
struct ConsolidatedTimelineEmptyStateView: View {
    enum StateType {
        case loading
        case noAccounts
        case noInternet
        case noPostsYet
        case lowMemory
    }

    let state: StateType
    let onRetry: (() -> Void)?
    let onAddAccount: (() -> Void)?

    var body: some View {
        VStack(spacing: 18) {
            // Tinted halo + hierarchical glyph — matches the empty-state
            // visual language used everywhere else in the app.
            ZStack {
                if state != .loading {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [tint.opacity(0.16), tint.opacity(0.0)],
                                center: .center,
                                startRadius: 4,
                                endRadius: 70
                            )
                        )
                        .frame(width: 140, height: 140)
                }

                image
            }
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundColor(.primary.opacity(0.88))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                Text(message)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if state == .noAccounts, let onAddAccount = onAddAccount {
                Button {
                    HapticEngine.tap.trigger()
                    onAddAccount()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                        Text("Add Account")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.accentColor.gradient)
                            .shadow(color: Color.accentColor.opacity(0.32), radius: 10, x: 0, y: 4)
                    )
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            } else if let onRetry = onRetry, state != .loading {
                Button {
                    HapticEngine.tap.trigger()
                    onRetry()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                        Text("Try Again")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.accentColor.gradient)
                            .shadow(color: Color.accentColor.opacity(0.32), radius: 10, x: 0, y: 4)
                    )
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var image: some View {
        switch state {
        case .loading:
            ProgressView()
                .scaleEffect(1.5)
        case .noAccounts:
            Image(systemName: "person.crop.circle.badge.questionmark")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(tint.gradient)
                .symbolRenderingMode(.hierarchical)
        case .noInternet:
            Image(systemName: "wifi.slash")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(tint.gradient)
                .symbolRenderingMode(.hierarchical)
        case .noPostsYet:
            Image(systemName: "tray")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(tint.gradient)
                .symbolRenderingMode(.hierarchical)
        case .lowMemory:
            Image(systemName: "memorychip")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(tint.gradient)
                .symbolRenderingMode(.hierarchical)
        }
    }

    /// Accent tint for the halo + glyph, varied by semantic state.
    private var tint: Color {
        switch state {
        case .loading: return .secondary
        case .noAccounts: return .accentColor
        case .noInternet: return .orange
        case .noPostsYet: return .secondary
        case .lowMemory: return .yellow
        }
    }

    private var title: String {
        switch state {
        case .loading:
            return "Loading timeline..."
        case .noAccounts:
            return "No accounts added"
        case .noInternet:
            return "No internet connection"
        case .noPostsYet:
            return "No posts yet"
        case .lowMemory:
            return "Low memory"
        }
    }

    private var message: String {
        switch state {
        case .loading:
            return "Please wait while we fetch your timeline."
        case .noAccounts:
            return "Add your Mastodon or Bluesky accounts to see posts here."
        case .noInternet:
            return "Please check your network connection and try again."
        case .noPostsYet:
            return "Pull to refresh or add some accounts to get started."
        case .lowMemory:
            return "The app is running low on memory. Some features may be limited."
        }
    }
}

/// Consolidated timeline view that serves as the single source of truth
/// Implements proper SwiftUI state management to prevent AttributeGraph cycles
/// Enhanced with Phase 3 features: position persistence, smart restoration, and unread tracking
struct ConsolidatedTimelineView: View {
    private struct TimelineAlertState: Identifiable {
        let id = UUID()
        let error: Error
    }

    enum TimelineSurfaceState: Equatable {
        case timeline
        case loading
        case noAccounts
        case offline
        case authExpired
        case rateLimited(retryAfter: TimeInterval?)
        case error(message: String)
        case empty
    }

    @EnvironmentObject private var serviceManager: SocialServiceManager
    @EnvironmentObject private var fusedMomentStore: FusedMomentStore
    @EnvironmentObject private var pinnedTimelineStore: PinnedTimelineStore
    @ObservedObject private var edgeCase = EdgeCaseHandler.shared
    @StateObject private var controller: UnifiedTimelineController
    @StateObject private var navigationEnvironment = PostNavigationEnvironment()
    @StateObject private var mediaCoordinator = FullscreenMediaCoordinator()
    @State private var isRefreshing = false
    // CRITICAL FIX: Removed scrollVelocity tracking - it was causing AttributeGraph cycles
    // GeometryReader-based scroll tracking triggers view updates every frame, creating cycles
    // scrollVelocity was never actually used, so removing it is safe
    @State private var replyingToPost: Post? = nil
    @State private var quotingToPost: Post? = nil
    @State private var showAddAccountView = false
    @State private var reportingPost: Post? = nil
    @State private var showReportDialog = false
    @State private var showFeedPicker = false

    // Position persistence (iOS 17+ primary path)
    @SceneStorage("unifiedTimeline.anchorId") private var persistedAnchorId: String?
    @State private var scrollAnchorId: String?
    @State private var pendingAnchorRestoreId: String?
    @State private var hasRestoredInitialAnchor = false
    @State private var visibleAnchorId: String?
    @State private var anchorLockUntil: Date?
    @State private var positionProcessingTask: Task<Void, Never>?
    @State private var lastProcessedTopVisibleID: String?
    @State private var lastProcessedTopVisibleIndex: Int = -1
    @State private var lastProcessedTopVisibleOffset: CGFloat = .greatestFiniteMagnitude
    // Separate from lastProcessedTopVisibleIndex because the unread tick
    // runs on the undebounced path while position processing runs on the
    // debounced one — they need independent latches to avoid one path
    // suppressing the other's reaction to the same scroll event.
    @State private var lastTickedTopVisibleIndex: Int = -1
    @State private var lastTopVisibleId: String?
    @State private var lastTopVisibleOffset: CGFloat = 0
    @State private var timelineAlertState: TimelineAlertState?
    @Environment(\.scenePhase) private var scenePhase

    // PHASE 3+: Enhanced timeline state (optional, works alongside existing functionality)
    @StateObject private var timelineState = TimelineState()
    @StateObject private var feedPickerViewModel: TimelineFeedPickerViewModel
    private let config = TimelineConfiguration.shared
    
    // Layout snapshot system for stable media layout
    @State private var postSnapshots: [String: PostLayoutSnapshot] = [:]
    @State private var lastSnapshotFingerprints: [String: Int] = [:]
    private let snapshotBuilder = PostLayoutSnapshotBuilder()
    // Computed property to access actor-isolated shared instance from MainActor context
    private var prefetcher: MediaPrefetcher {
      MediaPrefetcher.shared
    }
    @StateObject private var updateCoordinator = FeedUpdateCoordinator()
    private let viewSignpostLog = OSLog(subsystem: "com.socialfusion", category: .pointsOfInterest)

    // Cached screen height to avoid UIScreen queries on every scroll frame
    private let deepHistoryThreshold: CGFloat = UIScreen.main.bounds.height * 2.0
    private let visibleTrackingLowerBound: CGFloat = -400
    private let visibleTrackingUpperBound: CGFloat = UIScreen.main.bounds.height * 2.0

    // Read state tracking
    @State private var showJumpToLastRead = false
    @State private var lastReadPostId: String? = nil

    // Staggered entrance animation
    @State private var appearedPostIds: Set<String> = []
    @State private var isInitialLoad = true

    // Ambient unread pulse
    @State private var unreadPulseActive = false
    @State private var pillBumpScale: CGFloat = 1.0
    @State private var lastSeenPillCount: Int = 0

    // Scroll-to-top fade
    @State private var scrollToTopOpacity: Double = 1.0
    @State private var scrollToTopFadeTask: Task<Void, Never>?

    // New post highlight glow
    @State private var highlightedPostIds: Set<String> = []

    // Presents the pinnable-timelines editor sheet. Triggered from the
    // feed-picker popover's "Edit Pins…" row.
    @State private var showingPinEditor: Bool = false

    // Presents the timeline-search overlay sheet. Triggered by the toolbar
    // search button or a downward pull at the top of the timeline.
    @State private var showTimelineSearch: Bool = false

    // Compose sheet choreography
    private var isComposePresented: Bool {
        replyingToPost != nil || quotingToPost != nil
    }

    // MARK: - Accessibility Environment
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) var differentiateWithoutColor
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency

    init(
        serviceManager: SocialServiceManager,
        positionSyncService: PositionSyncService? = nil
    ) {
        // Use a factory pattern to create the controller with proper dependency injection
        _controller = StateObject(
            wrappedValue: UnifiedTimelineController(
                serviceManager: serviceManager,
                positionSyncService: positionSyncService
            ))
        _feedPickerViewModel = StateObject(
            wrappedValue: TimelineFeedPickerViewModel(serviceManager: serviceManager))
    }

    /// Build the search VM with a snapshot-backed client layer and a unified
    /// remote driver. v1.0 always uses `.unified` scope; pin-scoped contexts
    /// arrive with the pinnable-timelines work (see Task 11 in the plan).
    private func makeSearchViewModel() -> TimelineSearchViewModel {
        let driver = TimelineSearchRemoteDriver(
            provider: serviceManager.makeUnifiedSearchProvider()
        )
        return TimelineSearchViewModel(
            bufferProvider: { [weak controller] in
                controller?.bufferSnapshot() ?? []
            },
            remoteDriver: driver,
            context: .unified
        )
    }

    var body: some View {
        mainContent
            .fullScreenCover(isPresented: $mediaCoordinator.showFullscreen) {
                if let media = mediaCoordinator.selectedMedia {
                    fullscreenMediaOverlay(media: media)
                }
            }
            .background(postDetailLink)
            .background(fusedConversationLink)
            .background(userDetailLink)
            .background(tagDetailLink)
            .background(timelineKeyboardShortcuts)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    NavBarPillSelector(
                        title: currentFeedTitle,
                        isExpanded: showFeedPicker,
                        action: {
                            // Spring on tap → smooth pop-in/out for
                            // sighted users. reduceMotion: no
                            // animation envelope at all, so the
                            // picker just appears/disappears.
                            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                                showFeedPicker.toggle()
                            }
                        }
                    ) {
                        if let account = currentFeedAccount {
                            ProfileImageView(account: account)
                                .frame(width: 18, height: 18)
                                .clipShape(Circle())
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showTimelineSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("Search timeline")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .overlay {
                if showFeedPicker {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            // Tap-outside dismissal mirrors the
                            // open animation (with reduceMotion
                            // gating) so close/open feel symmetric.
                            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                                showFeedPicker = false
                            }
                        }
                }
            }
            .overlay(alignment: .top) {
                if showFeedPicker {
                    feedPickerOverlay
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .sheet(item: $replyingToPost) { post in
                ComposeView(
                    replyingTo: post,
                    timelineContextProvider: controller.autocompleteTimelineContextProvider
                )
                    .environmentObject(serviceManager)
            }
            .sheet(item: $quotingToPost) { post in
                ComposeView(
                    quotingTo: post,
                    timelineContextProvider: controller.autocompleteTimelineContextProvider
                )
                    .environmentObject(serviceManager)
            }
            .sheet(isPresented: $showAddAccountView) {
                AddAccountView()
                    .environmentObject(serviceManager)
            }
            .sheet(isPresented: $showingPinEditor) {
                PinnedTimelinesEditorView(
                    viewModel: PinnedTimelineEditorViewModel(store: pinnedTimelineStore)
                )
                .environmentObject(serviceManager)
            }
            .sheet(isPresented: $showTimelineSearch) {
                TimelineSearchView(
                    viewModel: makeSearchViewModel(),
                    isPresented: $showTimelineSearch
                )
                .environmentObject(serviceManager)
                .environmentObject(fusedMomentStore)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .gesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { value in
                        // Only reveal if the user pulled down meaningfully
                        // while near the top of the timeline. The width
                        // check filters out diagonal swipes that the
                        // horizontal account switcher already handles.
                        if controller.isNearTop,
                           value.translation.height > 60,
                           abs(value.translation.width) < 40 {
                            showTimelineSearch = true
                        }
                    }
            )
            .task {
                await ensureTimelineLoaded()
                if #available(iOS 17.0, *), pendingAnchorRestoreId == nil {
                    pendingAnchorRestoreId = persistedAnchorId
                    logAnchorState("initial queue")
                    restorePendingAnchorIfPossible()
                }
                // Prefetch dimensions for initial posts
                await prefetchInitialPosts()
                // Load last read post ID
                lastReadPostId = ViewTracker.shared.getLastReadPostId()
                updateJumpToLastReadVisibility()
            }
            .onAppear {
                serviceManager.markUnifiedTimelinePresented()
                controller.setTimelineVisible(true)
            }
            .onDisappear {
                controller.setTimelineVisible(false)
                positionProcessingTask?.cancel()
                positionProcessingTask = nil
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    if #available(iOS 17.0, *) {
                        persistedAnchorId = scrollAnchorId
                    }
                }
                if phase == .active {
                    controller.handleAppForegrounded()
                }
            }
            .onChange(of: controller.isLoading) { _, isLoading in
                guard #available(iOS 17.0, *), isLoading else { return }
                if !controller.posts.isEmpty {
                    pendingAnchorRestoreId = scrollAnchorId ?? persistedAnchorId
                    logAnchorState("loading started")
                }
            }
            .onChange(of: controller.posts) { _, newPosts in
                // Anchor + Compensate: Use the anchor captured by the controller
                // For pull-to-refresh, prefer the pendingAnchorRestoreId we set before refresh
                // Otherwise use the controller's restoration anchor
                if pendingAnchorRestoreId == nil, let restorationId = controller.restorationAnchor {
                    pendingAnchorRestoreId = restorationId
                }

                logAnchorState("posts updated count=\(newPosts.count) isRefreshing=\(isRefreshing)")

                // With buffer-then-merge, posts don't change during .refreshable
                // Restoration happens via offset compensation when buffer is merged
                if !isRefreshing {
                    restorePendingAnchorIfPossible()
                }

                // Update last read post ID and visibility
                lastReadPostId = ViewTracker.shared.getLastReadPostId()
                updateJumpToLastReadVisibility()

                // Disable staggered entrance after initial load completes
                if isInitialLoad && !newPosts.isEmpty {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        isInitialLoad = false
                    }
                }

                Task {
                    await handlePostCollectionUpdate(newPosts)
                }
            }
            .onChange(of: serviceManager.currentTimelineScope) { _, _ in
                controller.refreshTimeline()
            }
            .onChange(of: controller.error?.localizedDescription) { _, _ in
                // Spec acceptance criterion: "Error toasts surface for
                // timeline failures." Previously a modal alert; the toast
                // is lighter-touch, doesn't block the existing posts
                // already on screen, and carries the same Retry affordance.
                //
                // Suppressed when the timeline is empty: the empty-state
                // surface owns its own error rendering (see surfaceState
                // below), and double-showing both would be redundant.
                guard !controller.posts.isEmpty else {
                    timelineAlertState = nil
                    ToastManager.shared.dismiss()
                    return
                }
                guard let error = controller.error else {
                    timelineAlertState = nil
                    ToastManager.shared.dismiss()
                    return
                }
                if timelineAlertState?.error.localizedDescription != error.localizedDescription {
                    timelineAlertState = TimelineAlertState(error: error)
                }
            }
            .alert(
                "Couldn't Load Timeline",
                isPresented: Binding(
                    get: { timelineAlertState != nil },
                    set: { isPresented in
                        if !isPresented {
                            timelineAlertState = nil
                            controller.clearError()
                        }
                    }
                )
            ) {
                Button("Retry") {
                    timelineAlertState = nil
                    controller.clearError()
                    // Just refresh. Re-publishing through ErrorHandler.handleError
                    // re-surfaced the same error into the global handler and
                    // double-kicked the refresh.
                    controller.refreshTimeline()
                }
            }
            .overlay(alignment: .topLeading) {
                if UITestHooks.isEnabled {
                    debugOverlay
                        .padding(.top, 8)
                        .padding(.leading, 8)
                }
            }
    }

    private var mainContent: some View {
        contentView
            .environmentObject(navigationEnvironment)
            .environmentObject(mediaCoordinator)
    }

    private func fullscreenMediaOverlay(media: Post.Attachment) -> some View {
        FullscreenMediaOverlay(
            media: media,
            allMedia: mediaCoordinator.allMedia,
            showAltTextInitially: mediaCoordinator.showAltTextInitially,
            mediaNamespace: mediaCoordinator.mediaNamespace,
            thumbnailFrames: mediaCoordinator.thumbnailFrames,
            dismissalDirection: $mediaCoordinator.dismissalDirection,
            onDismiss: { mediaCoordinator.dismiss() }
        )
    }

    private var postDetailLink: some View {
        EmptyView()
            .navigationDestination(
                isPresented: Binding(
                    get: { navigationEnvironment.selectedPost != nil },
                    set: { if !$0 { navigationEnvironment.clearNavigation() } }
                )
            ) {
                if let post = navigationEnvironment.selectedPost {
                    PostDetailView(
                        viewModel: PostViewModel(
                            post: post, serviceManager: serviceManager),
                        focusReplyComposer: false
                    )
                    .environmentObject(serviceManager)
                    .environmentObject(navigationEnvironment)
                }
            }
    }

    private var fusedConversationLink: some View {
        EmptyView()
            .navigationDestination(
                isPresented: Binding(
                    get: { navigationEnvironment.selectedFusedMoment != nil },
                    set: { if !$0 { navigationEnvironment.clearNavigation() } }
                )
            ) {
                if let moment = navigationEnvironment.selectedFusedMoment {
                    FusedConversationView(
                        viewModel: FusedConversationViewModel(
                            moment: moment,
                            threadFetcher: SocialServiceManagerThreadFetcher(
                                serviceManager: serviceManager
                            )
                        )
                    )
                    .environmentObject(serviceManager)
                    .environmentObject(navigationEnvironment)
                }
            }
    }

    private var userDetailLink: some View {
        EmptyView()
            .navigationDestination(
                isPresented: Binding(
                    get: { navigationEnvironment.selectedUser != nil },
                    set: { if !$0 { navigationEnvironment.clearNavigation() } }
                )
            ) {
                if let user = navigationEnvironment.selectedUser {
                    ProfileView(user: user, serviceManager: serviceManager)
                        .environmentObject(serviceManager)
                }
            }
    }

    private var tagDetailLink: some View {
        EmptyView()
            .navigationDestination(
                isPresented: Binding(
                    get: { navigationEnvironment.selectedTag != nil },
                    set: { if !$0 { navigationEnvironment.clearNavigation() } }
                )
            ) {
                if let tag = navigationEnvironment.selectedTag {
                    TagDetailView(tag: tag)
                        .environmentObject(serviceManager)
                }
            }
    }

    private var feedPickerOverlay: some View {
        TimelineFeedPickerPopover(
            viewModel: feedPickerViewModel,
            isPresented: $showFeedPicker,
            selection: serviceManager.currentTimelineFeedSelection,
            accounts: serviceManager.accounts,
            mastodonAccounts: serviceManager.mastodonAccounts,
            blueskyAccounts: serviceManager.blueskyAccounts,
            onSelect: handleFeedSelection(_:),
            onEditPins: { showingPinEditor = true }
        )
        // Reduce motion: drop the subtle scale-in pop, keep just
        // a fade so the picker still has *some* transition (no
        // animation at all looks broken).
        .transition(reduceMotion
                    ? .opacity
                    : .opacity.combined(with: .scale(scale: 0.95, anchor: .top)))
    }

    private var debugOverlay: some View {
        #if DEBUG
        VStack(spacing: 6) {
            Button("Seed Timeline") { controller.debugSeedTimeline() }
                .accessibilityIdentifier("SeedTimelineButton")
            Button("Trigger Foreground Prefetch") { controller.debugTriggerForegroundPrefetch() }
                .accessibilityIdentifier("TriggerForegroundPrefetchButton")
            Button("Trigger Idle Prefetch") { controller.debugTriggerIdlePrefetch() }
                .accessibilityIdentifier("TriggerIdlePrefetchButton")
            Button("Begin Scroll") { controller.scrollInteractionBegan() }
                .accessibilityIdentifier("BeginScrollButton")
            Button("End Scroll") { controller.scrollInteractionEnded() }
                .accessibilityIdentifier("EndScrollButton")
            Text("\(controller.bufferCount)")
                .accessibilityIdentifier("TimelineBufferCount")
            Text("\(controller.unreadAboveViewportCount)")
                .accessibilityIdentifier("TimelineUnreadCount")
            Text(lastTopVisibleId ?? "nil")
                .accessibilityIdentifier("TimelineTopAnchorId")
            Text(String(format: "%.2f", lastTopVisibleOffset))
                .accessibilityIdentifier("TimelineTopAnchorOffset")
        }
        .font(.caption2)
        .padding(8)
        .background(.thinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .opacity(UITestHooks.isEnabled ? 0.85 : 0.01)
        #else
        EmptyView()
        #endif
    }

    /// ⌘R refreshes the active timeline. Standard refresh gesture for
    /// macOS/iPadOS apps with hardware keyboards (Tweetbot, Twitterrific,
    /// Mail) — pairs with the ⌘N / ⌘F shortcuts wired in `ContentView`
    /// so the iPad experience has a coherent set of Cmd-key actions
    /// without putting visible controls in the chrome.
    private var timelineKeyboardShortcuts: some View {
        Button("Refresh Timeline") {
            controller.refreshTimeline()
        }
        .keyboardShortcut("r", modifiers: .command)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var contentView: some View {
        switch timelineSurfaceState {
        case .timeline:
            timelineView
                .scaleEffect(isComposePresented && !reduceMotion ? 0.95 : 1.0)
                .blur(radius: isComposePresented && !reduceTransparency ? 3 : 0)
                .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85), value: isComposePresented)
        case .loading:
            SkeletonTimelineView()
                .transition(.opacity)
        case .noAccounts:
            ConsolidatedTimelineEmptyStateView(
                state: .noAccounts,
                onRetry: nil,
                onAddAccount: {
                    showAddAccountView = true
                }
            )
        case .offline:
            EnhancedEmptyStateView(
                state: .noInternet,
                onRetry: { controller.refreshTimeline() },
                onPrimaryAction: { controller.refreshTimeline() }
            )
            .environmentObject(edgeCase)
        case .authExpired:
            EnhancedEmptyStateView(
                state: .authenticationExpired,
                onRetry: { controller.refreshTimeline() },
                onPrimaryAction: { controller.refreshTimeline() }
            )
            .environmentObject(edgeCase)
        case .rateLimited(let retryAfter):
            EnhancedEmptyStateView(
                state: .rateLimited(retryAfter: retryAfter),
                onRetry: { controller.refreshTimeline() },
                onPrimaryAction: { controller.refreshTimeline() }
            )
            .environmentObject(edgeCase)
        case .error(let message):
            EnhancedEmptyStateView(
                state: .serverError,
                onRetry: { controller.refreshTimeline() },
                onPrimaryAction: { controller.refreshTimeline() }
            )
            .overlay(alignment: .bottom) {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 20)
                    .multilineTextAlignment(.center)
            }
            .environmentObject(edgeCase)
        case .empty:
            ConsolidatedTimelineEmptyStateView(
                state: .noPostsYet,
                onRetry: {
                    controller.refreshTimeline()
                },
                onAddAccount: nil
            )
        }
    }

    private var timelineSurfaceState: TimelineSurfaceState {
        if !controller.posts.isEmpty {
            return .timeline
        }

        if controller.isLoading {
            return .loading
        }

        if serviceManager.accounts.isEmpty {
            return .noAccounts
        }

        if !edgeCase.networkStatus.isConnected {
            return .offline
        }

        if case .expired = edgeCase.authenticationState {
            return .authExpired
        }

        if let error = controller.error ?? serviceManager.timelineError {
            if let classified = classifyTimelineError(error) {
                return classified
            }
            return .error(message: error.localizedDescription)
        }

        return .empty
    }

    private func classifyTimelineError(_ error: Error) -> TimelineSurfaceState? {
        if let serviceError = error as? ServiceError {
            switch serviceError {
            case .authenticationExpired(_), .unauthorized(_):
                return .authExpired
            case .rateLimitError(_, let retryAfter):
                return .rateLimited(retryAfter: retryAfter)
            case .networkError(_):
                return .offline
            default:
                break
            }
        }

        if let networkError = error as? NetworkError {
            switch networkError {
            case .networkUnavailable:
                return .offline
            case .unauthorized:
                return .authExpired
            case .rateLimitExceeded(let retryAfter):
                return .rateLimited(retryAfter: retryAfter)
            default:
                break
            }
        }

        return nil
    }

    private var currentFeedTitle: String {
        return feedTitle(for: serviceManager.currentTimelineFeedSelection)
    }

    private var currentFeedAccount: SocialAccount? {
        switch serviceManager.currentTimelineFeedSelection {
        case .mastodon(let id, _):
            return serviceManager.accounts.first(where: { $0.id == id })
        case .bluesky(let id, _):
            return serviceManager.accounts.first(where: { $0.id == id })
        default:
            return nil
        }
    }

    private func feedTitle(for selection: TimelineFeedSelection) -> String {
        switch selection {
        case .unified:
            return "Unified"
        case .allMastodon:
            return "All Mastodon"
        case .allBluesky:
            return "All Bluesky"
        case .mastodon(_, let feed):
            switch feed {
            case .home:
                return "Home"
            case .local:
                return "Local"
            case .federated:
                return "Federated"
            case .list(let id, let title):
                if let title = title {
                    return title
                }
                if let list = feedPickerViewModel.mastodonLists.first(where: { $0.id == id }) {
                    return list.title
                }
                return "List"
            case .instance(let server):
                return "Instance: \(server)"
            }
        case .bluesky(_, let feed):
            switch feed {
            case .following:
                return "Following"
            case .custom(let uri, let name):
                if let name = name {
                    return name
                }
                if let feed = feedPickerViewModel.blueskyFeeds.first(where: { $0.uri == uri }) {
                    return feed.displayName
                }
                return "Feed"
            }
        case .pinned(let id):
            // Look up the pin's user-set displayName from the store.
            // Falls back to "Pinned" if the pin was removed while this
            // selection was still active (the timeline will rebound to
            // .unified on the next selection change).
            return pinnedTimelineStore.pin(id: id)?.displayName ?? "Pinned"
        }
    }

    private func handleFeedSelection(_ selection: TimelineFeedSelection) {
        serviceManager.setTimelineFeedSelection(selection)
        controller.refreshTimeline()
    }

    /// Rows are hidden only while the first-load stagger is running.
    private func rowHasAppeared(_ post: Post) -> Bool {
        !isInitialLoad || reduceMotion || appearedPostIds.contains(post.stableId)
    }

    @ViewBuilder
    private var timelineView: some View {
        if #available(iOS 17.0, *) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(controller.posts.enumerated()), id: \.element.stableId) { index, post in
                            postCard(for: post)
                                .id(scrollIdentifier(for: post))
                                .background(
                                    GeometryReader { geom in
                                        Color.clear.preference(
                                            key: TimelineVisibleItemPreferenceKey.self,
                                            value: [
                                                scrollIdentifier(for: post):
                                                    TimelineItemInfo(minY: geom.frame(in: .named("timelineScroll")).minY, index: index)
                                            ]
                                        )
                                    }
                                )
                                .opacity(rowHasAppeared(post) ? 1 : 0)
                                .offset(y: rowHasAppeared(post) ? 0 : 8)
                                .onAppear {
                                    // Only the first-load stagger needs shared state. Writing
                                    // to appearedPostIds for every row that scrolls in
                                    // re-evaluated the whole timeline on each new row.
                                    guard isInitialLoad, !reduceMotion else { return }
                                    let staggerIndex = min(index, 5)
                                    let delay = Double(staggerIndex) * 0.05
                                    _ = withAnimation(.easeOut(duration: 0.25).delay(delay)) {
                                        appearedPostIds.insert(post.stableId)
                                    }
                                }
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(
                                            // Brand stroke routes through
                                            // SocialPlatform.swiftUIColor — was
                                            // hand-rolled RGB tuples that
                                            // happened to match the canonical
                                            // hex (86a7ca5). Single source of
                                            // truth across the app.
                                            highlightedPostIds.contains(post.stableId)
                                                ? post.platform.swiftUIColor
                                                : Color.clear,
                                            lineWidth: 1
                                        )
                                        .animation(reduceMotion ? nil : .easeOut(duration: 1.0), value: highlightedPostIds.contains(post.stableId))
                                )

                            if post.id != controller.posts.last?.id {
                                Divider()
                                    .padding(.horizontal, 16)
                                    .accessibilityHidden(true)
                            }

                            if let lastReadId = lastReadPostId,
                               post.stableId == lastReadId,
                               index > 2 {
                                CaughtUpMarker()
                            }
                        }

                        if controller.hasNextPage && !controller.posts.isEmpty {
                            Color.clear
                                .frame(height: 1)
                                .task { await loadMorePostsFromTailIfNeeded() }
                        }

                        if controller.isLoadingNextPage {
                            // infiniteScrollLoadingView declares its own
                            // .accessibilityElement(.ignore) + label from
                            // iter 109. Don't re-label here.
                            infiniteScrollLoadingView
                                .padding(.vertical, 20)
                        }

                        if !controller.hasNextPage && !controller.posts.isEmpty {
                            // endOfTimelineView has its own combine+label
                            // ('You're all caught up, no more posts to load')
                            // from iter 108 — don't override it here.
                            endOfTimelineView
                                .padding(.vertical, 20)
                        }
                    }
                    .scrollTargetLayout()
                    .opacity(scrollToTopOpacity)
                }
                .coordinateSpace(name: "timelineScroll")
                .onPreferenceChange(TimelineVisibleItemPreferenceKey.self) { positions in
                    let filteredPositions = filterTrackedPositions(positions)

                    // Tick the unread pill DOWN immediately as posts cross
                    // the top of the viewport — the rest of the processing
                    // (anchor persistence etc.) can stay debounced, but the
                    // pill count needs to update one-by-one to feel right.
                    // Same shape Ivory uses: each post that scrolls in from
                    // above subtracts 1.
                    tickUnreadIfNeeded(from: filteredPositions)

                    positionProcessingTask?.cancel()
                    positionProcessingTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 80_000_000)
                        guard !Task.isCancelled else { return }
                        processVisiblePositions(filteredPositions)
                    }
                }
                .scrollPosition(id: $scrollAnchorId)
                .onChange(of: scrollAnchorId) { _, newValue in
                    // During refresh, ignore scroll position changes - let onChange(of: posts) handle it
                    if isRefreshing {
                        return
                    }
                    // Normal scroll behavior when not refreshing
                    controller.recordVisibleInteraction()
                    controller.updateCurrentAnchor(newValue)
                    logAnchorState("scrollAnchorId changed -> \(newValue ?? "nil")")
                    updateJumpToLastReadVisibility()
                }
                .refreshable {
                    // Pull-to-refresh = STAY IN PLACE + PILL.
                    //
                    // Pulled at the top? You stay anchored to the post that
                    // *was* at offset 0; the freshly-fetched posts merge in
                    // above your viewport (invisible until you scroll up),
                    // and the newPostsPill appears so you can tap it (or the
                    // home tab, or the status bar) to whoosh up to them.
                    //
                    // This matches Ivory/Tweetbot's behavior of never losing
                    // your reading place to a refresh. The pill is the hint;
                    // we deliberately do *not* advance the anchor.
                    //
                    // Mechanism: scrollPosition(id:) is bound to scrollAnchorId,
                    // and updatePosts() (during the merge) stashes that anchor
                    // as restorationAnchor under the default preserveViewport
                    // policy. SwiftUI keeps the anchor post pinned to the
                    // viewport top while new posts are inserted above it.
                    // Once merged, the scroll offset is N*postHeight, so
                    // isNearTop becomes false and the pill condition trips.
                    //
                    // wasScrolledDown: true is intentional even when the user
                    // *was* at top — it tells updatePosts() to track the new
                    // posts as unread-above-anchor (the count that drives the
                    // pill) instead of clearing unread because we're "at top".

                    isRefreshing = true
                    controller.prepareForRefresh(wasScrolledDown: true)
                    logAnchorState("refresh start (buffer) anchor=\(scrollAnchorId ?? "nil")")

                    // Fetch posts to buffer - timeline stays unchanged during fetch
                    let bufferedCount = await controller.fetchToBuffer()

                    logAnchorState("refresh fetch complete, buffer count=\(bufferedCount)")

                    // .refreshable ends here - spinner dismisses
                    isRefreshing = false
                    HapticEngine.refreshComplete(hasNewContent: bufferedCount > 0).trigger()

                    // Zero new posts: quiet info toast confirms the refresh
                    // ran without moving anything. ToastManager auto-posts a
                    // VoiceOver announcement so the message is spoken too.
                    guard bufferedCount > 0 else {
                        ToastManager.shared.show(
                            "You're up to date",
                            severity: .info,
                            duration: 1.4
                        )
                        return
                    }

                    logAnchorState("post-refresh merge starting, buffer=\(bufferedCount)")

                    // Small delay so the .refreshable spinner has fully
                    // animated out before the timeline mutates underneath it.
                    Task {
                        try? await Task.sleep(nanoseconds: 100_000_000)
                        // Default preserveViewport policy + tracked unread =
                        // stay anchored, pill appears.
                        controller.mergeBufferedPosts()
                        logAnchorState("post-refresh merge complete")
                    }
                }
                .onChange(of: controller.posts) { _, newPosts in
                    // Stay-in-place after buffer merge.
                    //
                    // scrollPosition(id:) alone doesn't re-pin the anchor
                    // when posts are *prepended*: the binding's value
                    // (scrollAnchorId = old top post) doesn't change, so
                    // SwiftUI doesn't rescroll. The scroll offset stays
                    // at 0 while the data shifted N items down, so the
                    // new top post ends up at the viewport top — the
                    // exact jump we're trying to prevent.
                    //
                    // Fix: call proxy.scrollTo(restorationId, anchor: .top)
                    // imperatively right after the data change. This
                    // pins the old anchor back to the viewport top, so
                    // new posts merge in above the viewport (invisibly)
                    // and isNearTop becomes false so the pill appears.
                    guard let restorationId = controller.restorationAnchor else { return }
                    guard newPosts.contains(where: { scrollIdentifier(for: $0) == restorationId }) else {
                        controller.clearRestorationAnchor()
                        return
                    }
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) {
                        proxy.scrollTo(restorationId, anchor: .top)
                        scrollAnchorId = restorationId
                    }
                    persistedAnchorId = restorationId
                    pendingAnchorRestoreId = nil
                    anchorLockUntil = Date().addingTimeInterval(0.8)
                    controller.clearRestorationAnchor()
                    logAnchorState("proxy re-anchor id=\(restorationId)")
                }
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { _ in
                            controller.scrollInteractionBegan()
                        }
                        .onEnded { _ in
                            controller.scrollInteractionEnded()
                        }
                )
                .overlay(alignment: .top) {
                    VStack(spacing: 8) {
                        newPostsPill(proxy: proxy)
                        jumpToLastReadButton(proxy: proxy)
                    }
                    .animation(
                        reduceMotion ? .none : .spring(response: 0.35, dampingFraction: 0.8),
                        value: newPostsAboveCount > 0 && !controller.isNearTop
                    )
                }
                .onReceive(NotificationCenter.default.publisher(for: Notification.Name.homeTabDoubleTapped))
                { _ in
                    HapticEngine.tap.trigger()
                    // Merge any buffered posts and scroll to top
                    if controller.bufferCount > 0 {
                        controller.scrollPolicy = .jumpToNow
                        controller.mergeBufferedPosts()
                    }
                    scrollToTop(using: proxy)
                    // Clear unread since user is going to top
                    controller.clearUnreadAboveViewport()
                    syncAnchorToTopIfNeeded(
                        topId: controller.posts.first.map(scrollIdentifier(for:)),
                        isAtTop: true
                    )
                }
                .onReceive(NotificationCenter.default.publisher(for: .postPublishedSuccessfully))
                { notification in
                    guard let postIds = notification.userInfo?["postIds"] as? [String] else { return }
                    for id in postIds {
                        highlightedPostIds.insert(id)
                    }
                    // Auto-clear highlight after 2 seconds. Fade the
                    // border out for sighted users; reduceMotion =
                    // instant removal (a 1-second fade is exactly the
                    // 'unnecessary motion' the setting suppresses).
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 1.0)) {
                            for id in postIds {
                                highlightedPostIds.remove(id)
                            }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Timeline")
                .accessibilityHint("Swipe up and down to navigate posts, pull down to refresh")
                .accessibilityAction(named: "Refresh Timeline") { Task { await refreshTimeline() } }
                .confirmationDialog(
                    "Report Post", isPresented: $showReportDialog, titleVisibility: .visible
                ) {
                    Button("Spam", role: .destructive) { report(reason: "Spam") }
                    Button("Harassment", role: .destructive) { report(reason: "Harassment") }
                    Button("Inappropriate Content", role: .destructive) { report(reason: "Inappropriate Content") }
                    Button("Cancel", role: .cancel) { reportingPost = nil }
                } message: {
                    Text("Why are you reporting this post? The platform moderators will review it.")
                }
            }
        } else {
            // Legacy path (iOS 16): no automatic scrollPosition binding; keep existing layout
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(controller.posts, id: \.stableId) { post in
                            postCard(for: post)
                                .id(scrollIdentifier(for: post))
                                .opacity(rowHasAppeared(post) ? 1 : 0)
                                .offset(y: rowHasAppeared(post) ? 0 : 8)
                                .onAppear {
                                    // Only the first-load stagger needs shared state. Writing
                                    // to appearedPostIds for every row that scrolls in
                                    // re-evaluated the whole timeline on each new row.
                                    guard isInitialLoad, !reduceMotion else { return }
                                    let index = controller.posts.firstIndex(where: { $0.stableId == post.stableId }) ?? 0
                                    let staggerIndex = min(index, 5)
                                    let delay = Double(staggerIndex) * 0.05
                                    _ = withAnimation(.easeOut(duration: 0.25).delay(delay)) {
                                        appearedPostIds.insert(post.stableId)
                                    }
                                }

                            if post.id != controller.posts.last?.id {
                                Divider()
                                    .padding(.horizontal, 16)
                                    .accessibilityHidden(true)
                            }

                            if let lastReadId = lastReadPostId,
                               post.stableId == lastReadId {
                                let postIndex = controller.posts.firstIndex(where: { $0.stableId == post.stableId }) ?? 0
                                if postIndex > 2 {
                                    CaughtUpMarker()
                                }
                            }
                        }

                        if controller.hasNextPage && !controller.posts.isEmpty {
                            Color.clear
                                .frame(height: 1)
                                .task { await loadMorePostsFromTailIfNeeded() }
                        }

                        if controller.isLoadingNextPage {
                            // infiniteScrollLoadingView declares its own
                            // .accessibilityElement(.ignore) + label from
                            // iter 109. Don't re-label here.
                            infiniteScrollLoadingView
                                .padding(.vertical, 20)
                        }

                        if !controller.hasNextPage && !controller.posts.isEmpty {
                            // endOfTimelineView has its own combine+label
                            // ('You're all caught up, no more posts to load')
                            // from iter 108 — don't override it here.
                            endOfTimelineView
                                .padding(.vertical, 20)
                        }
                    }
                }
                .refreshable {
                    // BUFFER-THEN-MERGE: Same approach as iOS 17+ path
                    isRefreshing = true
                    controller.prepareForRefresh(wasScrolledDown: true)
                    logAnchorState("refresh start (iOS 16, buffer)")

                    // Fetch posts to buffer - timeline stays unchanged
                    let bufferedCount = await controller.fetchToBuffer()

                    logAnchorState("refresh fetch complete (iOS 16), buffer count=\(bufferedCount)")

                    // .refreshable ends here - spinner dismisses
                    isRefreshing = false
                    HapticEngine.refreshComplete(hasNewContent: bufferedCount > 0).trigger()
                    guard bufferedCount > 0 else {
                        ToastManager.shared.show(
                            "You're up to date",
                            severity: .info,
                            duration: 1.4
                        )
                        return
                    }

                    logAnchorState("post-refresh merge starting (iOS 16), buffer=\(bufferedCount)")

                    Task {
                        try? await Task.sleep(nanoseconds: 100_000_000)
                        controller.mergeBufferedPosts()
                        logAnchorState("post-refresh merge complete (iOS 16)")
                    }
                }
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { _ in
                            controller.scrollInteractionBegan()
                        }
                        .onEnded { _ in
                            controller.scrollInteractionEnded()
                        }
                )
                .overlay(alignment: .top) {
                    VStack(spacing: 8) {
                        newPostsPill(proxy: proxy)
                        jumpToLastReadButton(proxy: proxy)
                    }
                    .animation(
                        reduceMotion ? .none : .spring(response: 0.35, dampingFraction: 0.8),
                        value: newPostsAboveCount > 0 && !controller.isNearTop
                    )
                }
                .onAppear {
                    // Best-effort restoration if we have a persisted ID (may be nil on first run)
                    if let id = persistedAnchorId {
                        withAnimation(.none) { proxy.scrollTo(id, anchor: .top) }
                    }
                    // Load last read post ID
                    lastReadPostId = ViewTracker.shared.getLastReadPostId()
                    updateJumpToLastReadVisibility()
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Timeline")
                .accessibilityHint("Swipe up and down to navigate posts, pull down to refresh")
                .accessibilityAction(named: "Refresh Timeline") { Task { await refreshTimeline() } }
                .confirmationDialog(
                    "Report Post", isPresented: $showReportDialog, titleVisibility: .visible
                ) {
                    Button("Spam", role: .destructive) { report(reason: "Spam") }
                    Button("Harassment", role: .destructive) { report(reason: "Harassment") }
                    Button("Inappropriate Content", role: .destructive) { report(reason: "Inappropriate Content") }
                    Button("Cancel", role: .cancel) { reportingPost = nil }
                } message: {
                    Text("Why are you reporting this post? The platform moderators will review it.")
                }
            }
        }
    }

    private func report(reason: String) {
        guard let post = reportingPost else { return }
        post.report(via: serviceManager, reason: reason)
        reportingPost = nil
    }

    /// Count of new posts above viewport
    /// Priority: buffer count > pending merge bridge > unread count
    /// The pendingMergeCount bridges the async gap between buffer drain and unread count update,
    /// preventing the pill from flickering to 0 during the merge.
    private var newPostsAboveCount: Int {
        // If we have buffered posts waiting to merge, show that count
        if controller.bufferCount > 0 {
            return controller.bufferCount
        }
        // Bridge the gap: buffer just drained but updatePosts() hasn't fired yet
        if controller.pendingMergeCount > 0 && controller.unreadAboveViewportCount == 0 {
            return controller.pendingMergeCount
        }
        // Otherwise show the unread count (posts merged but above viewport)
        return controller.unreadAboveViewportCount
    }

    @ViewBuilder
    private func newPostsPill(proxy: ScrollViewProxy) -> some View {
        let count = newPostsAboveCount
        if count > 0 && !controller.isNearTop {
            Button(action: { handleNewPostsTap(proxy: proxy) }) {
                HStack(spacing: 8) {
                    Text("\(count) new post\(count == 1 ? "" : "s")")
                        .font(.subheadline.weight(.semibold))
                        // monospacedDigit prevents the digit from jiggling
                        // mid-morph during .contentTransition(.numericText()) —
                        // without it, proportional widths shift as 5→6→7
                        // morphs and the pill subtly wobbles. Same trick
                        // Apple uses on its own count badges.
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(
                            .spring(response: 0.3, dampingFraction: 0.8),
                            value: count
                        )
                    Image(systemName: "arrow.up.to.line")
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    // Reduce Transparency: fall back to a solid
                    // capsule. ultraThinMaterial is the polished
                    // default, but for users who've asked the
                    // system to dial back transparency the pill
                    // should read as solid against the timeline.
                    Group {
                        if reduceTransparency {
                            Capsule().fill(Color(.secondarySystemBackground))
                        } else {
                            Capsule().fill(.ultraThinMaterial)
                        }
                    }
                )
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.08), radius: 6, x: 0, y: 2)
                // Invisible padding extends the tap target to ~45pt
                // vertical without enlarging the visual pill. The HIG
                // minimum for interactive elements is 44pt and the
                // visible pill at .subheadline + 8pt padding lands at
                // ~33pt — comfortable for index finger but tight for
                // thumb taps on big phones.
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(TimelinePillPressStyle())
            // Brief two-beat attention pulse on appearance — then settle.
            // The pill's prominent ultraThinMaterial + accent glow is enough
            // standing presence; a perpetual breathing animation just creates
            // visual noise as you read the feed below it.
            //
            // pillBumpScale multiplies in on top of the entrance scale when
            // the count *increases* while the pill is visible — a subtle
            // 'more new posts just arrived' signal. Composes multiplicatively
            // with the entrance: 0.96 → 1.0 → 1.06 → 1.0.
            .scaleEffect((unreadPulseActive ? 1.0 : 0.96) * pillBumpScale)
            .opacity(unreadPulseActive ? 1.0 : 0.0)
            .onAppear {
                lastSeenPillCount = count
                if reduceMotion {
                    unreadPulseActive = true
                } else {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.7)) {
                        unreadPulseActive = true
                    }
                }
                // VoiceOver users won't see the pill slide in or
                // notice the visual pulse. Announce the arrival so
                // they get the same beat sighted users do — same
                // pattern ToastNotification uses for toasts. Only
                // fires when VoiceOver is actually running, so we
                // don't pay the announcement cost for everyone.
                if UIAccessibility.isVoiceOverRunning {
                    let phrase = count == 1
                        ? "1 new post above. Double-tap to view."
                        : "\(count) new posts above. Double-tap to view."
                    UIAccessibility.post(notification: .announcement, argument: phrase)
                }
            }
            .onDisappear {
                unreadPulseActive = false
                pillBumpScale = 1.0
                lastSeenPillCount = 0
            }
            .onChange(of: count) { _, newValue in
                guard !reduceMotion, newValue > lastSeenPillCount, lastSeenPillCount > 0 else {
                    lastSeenPillCount = newValue
                    return
                }
                lastSeenPillCount = newValue
                withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) {
                    pillBumpScale = 1.06
                }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 160_000_000)
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
                        pillBumpScale = 1.0
                    }
                }
            }
            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            .accessibilityIdentifier("NewPostsPill")
            .padding(.top, 8)
            .accessibilityLabel("\(count) new post\(count == 1 ? "" : "s")")
            .accessibilityHint("Scrolls to the newest posts")
        }
    }
    
    private func handleNewPostsTap(proxy: ScrollViewProxy) {
        HapticEngine.tap.trigger()

        // If there are buffered posts, merge them first
        if controller.bufferCount > 0 {
            controller.scrollPolicy = .jumpToNow
            controller.mergeBufferedPosts()
        }

        // Scroll to top
        scrollToTop(using: proxy)

        // Clear unread tracking
        controller.clearUnreadAboveViewport()
    }
    
    @ViewBuilder
    private func jumpToLastReadButton(proxy: ScrollViewProxy) -> some View {
        if showJumpToLastRead, let lastReadId = lastReadPostId {
            Button(action: { handleJumpToLastRead(proxy: proxy, postId: lastReadId) }) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.caption.weight(.semibold))
                    Text("Jump to Last Read")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    // Reduce Transparency: fall back to a solid
                    // capsule. ultraThinMaterial is the polished
                    // default, but for users who've asked the
                    // system to dial back transparency the pill
                    // should read as solid against the timeline.
                    Group {
                        if reduceTransparency {
                            Capsule().fill(Color(.secondarySystemBackground))
                        } else {
                            Capsule().fill(.ultraThinMaterial)
                        }
                    }
                )
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.08), radius: 6, x: 0, y: 2)
                // Same hit-target extension as newPostsPill (iter 211).
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(TimelinePillPressStyle())
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityIdentifier("JumpToLastReadButton")
            .accessibilityLabel("Jump to Last Read")
            .accessibilityHint("Scrolls to the last post you read")
        }
    }
    
    private func handleJumpToLastRead(proxy: ScrollViewProxy, postId: String) {
        guard let post = controller.posts.first(where: { $0.id == postId }) else { return }
        let identifier = scrollIdentifier(for: post)
        HapticEngine.tap.trigger()

        if #available(iOS 17.0, *) {
            withAnimation(reduceMotion ? .none : .easeInOut(duration: 0.35)) {
                scrollAnchorId = identifier
            }
        } else {
            withAnimation(reduceMotion ? .none : .easeInOut(duration: 0.35)) {
                proxy.scrollTo(identifier, anchor: .top)
            }
        }

        // Update visibility after scroll
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000) // Wait for scroll animation to complete
            updateJumpToLastReadVisibility()
        }
    }
    
    private func updateJumpToLastReadVisibility() {
        // Compute the next visibility state in one pass, then commit it
        // through a single withAnimation transaction. Previously each
        // branch assigned showJumpToLastRead directly without animation,
        // so the pill would pop in/out abruptly when scroll position or
        // buffer count changed underneath it.
        let next = computeJumpToLastReadVisibility()
        guard next != showJumpToLastRead else { return }
        if reduceMotion {
            showJumpToLastRead = next
        } else {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                showJumpToLastRead = next
            }
        }
    }

    private func computeJumpToLastReadVisibility() -> Bool {
        guard let lastReadId = lastReadPostId else { return false }
        guard controller.posts.contains(where: { $0.id == lastReadId }) else { return false }
        // Don't show if merge pill is showing (to avoid clutter)
        if controller.bufferCount > 0 { return false }
        // Don't show if we're already at the top
        if #available(iOS 17.0, *) {
            let topId = controller.posts.first.map(scrollIdentifier(for:))
            if let topId = topId, scrollAnchorId == topId { return false }
        }
        // Show when current position is below the last read post
        if let currentAnchorId = scrollAnchorId,
           let currentIndex = controller.posts.firstIndex(where: { scrollIdentifier(for: $0) == currentAnchorId }),
           let lastReadIndex = controller.posts.firstIndex(where: { $0.id == lastReadId }),
           currentIndex > lastReadIndex {
            return true
        }
        // Also show if we have no anchor but have posts + last read
        return scrollAnchorId == nil && !controller.posts.isEmpty
    }

    /// Scroll the timeline back to the top. Callers are responsible for
    /// firing the tap haptic at the *moment of intent* (button tap, double-
    /// tap-home, etc.); this method intentionally fires none of its own so
    /// the user feels one crisp tap instead of two.
    private func scrollToTop(using proxy: ScrollViewProxy) {
        guard let topId = controller.posts.first.map(scrollIdentifier(for:)) else { return }
        let isFarFromTop = newPostsAboveCount > 20 || !controller.isNearTop

        if isFarFromTop && !reduceMotion {
            // Distance-aware: fade out, jump, fade back in. SwiftUI's
            // animated scroll over hundreds of items is visibly janky;
            // a brief crossfade masks the jump so it reads as 'whoosh
            // back to the top' rather than 'scroll bar shoots away'.
            //
            // Opacity floor lifted from 0.3 → 0.65: the deeper dip read
            // like a glitch (background flashing through, posts ghosting
            // out). 0.65 still hides the index swap but keeps content
            // visually present throughout the transition. Net duration
            // tightened to 0.30s — the gesture should feel quick.
            //
            // Cancel any in-flight fade Task before starting a new one
            // so back-to-back triggers (e.g. tap pill then tap home tab)
            // can't leave opacity stuck at 0.65. The defer guarantees
            // restoration to 1.0 even if the Task is cancelled mid-sleep.
            scrollToTopFadeTask?.cancel()
            withAnimation(.easeOut(duration: 0.12)) {
                scrollToTopOpacity = 0.65
            }
            scrollToTopFadeTask = Task { @MainActor in
                defer {
                    if scrollToTopOpacity != 1.0 {
                        withAnimation(.easeOut(duration: 0.18)) {
                            scrollToTopOpacity = 1.0
                        }
                    }
                }
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled else { return }
                // Re-read the top at apply time: a buffer merge updates
                // controller.posts on a later runloop, so the id captured before
                // the sleep is the PRE-merge top. Anchoring to it would leave the
                // new posts stranded above the viewport with the pill cleared.
                let freshTopId = controller.posts.first.map(scrollIdentifier(for:)) ?? topId
                if #available(iOS 17.0, *) {
                    scrollAnchorId = freshTopId
                } else {
                    proxy.scrollTo(freshTopId, anchor: .top)
                }
            }
        } else {
            // Close to top: smooth animated scroll.
            if #available(iOS 17.0, *) {
                withAnimation(reduceMotion ? .none : .easeInOut(duration: 0.35)) {
                    scrollAnchorId = topId
                }
            } else {
                withAnimation(reduceMotion ? .none : .easeInOut(duration: 0.35)) {
                    proxy.scrollTo(topId, anchor: .top)
                }
            }
        }
    }

    private var infiniteScrollLoadingView: some View {
        HStack(spacing: 10) {
            ProgressView()
                .scaleEffect(0.85)
            Text("Loading more posts")
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading more posts")
    }

    private var endOfTimelineView: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.white, Color.green)
                .symbolRenderingMode(.palette)
            Text("You're all caught up")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.primary.opacity(0.85))
            Text("No more posts to load")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal)
        .padding(.vertical, 16)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("You're all caught up, no more posts to load")
    }

    private func postCard(for post: Post) -> some View {
        // Determine the correct TimelineEntry kind based on post properties
        // CRITICAL FIX: Check for originalPost OR boostedBy metadata to catch all boosts
        // This is important because the canonical store may return the original post with boostedBy set
        let entryKind: TimelineEntryKind
        if post.originalPost != nil || post.boostedBy != nil {
            // This is a boost - use boostedBy if available, otherwise use authorUsername
            let boostedByHandle = post.boostedBy ?? post.authorUsername
            entryKind = .boost(boostedBy: boostedByHandle)
        } else if let parentId = post.inReplyToID {
            entryKind = .reply(parentId: parentId)
        } else {
            entryKind = .normal
        }

        let entry = TimelineEntry(
            id: post.id,
            kind: entryKind,
            post: post,
            createdAt: post.createdAt
        )

        // CRITICAL FIX: Use the entry initializer to ensure boostedBy is properly passed
        // Use snapshot if available for stable layout
        let snapshot = postSnapshots[post.id]
        return PostCardView(
            entry: entry,
            postActionStore: controller.postActionStore,
            postActionCoordinator: controller.postActionCoordinator,
            layoutSnapshot: snapshot,
            onPostTap: {
                // Fused-aware routing: if this post participates in a known
                // FusedMoment, open the unified conversation view instead of
                // the per-network post detail.
                let candidatePost = post.originalPost ?? post
                if let moment = fusedMomentStore.moment(for: candidatePost.id) {
                    navigationEnvironment.navigateToFusedConversation(moment)
                } else {
                    navigationEnvironment.navigateToPost(post)
                }
            },
            onParentPostTap: { parentPost in navigationEnvironment.navigateToPost(parentPost) },
            onAuthorTap: { navigationEnvironment.navigateToUser(from: post) },
            onReply: {
                // When replying to a boost/repost, reply to the original post instead
                replyingToPost = post.isReposted ? (post.originalPost ?? post) : post
            },
            onRepost: { controller.repostPost(post) },
            onLike: { controller.likePost(post) },
            onShare: {
                post.presentShareSheet()
            },
            onOpenInBrowser: { post.openInBrowser() },
            onCopyLink: { post.copyLink() },
            onReport: { reportingPost = post },
            onQuote: { quotingToPost = post }
        )
    }

    // MARK: - Private Helpers

    /// Ensure timeline is loaded - proper async pattern
    private func ensureTimelineLoaded() async {
        guard controller.posts.isEmpty && !controller.isLoading else { return }
        controller.requestInitialPrefetch()
    }

    /// Refresh timeline - proper async pattern for user-initiated refresh
    private func refreshTimeline() async {
        await controller.refreshTimelineAsync()
    }

    private func restorePendingAnchorIfPossible() {
        guard #available(iOS 17.0, *) else { return }
        guard !controller.posts.isEmpty else { return }
        // Don't restore if anchor is locked (e.g., during refresh)
        if let lockUntil = anchorLockUntil, Date() < lockUntil {
            logAnchorState("restore skipped - locked")
            return
        }
        guard let id = pendingAnchorRestoreId else {
            hasRestoredInitialAnchor = true
            return
        }
        logAnchorState("restore attempt id=\(id)")
        
        // Find the post with this identifier
        let matchingPost = controller.posts.first(where: { scrollIdentifier(for: $0) == id })
        guard matchingPost != nil else {
            // Anchor post not found - might have been filtered out or doesn't exist
            logAnchorState("restore failed - anchor not found")
            pendingAnchorRestoreId = nil
            hasRestoredInitialAnchor = true
            return
        }
        
        // Restore the anchor position
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            scrollAnchorId = id
        }
        persistedAnchorId = id
        // Lock anchor for a bit to prevent interference
        anchorLockUntil = Date().addingTimeInterval(0.8)
        pendingAnchorRestoreId = nil
        hasRestoredInitialAnchor = true
        logAnchorState("restore done")
    }

    private func scrollIdentifier(for post: Post) -> String {
        let stable = post.stableId
        return stable.hasSuffix("-") ? post.id : stable
    }

    private func logAnchorState(_ label: @autoclosure () -> String) {
#if DEBUG
        guard UserDefaults.standard.bool(forKey: "debugScrollAnchor") else { return }
        let topId = controller.posts.first.map(scrollIdentifier(for:)) ?? "nil"
        let persisted = persistedAnchorId ?? "nil"
        let anchor = scrollAnchorId ?? "nil"
        let pending = pendingAnchorRestoreId ?? "nil"
        let visible = visibleAnchorId ?? "nil"
        let lock = anchorLockUntil?.timeIntervalSinceNow ?? -1
        DebugLog.verbose(
            "🧭 [ConsolidatedTimelineView] \(label()) top=\(topId) persisted=\(persisted) anchor=\(anchor) pending=\(pending) visible=\(visible) lock=\(String(format: "%.2f", lock)) restored=\(hasRestoredInitialAnchor)"
        )
#endif
    }

    private func syncAnchorToTopIfNeeded(topId: String?, isAtTop: Bool) {
        guard #available(iOS 17.0, *), isAtTop, let topId = topId else { return }
        // Don't sync to top if we're in the middle of restoring an anchor (e.g., after pull-to-refresh)
        if let lockUntil = anchorLockUntil, Date() < lockUntil {
            logAnchorState("sync to top skipped - anchor locked")
            return
        }
        // Don't sync to top if we have a pending anchor restore (user was scrolled down)
        if pendingAnchorRestoreId != nil {
            logAnchorState("sync to top skipped - pending restore")
            return
        }
        if scrollAnchorId != topId {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { scrollAnchorId = topId }
            logAnchorState("sync to top")
        }
        persistedAnchorId = topId
        pendingAnchorRestoreId = nil
        // Clear unread when user reaches the top - they're viewing newest content
        controller.clearUnreadAboveViewport()
    }

    private func filterTrackedPositions(_ positions: [String: TimelineItemInfo]) -> [String: TimelineItemInfo] {
        let validIDs = controller.scrollIdentifierSet
        let topTimelineID = controller.posts.first.map(scrollIdentifier(for:))

        var filtered: [String: TimelineItemInfo] = [:]
        filtered.reserveCapacity(min(positions.count, 64))

        for (id, info) in positions {
            guard validIDs.contains(id) else { continue }
            if info.minY >= visibleTrackingLowerBound && info.minY <= visibleTrackingUpperBound {
                filtered[id] = info
            }
        }

        if let topTimelineID, let topInfo = positions[topTimelineID] {
            filtered[topTimelineID] = topInfo
        }

        return filtered
    }

    /// Cheap, undebounced unread-count tick. Called on *every* position
    /// change so the pill drops 13 → 12 → 11 in real time as posts cross
    /// the top of the viewport, instead of jumping 13 → 0 after the user
    /// stops scrolling (which is what happens if you wait for the 80ms
    /// debounced path).
    ///
    /// The controller side already enforces "only decrease" semantics
    /// (updateUnreadFromTopVisibleIndex guards with `newCount < current`),
    /// so this is safe to call freely — scroll-back-down won't tick the
    /// count back up.
    private func tickUnreadIfNeeded(from positions: [String: TimelineItemInfo]) {
        guard let topVisibleInfo = positions
            .filter({ $0.value.minY >= -50 })
            .min(by: { $0.value.minY < $1.value.minY }) else {
            return
        }
        let topVisibleIndex = topVisibleInfo.value.index
        guard topVisibleIndex != lastTickedTopVisibleIndex else { return }
        lastTickedTopVisibleIndex = topVisibleIndex
        controller.updateUnreadFromTopVisibleIndex(topVisibleIndex)
        // Also subtract any *visible* posts that were still in the unread
        // set — covers the case where the topVisibleIndex didn't change
        // but more posts came into view below it (resize, rotation, etc.).
        let visibleIds = Set(positions.filter { $0.value.minY >= 0 }.keys)
        if !visibleIds.isEmpty {
            controller.markVisiblePostsAsRead(visibleIds)
        }
    }

    private func processVisiblePositions(_ positions: [String: TimelineItemInfo]) {
        let signpostID = OSSignpostID(log: viewSignpostLog)
        os_signpost(
            .begin,
            log: viewSignpostLog,
            name: "TimelinePositionProcess",
            signpostID: signpostID,
            "count=%{public}d",
            positions.count
        )
        defer {
            os_signpost(
                .end,
                log: viewSignpostLog,
                name: "TimelinePositionProcess",
                signpostID: signpostID
            )
        }

        guard let topVisibleInfo = positions
            .filter({ $0.value.minY >= -50 })
            .min(by: { $0.value.minY < $1.value.minY }) else {
            return
        }

        let topVisibleID = topVisibleInfo.key
        let topVisibleIndex = topVisibleInfo.value.index
        let topVisibleOffset = topVisibleInfo.value.minY
        let meaningfulTopChange =
            topVisibleID != lastProcessedTopVisibleID
            || topVisibleIndex != lastProcessedTopVisibleIndex
            || abs(topVisibleOffset - lastProcessedTopVisibleOffset) > 20

        if meaningfulTopChange {
            controller.updateUnreadFromTopVisibleIndex(topVisibleIndex)
            let visibleIds = Set(positions.filter { $0.value.minY >= 0 }.keys)
            controller.markVisiblePostsAsRead(visibleIds)
            lastProcessedTopVisibleID = topVisibleID
            lastProcessedTopVisibleIndex = topVisibleIndex
            lastProcessedTopVisibleOffset = topVisibleOffset
        }

        guard hasRestoredInitialAnchor, pendingAnchorRestoreId == nil else { return }
        if let lockUntil = anchorLockUntil, Date() < lockUntil { return }

        if meaningfulTopChange {
            if let nextId = positions
                .filter({ $0.value.minY >= 0 })
                .min(by: { $0.value.minY < $1.value.minY })?.key
                ?? positions.min(by: { abs($0.value.minY) < abs($1.value.minY) })?.key,
                visibleAnchorId != nextId {
                visibleAnchorId = nextId
                persistedAnchorId = nextId
                controller.updateCurrentAnchor(nextId)
                logAnchorState("visible anchor -> \(nextId)")
            }
        }

        let topId = controller.posts.first.map(scrollIdentifier(for:))
        let isAtTop = topId.flatMap { positions[$0]?.minY }.map { $0 >= -12 } ?? false
        if let topId = topId, let topInfo = positions[topId] {
            lastTopVisibleId = topId
            lastTopVisibleOffset = topInfo.minY
        }
        if meaningfulTopChange {
            syncAnchorToTopIfNeeded(topId: topId, isAtTop: isAtTop)
        }
        let isDeepHistory =
            (topId.flatMap { positions[$0]?.minY }.map { $0 < -deepHistoryThreshold }) ?? false
        controller.updateScrollState(isNearTop: isAtTop, isDeepHistory: isDeepHistory)
    }

    /// Trigger infinite scroll from tail sentinel only to avoid per-row task churn.
    private func loadMorePostsFromTailIfNeeded() async {
        guard !controller.posts.isEmpty else { return }
        guard shouldLoadMorePosts(currentIndex: controller.posts.count - 1) else { return }
        await loadMorePosts()
    }

    /// Check if we should load more posts
    private func shouldLoadMorePosts(currentIndex: Int) -> Bool {
        let threshold = 3
        return currentIndex >= controller.posts.count - threshold
            && controller.hasNextPage
            && !controller.isLoadingNextPage
    }

    /// Load more posts for infinite scroll
    private func loadMorePosts() async {
        guard !controller.isLoadingNextPage else { return }
        await controller.loadNextPage()
    }

    // CRITICAL FIX: Removed handleScrollChange function
    // It was causing AttributeGraph cycles and scrollVelocity was never actually used
    // Removing this eliminates the crash without affecting functionality
    
    // MARK: - Layout Snapshot Management

    private func handlePostCollectionUpdate(_ posts: [Post]) async {
        let signpostID = OSSignpostID(log: viewSignpostLog)
        os_signpost(
            .begin,
            log: viewSignpostLog,
            name: "TimelinePostUpdate",
            signpostID: signpostID,
            "count=%{public}d",
            posts.count
        )

        guard FeatureFlagManager.isEnabled(.timelinePrefetchDiffing) else {
            lastSnapshotFingerprints.removeAll(keepingCapacity: true)
            await buildSnapshotsForPosts(posts)
            prefetcher.prefetchDimensions(for: posts, force: true)
            os_signpost(
                .end,
                log: viewSignpostLog,
                name: "TimelinePostUpdate",
                signpostID: signpostID,
                "changed=%{public}d",
                posts.count
            )
            return
        }

        var nextFingerprints: [String: Int] = [:]
        var changedPosts: [Post] = []
        changedPosts.reserveCapacity(min(posts.count, 40))

        for post in posts {
            let fingerprint = snapshotFingerprint(for: post)
            nextFingerprints[post.id] = fingerprint
            if lastSnapshotFingerprints[post.id] != fingerprint {
                changedPosts.append(post)
            }
        }
        lastSnapshotFingerprints = nextFingerprints

        if !changedPosts.isEmpty {
            let cappedBatch = Array(changedPosts.prefix(40))
            await buildSnapshotsForPosts(cappedBatch)
        }

        let clampedStart = max(0, lastProcessedTopVisibleIndex)
        let lookaheadStartIndex = min(clampedStart, max(0, posts.count - 1))
        prefetcher.prefetchLookahead(posts: posts, from: lookaheadStartIndex, lookahead: 12)

        os_signpost(
            .end,
            log: viewSignpostLog,
            name: "TimelinePostUpdate",
            signpostID: signpostID,
            "changed=%{public}d",
            min(changedPosts.count, 40)
        )
    }

    private func snapshotFingerprint(for post: Post) -> Int {
        var hasher = Hasher()
        hasher.combine(post.id)
        hasher.combine(post.stableId)
        hasher.combine(post.content)
        hasher.combine(post.createdAt.timeIntervalSince1970)
        hasher.combine(post.likeCount)
        hasher.combine(post.repostCount)
        hasher.combine(post.replyCount)
        hasher.combine(post.isLiked)
        hasher.combine(post.isReposted)
        hasher.combine(post.isFollowingAuthor)
        hasher.combine(post.attachments.count)
        for attachment in post.attachments.prefix(4) {
            hasher.combine(attachment.url)
            hasher.combine(attachment.thumbnailURL ?? "")
            hasher.combine(attachment.width ?? -1)
            hasher.combine(attachment.height ?? -1)
        }
        return hasher.finalize()
    }
    
    /// Build snapshots for posts (async, uses cache when available)
    private func buildSnapshotsForPosts(_ posts: [Post]) async {
        guard !posts.isEmpty else { return }
        await withTaskGroup(of: (String, PostLayoutSnapshot).self) { group in
            for post in posts {
                group.addTask {
                    let snapshot = await snapshotBuilder.buildSnapshot(for: post)
                    return (post.id, snapshot)
                }
            }
            
            var newSnapshots: [String: PostLayoutSnapshot] = [:]
            for await (postId, snapshot) in group {
                newSnapshots[postId] = snapshot
            }
            
            // Update snapshots on main thread
            await MainActor.run {
                // Only update if snapshot changed (prevents unnecessary view updates)
                for (postId, snapshot) in newSnapshots {
                    if postSnapshots[postId] != snapshot {
                        postSnapshots[postId] = snapshot
                    }
                }
            }
        }
    }
    
    /// Prefetch dimensions for initial posts
    private func prefetchInitialPosts() async {
        let posts = controller.posts
        let initialSnapshotPosts = Array(posts.prefix(40))

        // Build an immediate cache-only snapshot window to avoid visible layout pop-in.
        var initialSnapshots: [String: PostLayoutSnapshot] = [:]
        for post in initialSnapshotPosts {
            let snapshot = snapshotBuilder.buildSnapshotSync(for: post)
            initialSnapshots[post.id] = snapshot
        }
        postSnapshots = initialSnapshots

        await handlePostCollectionUpdate(posts)
    }
}

/// PreferenceKey for scroll offset detection
/// NOTE: Used by NotificationsView - kept here for NotificationsView compatibility
/// ConsolidatedTimelineView no longer uses this to prevent AttributeGraph cycles
struct ScrollOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct TimelineItemInfo: Equatable {
    let minY: CGFloat
    let index: Int
}

private struct TimelineVisibleItemPreferenceKey: PreferenceKey {
    static var defaultValue: [String: TimelineItemInfo] = [:]

    static func reduce(value: inout [String: TimelineItemInfo], nextValue: () -> [String: TimelineItemInfo]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

#Preview {
    ConsolidatedTimelineView(serviceManager: SocialServiceManager())
}

/// Subtle press feedback for floating timeline pills (new posts, jump to last
/// read). Scales down and dims briefly to acknowledge the tap. Used by the
/// pills inside ConsolidatedTimelineView.
private struct TimelinePillPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.interactiveSpring(response: 0.24, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

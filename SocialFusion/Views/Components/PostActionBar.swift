import SwiftUI

/// A view that displays a row of action buttons for a post
struct PostActionBar: View {
    let post: Post
    let replyCount: Int
    let repostCount: Int
    let likeCount: Int
    let isReplying: Bool
    let isReposted: Bool
    let isLiked: Bool
    let isReplied: Bool
    let onReply: () -> Void
    let onRepost: () -> Void
    let onLike: () -> Void
    let onQuote: () -> Void
    let onShare: () -> Void
    @ObservedObject var postActionStore: PostActionStore
    let postActionCoordinator: PostActionCoordinator?

    init(
        post: Post,
        replyCount: Int,
        repostCount: Int,
        likeCount: Int,
        isReplying: Bool,
        isReposted: Bool,
        isLiked: Bool,
        isReplied: Bool,
        onReply: @escaping () -> Void,
        onRepost: @escaping () -> Void,
        onLike: @escaping () -> Void,
        onQuote: @escaping () -> Void = {},
        onShare: @escaping () -> Void,
        postActionStore: PostActionStore,
        postActionCoordinator: PostActionCoordinator? = nil
    ) {
        self.post = post
        self.replyCount = replyCount
        self.repostCount = repostCount
        self.likeCount = likeCount
        self.isReplying = isReplying
        self.isReposted = isReposted
        self.isLiked = isLiked
        self.isReplied = isReplied
        self.onReply = onReply
        self.onRepost = onRepost
        self.onLike = onLike
        self.onQuote = onQuote
        self.onShare = onShare
        self.postActionStore = postActionStore
        self.postActionCoordinator = postActionCoordinator
    }

    // Platform color via SocialPlatform.swiftUIColor (canonical hex).
    private var platformColor: Color { post.platform.swiftUIColor }

    // Helper function to format counts
    private func formatCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000)
        } else if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000)
        } else {
            return "\(count)"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if FeatureFlagManager.isEnabled(.postActionsV2),
                let coordinator = postActionCoordinator
            {
                // We use flattened buttons with maxWidth: .infinity for even spacing
                let actionKey = post.stableId
                let state = postActionStore.state(for: post)
                let isProcessing = postActionStore.inflightKeys.contains(actionKey)

                UnifiedReplyButton(
                    count: state.replyCount,
                    isReplied: state.isReplied,
                    platform: post.platform,
                    isProcessing: false, // Reply opens compose view, no async processing needed
                    onTap: {
                        onReply()
                    }
                )
                .accessibilityLabel("Reply")
                // Surface the visible count to VoiceOver as the
                // button's value (matches how UISwitch / UIStepper
                // expose state numerically). Omitted when zero — a
                // "0 replies" announcement on every button in a busy
                // timeline is noise. Same shape for Repost / Like.
                .accessibilityValue(state.replyCount > 0
                    ? "\(state.replyCount) repl\(state.replyCount == 1 ? "y" : "ies")"
                    : "")
                .frame(maxWidth: .infinity)

                UnifiedRepostButton(
                    isReposted: state.isReposted,
                    count: state.repostCount,
                    isProcessing: isProcessing,
                    onTap: { coordinator.toggleRepost(for: post) }
                )
                .accessibilityLabel(state.isReposted ? "Undo Repost" : "Repost")
                .accessibilityValue(state.repostCount > 0
                    ? "\(state.repostCount) repost\(state.repostCount == 1 ? "" : "s")"
                    : "")
                .frame(maxWidth: .infinity)

                UnifiedLikeButton(
                    isLiked: state.isLiked,
                    count: state.likeCount,
                    platform: post.platform,
                    isProcessing: isProcessing,
                    onTap: { coordinator.toggleLike(for: post) }
                )
                .accessibilityLabel(state.isLiked ? "Unlike" : "Like")
                .accessibilityValue(state.likeCount > 0
                    ? "\(state.likeCount) like\(state.likeCount == 1 ? "" : "s")"
                    : "")
                .frame(maxWidth: .infinity)

                UnifiedQuoteButton(
                    isQuoted: state.isQuoted,
                    platform: post.platform,
                    isProcessing: false, // Quote opens compose view, no async processing needed
                    onTap: {
                        onQuote()
                    }
                )
                .accessibilityLabel("Quote Post")
                .accessibilityValue(state.isQuoted ? "Already quoted" : "")
                .accessibilityHint("Opens the composer with this post quoted")
                .frame(maxWidth: .infinity)

                PostShareButton(
                    post: post,
                    onTap: onShare
                )
                .frame(maxWidth: .infinity)
            } else {
                UnifiedReplyButton(
                    count: replyCount,
                    isReplied: isReplied,
                    platform: post.platform,
                    isProcessing: false, // Reply opens compose view, no async processing needed
                    onTap: {
                        onReply()
                    }
                )
                .accessibilityLabel("Reply")
                .accessibilityValue(replyCount > 0
                    ? "\(replyCount) repl\(replyCount == 1 ? "y" : "ies")"
                    : "")
                .frame(maxWidth: .infinity)

                UnifiedRepostButton(
                    isReposted: isReposted,
                    count: repostCount,
                    isProcessing: false,
                    onTap: onRepost
                )
                .accessibilityLabel(isReposted ? "Undo Repost" : "Repost")
                .accessibilityValue(repostCount > 0
                    ? "\(repostCount) repost\(repostCount == 1 ? "" : "s")"
                    : "")
                .frame(maxWidth: .infinity)

                UnifiedLikeButton(
                    isLiked: isLiked,
                    count: likeCount,
                    platform: post.platform,
                    isProcessing: false,
                    onTap: onLike
                )
                .accessibilityLabel(isLiked ? "Unlike" : "Like")
                .accessibilityValue(likeCount > 0
                    ? "\(likeCount) like\(likeCount == 1 ? "" : "s")"
                    : "")
                .frame(maxWidth: .infinity)

                UnifiedQuoteButton(
                    isQuoted: post.isQuoted,
                    platform: post.platform,
                    isProcessing: false, // Quote opens compose view, no async processing needed
                    onTap: {
                        onQuote()
                    }
                )
                .accessibilityLabel("Quote Post")
                .accessibilityValue(post.isQuoted ? "Already quoted" : "")
                .accessibilityHint("Opens the composer with this post quoted")
                .frame(maxWidth: .infinity)

                PostShareButton(
                    post: post,
                    onTap: onShare
                )
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 2)
    }
}

/// A smaller version of the action bar for use in thread rows
struct SmallPostActionBar: View {
    let post: Post
    let onReply: () -> Void
    let onRepost: () -> Void
    let onLike: () -> Void
    var onQuote: () -> Void = {}
    let onShare: () -> Void
    @ObservedObject var postActionStore: PostActionStore
    let postActionCoordinator: PostActionCoordinator?

    var body: some View {
        HStack(spacing: 0) {
            if FeatureFlagManager.isEnabled(.postActionsV2),
                let coordinator = postActionCoordinator
            {
                // We use flattened buttons with maxWidth: .infinity for even spacing
                let actionKey = post.stableId
                let state = postActionStore.state(for: post)
                let isProcessing = postActionStore.inflightKeys.contains(actionKey)

                SmallUnifiedReplyButton(
                    count: state.replyCount,
                    isReplied: state.isReplied,
                    platform: post.platform,
                    isProcessing: false, // Reply opens compose view, no async processing needed
                    onTap: {
                        onReply()
                    }
                )
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                SmallUnifiedRepostButton(
                    isReposted: state.isReposted,
                    count: state.repostCount,
                    isProcessing: isProcessing,
                    onTap: {
                        coordinator.toggleRepost(for: post)
                    }
                )
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                SmallUnifiedLikeButton(
                    isLiked: state.isLiked,
                    count: state.likeCount,
                    platform: post.platform,
                    isProcessing: isProcessing,
                    onTap: {
                        coordinator.toggleLike(for: post)
                    }
                )
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                SmallUnifiedQuoteButton(
                    isQuoted: state.isQuoted,
                    platform: post.platform,
                    isProcessing: false, // Quote opens compose view, no async processing needed
                    onTap: {
                        onQuote()
                    }
                )
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                Button(action: {
                    HapticEngine.tap.trigger()
                    onShare()
                }) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                        .frame(minHeight: 44) // HIG min tap target
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("Share")
                .accessibilityHint("Opens the share sheet for this post")
            } else {
                // Legacy / fallback small buttons
                SmallUnifiedReplyButton(
                    count: post.replyCount,
                    isReplied: post.isReplied,
                    platform: post.platform,
                    isProcessing: false, // Reply opens compose view, no async processing needed
                    onTap: {
                        onReply()
                    }
                )
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                SmallUnifiedRepostButton(
                    isReposted: post.isReposted,
                    count: post.repostCount,
                    isProcessing: false,
                    onTap: {
                        onRepost()
                    }
                )
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                SmallUnifiedLikeButton(
                    isLiked: post.isLiked,
                    count: post.likeCount,
                    platform: post.platform,
                    isProcessing: false,
                    onTap: {
                        onLike()
                    }
                )
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                SmallUnifiedQuoteButton(
                    isQuoted: post.isQuoted,
                    platform: post.platform,
                    isProcessing: false, // Quote opens compose view, no async processing needed
                    onTap: {
                        onQuote()
                    }
                )
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                Button(action: {
                    HapticEngine.tap.trigger()
                    onShare()
                }) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                        .frame(minHeight: 44) // HIG min tap target
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("Share")
                .accessibilityHint("Opens the share sheet for this post")
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 4)
        .padding(.horizontal, -12)
    }
}

/// A view that displays a row of action buttons for a post using PostViewModel
struct PostActionBarWithViewModel: View {
    @ObservedObject var viewModel: PostViewModel
    let isReplying: Bool
    let onReply: () -> Void
    let onRepost: () -> Void
    let onLike: () -> Void
    let onShare: () -> Void
    let onQuote: () -> Void
    @ObservedObject var postActionStore: PostActionStore
    let postActionCoordinator: PostActionCoordinator?

    init(
        viewModel: PostViewModel,
        isReplying: Bool,
        onReply: @escaping () -> Void,
        onRepost: @escaping () -> Void,
        onLike: @escaping () -> Void,
        onShare: @escaping () -> Void,
        onQuote: @escaping () -> Void = {},
        postActionStore: PostActionStore,
        postActionCoordinator: PostActionCoordinator? = nil
    ) {
        self.viewModel = viewModel
        self.isReplying = isReplying
        self.onReply = onReply
        self.onRepost = onRepost
        self.onLike = onLike
        self.onShare = onShare
        self.onQuote = onQuote
        self.postActionStore = postActionStore
        self.postActionCoordinator = postActionCoordinator
    }

    var body: some View {
        HStack(spacing: 0) {
            if FeatureFlagManager.isEnabled(.postActionsV2),
                let coordinator = postActionCoordinator
            {
                // We use flattened buttons with maxWidth: .infinity for even spacing
                let actionKey = viewModel.post.stableId
                let state = postActionStore.state(for: viewModel.post)
                let isProcessing = postActionStore.inflightKeys.contains(actionKey)

                UnifiedReplyButton(
                    count: state.replyCount,
                    isReplied: state.isReplied,
                    platform: viewModel.post.platform,
                    isProcessing: false, // Reply opens compose view, no async processing needed
                    onTap: {
                        onReply()
                    }
                )
                .accessibilityLabel("Reply")
                .accessibilityValue(smallReplyValue(count: state.replyCount, isReplied: state.isReplied))
                .accessibilityHint("Opens the reply composer")
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                UnifiedRepostButton(
                    isReposted: state.isReposted,
                    count: state.repostCount,
                    isProcessing: isProcessing,
                    onTap: { coordinator.toggleRepost(for: viewModel.post) }
                )
                .accessibilityLabel("Repost")
                .accessibilityValue(smallRepostValue(count: state.repostCount, isReposted: state.isReposted))
                .accessibilityHint(state.isReposted ? "Removes your repost" : "Reposts to your timeline")
                .accessibilityAddTraits(state.isReposted ? .isSelected : [])
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                UnifiedLikeButton(
                    isLiked: state.isLiked,
                    count: state.likeCount,
                    platform: viewModel.post.platform,
                    isProcessing: isProcessing,
                    onTap: { coordinator.toggleLike(for: viewModel.post) }
                )
                .accessibilityLabel("Like")
                .accessibilityValue(smallLikeValue(count: state.likeCount, isLiked: state.isLiked))
                .accessibilityHint(state.isLiked ? "Removes your like" : "Likes this post")
                .accessibilityAddTraits(state.isLiked ? .isSelected : [])
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                UnifiedQuoteButton(
                    isQuoted: state.isQuoted,
                    platform: viewModel.post.platform,
                    isProcessing: false, // Quote opens compose view, no async processing needed
                    onTap: {
                        onQuote()
                    }
                )
                .accessibilityLabel("Quote")
                .accessibilityHint("Opens the composer with this post quoted")
                .accessibilityAddTraits(state.isQuoted ? .isSelected : [])
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                PostShareButton(
                    post: viewModel.post,
                    onTap: onShare
                )
                .accessibilityLabel("Share")
                .accessibilityHint("Opens share options")
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                UnifiedReplyButton(
                    count: viewModel.replyCount,
                    isReplied: viewModel.post.isReplied,
                    platform: viewModel.post.platform,
                    isProcessing: false, // Reply opens compose view, no async processing needed
                    onTap: {
                        onReply()
                    }
                )
                .accessibilityLabel("Reply")
                .accessibilityValue(smallReplyValue(count: viewModel.replyCount, isReplied: viewModel.post.isReplied))
                .accessibilityHint("Opens the reply composer")
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                UnifiedRepostButton(
                    isReposted: viewModel.isReposted,
                    count: viewModel.repostCount,
                    isProcessing: viewModel.isLoading,
                    onTap: onRepost
                )
                .accessibilityLabel("Repost")
                .accessibilityValue(smallRepostValue(count: viewModel.repostCount, isReposted: viewModel.isReposted))
                .accessibilityHint(viewModel.isReposted ? "Removes your repost" : "Reposts to your timeline")
                .accessibilityAddTraits(viewModel.isReposted ? .isSelected : [])
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                UnifiedLikeButton(
                    isLiked: viewModel.isLiked,
                    count: viewModel.likeCount,
                    platform: viewModel.post.platform,
                    isProcessing: viewModel.isLoading,
                    onTap: onLike
                )
                .accessibilityLabel("Like")
                .accessibilityValue(smallLikeValue(count: viewModel.likeCount, isLiked: viewModel.isLiked))
                .accessibilityHint(viewModel.isLiked ? "Removes your like" : "Likes this post")
                .accessibilityAddTraits(viewModel.isLiked ? .isSelected : [])
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                UnifiedQuoteButton(
                    isQuoted: viewModel.post.isQuoted,
                    platform: viewModel.post.platform,
                    isProcessing: false, // Quote opens compose view, no async processing needed
                    onTap: {
                        onQuote()
                    }
                )
                .accessibilityLabel("Quote")
                .accessibilityHint("Opens the composer with this post quoted")
                .accessibilityAddTraits(viewModel.post.isQuoted ? .isSelected : [])
                .frame(minWidth: 44, maxWidth: 64, alignment: .leading)

                PostShareButton(
                    post: viewModel.post,
                    onTap: onShare
                )
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, -12)
    }

    // MARK: - Accessibility values
    //
    // Mirror the action-bar a11y convention: noun-only label, state+count
    // value, action hint. See UnifiedInteractionButtons / ActionBar.

    fileprivate func smallReplyValue(count: Int, isReplied: Bool) -> String {
        let parts = [
            isReplied ? "You replied" : nil,
            count > 0 ? "\(count) repl\(count == 1 ? "y" : "ies")" : nil,
        ].compactMap { $0 }
        return parts.joined(separator: ", ")
    }

    fileprivate func smallRepostValue(count: Int, isReposted: Bool) -> String {
        let parts = [
            isReposted ? "Reposted" : nil,
            count > 0 ? "\(count) repost\(count == 1 ? "" : "s")" : nil,
        ].compactMap { $0 }
        return parts.joined(separator: ", ")
    }

    fileprivate func smallLikeValue(count: Int, isLiked: Bool) -> String {
        let parts = [
            isLiked ? "Liked" : nil,
            count > 0 ? "\(count) like\(count == 1 ? "" : "s")" : nil,
        ].compactMap { $0 }
        return parts.joined(separator: ", ")
    }
}

/// A view that displays a post action button with count
private struct PostActionButton: View {
    let icon: String
    let count: Int
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text("\(count)")
            }
        }
        .foregroundColor(isActive ? .accentColor : .secondary)
    }
}

/// A view that displays a post action button without count
private struct PostActionIconButton: View {
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
        }
        .foregroundColor(.secondary)
    }
}

// MARK: - Preview
struct PostActionBar_Previews: PreviewProvider {
    static var previews: some View {
        let store = PostActionStore()
        
        VStack(spacing: 16) {
            // Bluesky post with all actions
            PostActionBar(
                post: Post(
                    id: "1",
                    content: "Test post",
                    authorName: "Test User",
                    authorUsername: "testuser",
                    authorProfilePictureURL: "",
                    createdAt: Date(),
                    platform: .bluesky,
                    originalURL: "",
                    attachments: []
                ),
                replyCount: 42,
                repostCount: 123,
                likeCount: 456,
                isReplying: false,
                isReposted: true,
                isLiked: true,
                isReplied: false,
                onReply: {},
                onRepost: {},
                onLike: {},
                onShare: {},
                postActionStore: store
            )

            // Mastodon post with no interactions
            PostActionBar(
                post: Post(
                    id: "2",
                    content: "Test post",
                    authorName: "Test User",
                    authorUsername: "testuser",
                    authorProfilePictureURL: "",
                    createdAt: Date(),
                    platform: .mastodon,
                    originalURL: "",
                    attachments: []
                ),
                replyCount: 0,
                repostCount: 0,
                likeCount: 0,
                isReplying: false,
                isReposted: false,
                isLiked: false,
                isReplied: false,
                onReply: {},
                onRepost: {},
                onLike: {},
                onShare: {},
                postActionStore: store
            )
        }
        .padding()
        .previewLayout(.sizeThatFits)
    }
}

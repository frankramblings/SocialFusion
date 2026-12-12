import SwiftUI

/// A view that displays the content of a post with hashtags and mentions
struct PostContent: View {
    let content: String
    let hashtags: [String]
    let mentions: [String]
    let onHashtagTap: (String) -> Void
    let onMentionTap: (String) -> Void

    var body: some View {
        Text(attributedContent)
            .font(.system(.body, design: .default))
            .textSelection(.enabled)
    }

    private var attributedContent: AttributedString {
        // Strip tags first, then decode entities, so any "&amp;" inside
        // the source HTML doesn't leak through as visible "&amp;" in
        // the rendered string. Previously the local stripHTMLTags only
        // removed tags — entities passed through as visible noise.
        let cleanedContent = content.strippingHTMLTags.decodingHTMLEntities
        var attributedString = AttributedString(cleanedContent)

        // Apply hashtag styling
        for hashtag in hashtags {
            if let range = attributedString.range(of: "#\(hashtag)") {
                attributedString[range].foregroundColor = .blue
                attributedString[range].underlineStyle = .single
            }
        }

        // Apply mention styling
        for mention in mentions {
            if let range = attributedString.range(of: "@\(mention)") {
                attributedString[range].foregroundColor = .blue
                attributedString[range].underlineStyle = .single
            }
        }

        return attributedString
    }
}

/// A view that displays a content warning with expand/collapse functionality
private struct ContentWarningView: View {
    let text: String
    @Binding var isExpanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Warning header
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)

                Text("Content Warning")
                    .font(.headline)
                    .foregroundColor(.orange)

                Spacer()

                Button {
                    HapticEngine.selection.trigger()
                    isExpanded.toggle()
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .foregroundColor(.secondary)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(isExpanded ? "Hide content" : "Show content")
            }

            // Warning text
            Text(text)
                .font(.subheadline)
                .foregroundColor(.secondary)

            // Show/hide button
            Button(action: { isExpanded.toggle() }) {
                Text(isExpanded ? "Show Less" : "Show More")
                    .font(.subheadline)
                    .foregroundColor(.accentColor)
            }
        }
        .padding()
        // systemGray6 adapts to light/dark; Color.gray.opacity
        // shifts brown against dark backgrounds.
        .background(Color(.systemGray6))
        .cornerRadius(8)
    }
}

// MARK: - Preview
struct PostContent_Previews: PreviewProvider {
    static var previews: some View {
        VStack(spacing: 16) {
            // Regular post with hashtags and mentions
            PostContent(
                content: "This is a test post with #hashtags and @mentions",
                hashtags: ["hashtags"],
                mentions: ["mentions"],
                onHashtagTap: { _ in },
                onMentionTap: { _ in }
            )

            // Post with multiple hashtags and mentions
            PostContent(
                content: "Check out #swift #ios and follow @apple @swift",
                hashtags: ["swift", "ios"],
                mentions: ["apple", "swift"],
                onHashtagTap: { _ in },
                onMentionTap: { _ in }
            )

            // Post with no hashtags or mentions
            PostContent(
                content: "This is a regular post without any special formatting",
                hashtags: [],
                mentions: [],
                onHashtagTap: { _ in },
                onMentionTap: { _ in }
            )
        }
        .padding()
        .previewLayout(.sizeThatFits)
    }
}

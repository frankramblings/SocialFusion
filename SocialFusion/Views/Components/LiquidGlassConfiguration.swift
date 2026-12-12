import SwiftUI
import UIKit

// MARK: - Bar appearance
/// Bar styling for SocialFusion.
///
/// On iOS 26+ the system draws navigation and tab bars in Liquid Glass, with
/// scroll-edge effects and the user's glass tint setting, so the app leaves
/// them alone. The overrides here only apply on iOS 17-18.
struct LiquidGlassConfiguration {

    static func configureAppearance() {
        // Apple's adoption guidance for iOS 26+ is to remove custom bar
        // backgrounds and item appearances.
        if #available(iOS 26.0, *) { return }

        configureNavigationBarAppearance()
        configureTabBarAppearance()
    }

    private static func configureNavigationBarAppearance() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()

        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
    }

    private static func configureTabBarAppearance() {
        let appearance = UITabBarAppearance()
        appearance.configureWithTransparentBackground()

        let itemAppearance = UITabBarItemAppearance()
        itemAppearance.normal.iconColor = UIColor.secondaryLabel
        itemAppearance.normal.titleTextAttributes = [
            .foregroundColor: UIColor.secondaryLabel,
            .font: UIFont.systemFont(ofSize: 10, weight: .medium),
        ]
        itemAppearance.selected.iconColor = UIColor.tintColor
        itemAppearance.selected.titleTextAttributes = [
            .foregroundColor: UIColor.tintColor,
            .font: UIFont.systemFont(ofSize: 10, weight: .semibold),
        ]

        appearance.stackedLayoutAppearance = itemAppearance
        appearance.inlineLayoutAppearance = itemAppearance
        appearance.compactInlineLayoutAppearance = itemAppearance

        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        UITabBar.appearance().backgroundColor = UIColor.clear
        UITabBar.appearance().isTranslucent = true
    }
}

// MARK: - App Modifier
struct LiquidGlassAppModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onAppear {
                LiquidGlassConfiguration.configureAppearance()
            }
    }
}

extension View {
    func enableLiquidGlass() -> some View {
        self.modifier(LiquidGlassAppModifier())
    }

    /// Material navigation bar background for iOS 17-18 only. On iOS 26+ the
    /// system bar is Liquid Glass with a scroll-edge effect, and a forced
    /// material background sits on top of it, so this is a no-op there.
    @ViewBuilder
    func legacyNavigationBarMaterial() -> some View {
        if #available(iOS 26.0, *) {
            self
        } else {
            self
                .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        }
    }
}

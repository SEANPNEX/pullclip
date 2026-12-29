import AppKit
import SwiftUI

enum PullclipTheme {
    static let brandAccent = Color(red: 0.357, green: 0.357, blue: 0.969)      // #5B5BF7
    static let brandAccentDeep = Color(red: 0.282, green: 0.282, blue: 0.898)  // #4848E5
    static let brandAccentGlow = Color(red: 0.482, green: 0.482, blue: 1.0)    // #7B7BFF

    static let brandGradient = LinearGradient(
        colors: [brandAccent, brandAccentGlow],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let success = Color(red: 0.122, green: 0.616, blue: 0.333)
    static let warning = Color(red: 0.851, green: 0.467, blue: 0.024)
    static let danger = Color(red: 0.851, green: 0.247, blue: 0.247)

    static let canvasBackground = Color(nsColor: .windowBackgroundColor)
    static let cardSurface = Color(nsColor: .controlBackgroundColor)
    static let sunkenTrack = Color.primary.opacity(0.055)
    static let hairline = Color.primary.opacity(0.09)

    static func siteColor(for site: SiteKind) -> Color {
        switch site {
        case .youtube: return Color(red: 0.90, green: 0.18, blue: 0.18)
        case .x: return Color.primary
        case .bilibili: return Color(red: 0.984, green: 0.447, blue: 0.600)
        case .telegram: return Color(red: 0.133, green: 0.620, blue: 0.851)
        case .other: return brandAccent
        }
    }

    static func siteIcon(for site: SiteKind) -> String {
        switch site {
        case .youtube: return "play.rectangle.fill"
        case .x: return "at"
        case .bilibili: return "tv.fill"
        case .telegram: return "paperplane.fill"
        case .other: return "globe"
        }
    }
}

struct PullclipCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 16
    var padding: CGFloat = 14
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(PullclipTheme.cardSurface)
                    .shadow(
                        color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.05),
                        radius: colorScheme == .dark ? 10 : 12,
                        x: 0,
                        y: colorScheme == .dark ? 4 : 3
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(PullclipTheme.hairline, lineWidth: 1)
            )
    }
}

extension View {
    func pullclipCard(cornerRadius: CGFloat = 16, padding: CGFloat = 14) -> some View {
        modifier(PullclipCardModifier(cornerRadius: cornerRadius, padding: padding))
    }
}

struct TactilePressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct PrimaryActionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .callout.weight(.semibold) : .body.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 14 : 18)
            .padding(.vertical, compact ? 7 : 11)
            .background(
                RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous)
                    .fill(PullclipTheme.brandGradient)
                    .overlay(
                        RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                    )
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.9 : 1.0) : 0.45)
            .scaleEffect(!reduceMotion && isEnabled && configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct SecondaryActionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(PullclipTheme.sunkenTrack)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(PullclipTheme.hairline, lineWidth: 1)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1.0) : 0.45)
            .scaleEffect(!reduceMotion && isEnabled && configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct PillToggleButton: View {
    let title: String
    let isSelected: Bool
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(isSelected ? PullclipTheme.brandAccent.opacity(0.14) : Color.clear)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isSelected ? PullclipTheme.brandAccent.opacity(0.8) : PullclipTheme.hairline,
                            lineWidth: 1
                        )
                )
                .foregroundStyle(isSelected ? PullclipTheme.brandAccent : Color.primary)
        }
        .buttonStyle(TactilePressButtonStyle())
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1.0)
    }
}

struct SiteChip: View {
    let site: SiteKind
    var isDirectGif: Bool = false

    var body: some View {
        let color = isDirectGif ? PullclipTheme.brandAccent : PullclipTheme.siteColor(for: site)
        let icon = isDirectGif ? "sparkles.rectangle.stack.fill" : PullclipTheme.siteIcon(for: site)
        let label = isDirectGif ? "GIF" : site.displayName

        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(label)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.14), in: Capsule())
        .foregroundStyle(color)
    }
}

struct ShimmerBlock: View {
    var cornerRadius: CGFloat = 8
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.primary.opacity(pulse ? 0.11 : 0.055))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
    }
}

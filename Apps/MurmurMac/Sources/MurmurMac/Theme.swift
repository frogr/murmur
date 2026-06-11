import SwiftUI

/// Murmur's visual identity — one place for the brand color, gradient, and
/// reusable surface styles so the whole app reads as a designed product, not
/// stock Mac chrome.
enum MurmurTheme {
    /// Primary brand accent — a vivid emerald green.
    static let accent = Color(red: 0.18, green: 0.78, blue: 0.44)
    /// Secondary stop for gradients — a deeper teal-green.
    static let accent2 = Color(red: 0.07, green: 0.68, blue: 0.55)
    /// Tertiary — a fresh lime for highlights.
    static let accent3 = Color(red: 0.55, green: 0.85, blue: 0.30)

    static let brandGradient = LinearGradient(
        colors: [accent, accent2, accent3],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let subtleBrandGradient = LinearGradient(
        colors: [accent.opacity(0.18), accent2.opacity(0.10)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

/// A branded backdrop: the system base under layered brand-tinted glows and a
/// faint diagonal wash, so the app reads as a designed surface rather than
/// stock dark mode. Adapts to light/dark automatically.
struct MurmurBackground: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.background)
            LinearGradient(
                colors: [
                    MurmurTheme.accent.opacity(0.05),
                    .clear,
                    MurmurTheme.accent2.opacity(0.04)
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [MurmurTheme.accent.opacity(0.16), .clear],
                center: UnitPoint(x: 0.92, y: -0.05),
                startRadius: 0, endRadius: 640
            )
            RadialGradient(
                colors: [MurmurTheme.accent3.opacity(0.07), .clear],
                center: UnitPoint(x: 0.55, y: 0.35),
                startRadius: 0, endRadius: 720
            )
            RadialGradient(
                colors: [MurmurTheme.accent2.opacity(0.12), .clear],
                center: UnitPoint(x: 0.0, y: 1.05),
                startRadius: 0, endRadius: 560
            )
        }
        .ignoresSafeArea()
    }
}

// MARK: - Reusable surfaces

/// A soft, rounded card surface used throughout the app — a faint brand wash
/// over the base fill, a hairline, and a gentle lift so panes read as layered
/// surfaces instead of flat boxes.
struct MurmurCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.background.secondary)
            )
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(MurmurTheme.subtleBrandGradient.opacity(0.35))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(MurmurTheme.accent.opacity(0.10), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
    }
}

/// A page header with a brand-tinted icon chip and title/subtitle, giving each
/// section a consistent, designed top instead of a bare navigation title.
struct PageHeader: View {
    let icon: String
    let title: String
    var subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(MurmurTheme.brandGradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .shadow(color: MurmurTheme.accent.opacity(0.35), radius: 8, y: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(.title2, design: .rounded).weight(.bold))
                if let subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }
}

/// Clean capsule action button used in the notch (and reusable elsewhere).
/// Subtle by default, brand-filled when `prominent`.
struct NotchActionButton: View {
    let icon: String
    let title: String
    var prominent: Bool = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background {
                if prominent {
                    Capsule().fill(MurmurTheme.brandGradient)
                } else {
                    Capsule().fill(.primary.opacity(hovering ? 0.14 : 0.08))
                }
            }
            .overlay {
                if prominent {
                    Capsule().fill(.white.opacity(hovering ? 0.12 : 0))
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .shadow(color: prominent ? MurmurTheme.accent.opacity(0.4) : .clear, radius: 6, y: 2)
    }
}

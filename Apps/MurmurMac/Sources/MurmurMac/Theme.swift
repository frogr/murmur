import AppKit
import SwiftUI

extension Color {
    /// Light/dark adaptive color (resolved live by AppKit).
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

/// Murmur's visual identity — warm paper canvas, one deep green, flat
/// hairline cards. Deliberately quiet: the character comes from the canvas
/// tone, the typography, and the data — not from glows or gradients.
enum MurmurTheme {
    /// Primary brand accent — a deep emerald, dark enough to carry text.
    static let accent = Color(
        light: NSColor(red: 0.075, green: 0.435, blue: 0.333, alpha: 1),
        dark: NSColor(red: 0.22, green: 0.78, blue: 0.55, alpha: 1)
    )
    /// Lighter companion tint for fills and charts.
    static let accentSoft = Color(
        light: NSColor(red: 0.30, green: 0.65, blue: 0.55, alpha: 1),
        dark: NSColor(red: 0.16, green: 0.55, blue: 0.42, alpha: 1)
    )
    /// Secondary stop kept for the few intentional brand-gradient moments.
    static let accent2 = Color(red: 0.07, green: 0.68, blue: 0.55)
    static let accent3 = Color(red: 0.55, green: 0.85, blue: 0.30)

    /// Warm paper window canvas (Wispr-style), not system gray. Dark mode is
    /// deliberately NOT near-black: a warm olive-brown ink that keeps the
    /// paper feel after sunset.
    static let canvas = Color(
        light: NSColor(red: 0.969, green: 0.957, blue: 0.929, alpha: 1),
        dark: NSColor(red: 0.133, green: 0.130, blue: 0.110, alpha: 1)
    )
    /// Card surface sitting on the canvas.
    static let surface = Color(
        light: NSColor(red: 0.992, green: 0.988, blue: 0.973, alpha: 1),
        dark: NSColor(red: 0.184, green: 0.180, blue: 0.155, alpha: 1)
    )
    /// Hairline for card borders and dividers.
    static let hairline = Color(
        light: NSColor(white: 0.0, alpha: 0.09),
        dark: NSColor(white: 1.0, alpha: 0.10)
    )

    static let brandGradient = LinearGradient(
        colors: [accent, accent2, accent3],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

/// One spacing rhythm for the whole app — every page pads and gaps the
/// same way, so nothing reads as a one-off.
enum MurmurLayout {
    /// Outer padding around page content.
    static let pagePadding: CGFloat = 32
    /// Reading-width cap for article-style pages (Stats, Privacy…).
    static let contentWidth: CGFloat = 880
    /// Cap for grouped-Form pages — grouped forms self-limit to ~660pt, so
    /// the page caps tighter to keep the header on the boxes' edge.
    static let formWidth: CGFloat = 724
    /// Vertical gap between page-level blocks.
    static let blockSpacing: CGFloat = 20
}

/// Article-style page scaffold: a scrolling column capped at reading width
/// and CENTERED when the window is wider — resizing adds margin on both
/// sides instead of leaving a dead right gutter.
struct PageColumn<Content: View>: View {
    var width: CGFloat = MurmurLayout.contentWidth
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MurmurLayout.blockSpacing) {
                content
            }
            .frame(maxWidth: width, alignment: .leading)
            .padding(MurmurLayout.pagePadding)
            .frame(maxWidth: .infinity)
        }
    }
}

/// The window backdrop: warm paper with a faint dot grid — graph paper, not
/// a void. The texture is what keeps dark mode from reading as drab; glows
/// read as generated, paper reads as designed.
struct MurmurBackground: View {
    var body: some View {
        ZStack {
            MurmurTheme.canvas
            DotGrid()
        }
        .ignoresSafeArea()
    }
}

/// The graph-paper texture: a sparse grid of 2pt dots at ~4% opacity. Drawn
/// once per resize; never intercepts clicks.
struct DotGrid: View {
    var spacing: CGFloat = 26

    var body: some View {
        Canvas { context, size in
            var y = spacing / 2
            while y < size.height {
                var x = spacing / 2
                while x < size.width {
                    context.fill(
                        Path(ellipseIn: CGRect(x: x, y: y, width: 2.5, height: 2.5)),
                        with: .color(.primary.opacity(0.07))
                    )
                    x += spacing
                }
                y += spacing
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Reusable surfaces

/// Flat card: surface fill + hairline, generous radius, no shadow.
struct MurmurCard<Content: View>: View {
    var padding: CGFloat = 20
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(MurmurTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(MurmurTheme.hairline, lineWidth: 1)
            )
    }
}

/// Small ALL-CAPS, letter-spaced label — the Wispr-style stat caption.
struct StatLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .kerning(1.1)
            .foregroundStyle(.secondary)
    }
}

/// A page header: just a confident title and a quiet subtitle. The icon chip
/// rows were reading as template UI.
struct PageHeader: View {
    let icon: String
    let title: String
    var subtitle: String?
    /// The signature period's color — pass the section's sidebar hue so the
    /// rail and the page visibly belong to each other.
    var tint: Color = MurmurTheme.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            (Text(title) + Text(".").foregroundStyle(tint))
                .font(.system(size: 31, weight: .bold, design: .rounded))
            if let subtitle {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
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
                    Capsule().fill(MurmurTheme.accent)
                } else {
                    Capsule().fill(.primary.opacity(hovering ? 0.14 : 0.08))
                }
            }
            .overlay {
                if prominent {
                    Capsule().fill(.white.opacity(hovering ? 0.10 : 0))
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

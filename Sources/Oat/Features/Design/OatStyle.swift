import AppKit
import SwiftUI

// Oat's look: warm paper behind the content, white cards with hairline
// borders, serif display type for titles, and capsule controls. Everything
// here follows light and dark mode.

extension Color {
    /// The page behind content: warm off-white, warm near-black in dark mode.
    static let oatPaper = Color.dynamic(light: 0xF7F6F1, dark: 0x1C1B19)
    /// The sidebar: a shade deeper than the page.
    static let oatSidebar = Color.dynamic(light: 0xF0EFEA, dark: 0x171615)
    /// The picked place in the sidebar.
    static let oatSelected = Color.dynamic(light: 0xE4E2DB, dark: 0x2D2C29)
    /// Cards and the floating composer.
    static let oatCard = Color.dynamic(light: 0xFFFFFF, dark: 0x272624)
    /// Hover and pressed rows.
    static let oatHover = Color.dynamic(light: 0xEAE8E2, dark: 0x32312E)
    /// One-pixel borders and dividers.
    static let oatHairline = Color.dynamic(light: 0xE0DED7, dark: 0x41403D)
    /// Prominent buttons: near-black on paper, near-white in dark mode.
    static let oatInk = Color.dynamic(light: 0x22211F, dark: 0xECEAE5)
    /// The bar beside each calendar event.
    static let oatEventBar = Color.dynamic(light: 0xA8ADE3, dark: 0x7E85C4)

    /// Transcript: you speak in green, everyone else in terracotta.
    static let oatMeText = Color.dynamic(light: 0x5F7324, dark: 0xA3B962)
    static let oatMeBubble = Color.dynamic(light: 0xE3E8D8, dark: 0x343B29)
    static let oatThemText = Color.dynamic(light: 0xA84539, dark: 0xE08879)
    static let oatThemBubble = Color.dynamic(light: 0xF4DDD7, dark: 0x41302D)

    /// A colour with one sRGB value (0xRRGGBB) for light mode and one for dark.
    static func dynamic(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

extension Font {
    /// Serif display type (New York) for page and meeting titles.
    static func oatDisplay(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
}

/// The reading column: content is centred and never wider than this.
enum OatLayout {
    static let column: CGFloat = 760
    static let cardRadius: CGFloat = 16
}

// MARK: - Surfaces

/// A white rounded card with a hairline border.
struct OatCard: ViewModifier {
    var radius: CGFloat = OatLayout.cardRadius

    func body(content: Content) -> some View {
        content
            .background(Color.oatCard, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.oatHairline))
    }
}

extension View {
    func oatCard(radius: CGFloat = OatLayout.cardRadius) -> some View { modifier(OatCard(radius: radius)) }

    /// Centres content in the reading column on the paper background.
    func oatColumn() -> some View {
        frame(maxWidth: OatLayout.column)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Controls

/// A capsule button with a hairline border ("Resume", recipe chips, filters).
struct PillButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, prominent: prominent)
    }

    private struct PillBody: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.callout)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .foregroundStyle(prominent ? Color.oatPaper : Color.primary)
                .background(background, in: Capsule())
                .overlay(Capsule().strokeBorder(prominent ? Color.clear : Color.oatHairline))
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }

        private var background: Color {
            if prominent { return Color.oatInk.opacity(configuration.isPressed ? 0.75 : 1) }
            return configuration.isPressed || hovering ? .oatHover : .oatCard
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static var pillProminent: PillButtonStyle { PillButtonStyle(prominent: true) }
}

/// A full-width row that highlights on hover, for lists of meetings and events.
struct HoverRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverRow(configuration: configuration)
    }

    private struct HoverRow: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(configuration.isPressed || hovering ? Color.oatHover : .clear)
                        .padding(.horizontal, -8)
                )
                .onHover { hovering = $0 }
        }
    }
}

extension ButtonStyle where Self == HoverRowStyle {
    static var hoverRow: HoverRowStyle { HoverRowStyle() }
}

/// A rounded square with a letter or symbol, beside each meeting.
struct MeetingTile: View {
    let title: String
    let symbol: String?
    var size: CGFloat = 40

    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Color.oat.opacity(0.12))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.oat.opacity(0.18)))
            .overlay {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: size * 0.42)).foregroundStyle(Color.oat)
                } else {
                    Text(title.prefix(1).uppercased())
                        .font(.oatDisplay(size * 0.5))
                        .foregroundStyle(Color.oat)
                }
            }
            .frame(width: size, height: size)
    }
}

// MARK: - Ask bar

/// The floating "Ask anything" composer at the bottom of Home and of each
/// meeting, with one recipe as a shortcut.
struct AskBar: View {
    var placeholder = "Ask anything"
    var recipe: String?
    let onSubmit: (String) -> Void
    var onRecipe: (() -> Void)?

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($focused)
                .focusEffectDisabled()
                .onSubmit(submit)
            if !text.isEmpty {
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill").font(.title2).foregroundStyle(Color.oat)
                }
                .buttonStyle(.plain)
            } else if let recipe, let onRecipe {
                Button(action: onRecipe) {
                    Label(recipe, systemImage: "wand.and.stars")
                }
                .buttonStyle(.pill)
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .frame(height: 52)
        .background(Color.oatCard, in: Capsule())
        .overlay(Capsule().strokeBorder(focused ? Color.oat.opacity(0.5) : Color.oatHairline))
        .shadow(color: .black.opacity(0.06), radius: 14, y: 4)
        .frame(maxWidth: 680)
        .padding(.horizontal, 24)
        .padding(.bottom, 18)
        .animation(.easeOut(duration: 0.15), value: text.isEmpty)
    }

    private func submit() {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        text = ""
        onSubmit(question)
    }
}

/// Fades content out under the floating Ask bar so text doesn't collide with it.
struct BottomFade: View {
    var body: some View {
        LinearGradient(colors: [Color.oatPaper.opacity(0), Color.oatPaper], startPoint: .top, endPoint: .bottom)
            .frame(height: 70)
            .allowsHitTesting(false)
    }
}

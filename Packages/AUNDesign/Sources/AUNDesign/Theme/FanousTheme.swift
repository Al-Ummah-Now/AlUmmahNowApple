import SwiftUI

/// The theme a window draws with: the site theme an admin set, in the light or dark mode the person chose.
/// Every value comes from the generated registry (`Generated/FanousThemes.swift`), never from literals here.
///
/// It points at the theme's one shared set of tokens instead of holding them. The tokens are 12 KB, and a view that
/// reads the theme keeps it inside itself, as does every view around that one, so the home hero alone needed more than
/// 100 KB of stack for each step of its layout. An iPhone's main thread has 1 MB: the app ran out of it and stopped as
/// home appeared, while a Mac and a simulator (8 MB) never did.
public struct FanousTheme: Sendable, Equatable {
    private final class Shared: Sendable {
        let tokens: FanousThemeTokens
        init(_ id: FanousThemeID) { tokens = id.tokens }
    }
    private static let shared = Dictionary(uniqueKeysWithValues: FanousThemeID.allCases.map { ($0, Shared($0)) })

    private let shared: Shared
    public let isDark: Bool

    public init(_ id: FanousThemeID, dark: Bool) {
        shared = Self.shared[id] ?? Shared(id)
        isDark = dark
    }

    public var tokens: FanousThemeTokens { shared.tokens }

    public var id: FanousThemeID { shared.tokens.id }
    public var mode: FanousModeTokens { isDark ? shared.tokens.dark : shared.tokens.light }
    // Straight from the shared tokens, so that reading one part never copies the whole mode
    public var colors: FanousPalette { isDark ? shared.tokens.dark.colors : shared.tokens.light.colors }
    public var parts: FanousParts { isDark ? shared.tokens.dark.parts : shared.tokens.light.parts }
    public var material: FanousMaterial { isDark ? shared.tokens.dark.material : shared.tokens.light.material }
    public var player: FanousPlayerTokens { shared.tokens.player }
    public var radius: FanousRadii { shared.tokens.radius }

    /// The circle behind a name's first letter. A light card is as white as a raised surface, so there the circle has the
    /// icon tiles' tint. It is opaque: it also stands on the header and over a picture.
    public var initialFill: FanousRGBA { isDark ? colors.surfaceRaised : colors.accent.over(colors.surfaceRaised, opacity: 0.14) }
    /// The letter in that circle. The accent itself is too close to the circle in some themes.
    public var initialText: FanousRGBA { colors.link }
    /// A ring round that circle where it stands on a card or a page of nearly its own colour, as in the live chat.
    public var initialEdge: FanousRGBA { colors.link.over(colors.surface, opacity: 0.7) }

    public static func == (lhs: FanousTheme, rhs: FanousTheme) -> Bool { lhs.id == rhs.id && lhs.isDark == rhs.isDark }
}

extension EnvironmentValues {
    /// Set once per window by `fanousRoot`; views read it instead of fixed colours.
    @Entry public var fanous = FanousTheme(.fallback, dark: false)
}

extension Color {
    public init(_ value: FanousRGBA) {
        self.init(.sRGB, red: value.red, green: value.green, blue: value.blue, opacity: value.alpha)
    }
}

extension FanousRGBA {
    /// WCAG 2.1 relative luminance.
    public var luminance: Double {
        func channel(_ value: Double) -> Double { value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }

    public func contrast(with other: FanousRGBA) -> Double {
        let (high, low) = (max(luminance, other.luminance), min(luminance, other.luminance))
        return (high + 0.05) / (low + 0.05)
    }

    /// This colour composited over an opaque one, as the screen shows it.
    public func over(_ base: FanousRGBA, opacity: Double = 1) -> FanousRGBA {
        let alpha = alpha * opacity
        let mix = { (top: Double, bottom: Double) in top * alpha + bottom * (1 - alpha) }
        let hex =
            (UInt32((mix(red, base.red) * 255).rounded()) << 16) | (UInt32((mix(green, base.green) * 255).rounded()) << 8)
            | UInt32((mix(blue, base.blue) * 255).rounded())
        return FanousRGBA(hex)
    }
}

/// A semantic colour that resolves against the window's theme, so `Fanous.textPrimary` follows `site.theme`
/// and the colour scheme without any view holding the theme.
public struct FanousRole: ShapeStyle {
    let key: KeyPath<FanousPalette, FanousRGBA> & Sendable
    public func resolve(in environment: EnvironmentValues) -> Color { Color(environment.fanous.colors[keyPath: key]) }
}

/// A component part colour (`--fanous-c-*`) that resolves against the window's theme.
public struct FanousPartRole: ShapeStyle {
    let key: KeyPath<FanousParts, FanousRGBA> & Sendable
    public func resolve(in environment: EnvironmentValues) -> Color { Color(environment.fanous.parts[keyPath: key]) }
}

/// A colour the theme works out from its tokens.
public struct FanousDerivedRole: ShapeStyle {
    let key: KeyPath<FanousTheme, FanousRGBA> & Sendable
    public func resolve(in environment: EnvironmentValues) -> Color { Color(environment.fanous[keyPath: key]) }
}

/// Fanous semantic colours, by the names the web uses.
public enum Fanous {
    public static let background = FanousRole(key: \.background)
    public static let surface = FanousRole(key: \.surface)
    public static let surfaceRaised = FanousRole(key: \.surfaceRaised)
    public static let textPrimary = FanousRole(key: \.textPrimary)
    public static let textSecondary = FanousRole(key: \.textSecondary)
    public static let textMuted = FanousRole(key: \.textMuted)
    public static let link = FanousRole(key: \.link)
    public static let primary = FanousRole(key: \.primary)
    public static let onPrimary = FanousRole(key: \.onPrimary)
    public static let accent = FanousRole(key: \.accent)
    public static let motif = FanousRole(key: \.motif)
    public static let errorText = FanousRole(key: \.errorText)
    /// The notification badge, red as the web's (`--fanous-c-button-destructive-bg` / `-text`) in every theme and mode.
    public static let badge = FanousPartRole(key: \.buttonDestructiveBg)
    public static let onBadge = FanousPartRole(key: \.buttonDestructiveText)
    public static let successText = FanousRole(key: \.successText)
    public static let live = FanousRole(key: \.live)
    public static let onLive = FanousRole(key: \.onLive)
    public static let outline = FanousRole(key: \.outline)
    public static let divider = FanousRole(key: \.divider)
    public static let focusRing = FanousRole(key: \.focusRing)
    public static let initialFill = FanousDerivedRole(key: \.initialFill)
    public static let initialText = FanousDerivedRole(key: \.initialText)
    public static let initialEdge = FanousDerivedRole(key: \.initialEdge)

    public static func part(_ key: KeyPath<FanousParts, FanousRGBA> & Sendable) -> FanousPartRole { FanousPartRole(key: key) }
}

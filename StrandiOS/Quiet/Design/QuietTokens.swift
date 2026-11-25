import SwiftUI

// MARK: - Quiet design tokens
//
// The Quiet shell is the second redesign of the iOS app: near-black, one accent per screen, and every
// screen built from the same three things — one number, one sentence, one line. The line is always
// drawn in the same grammar: a grey line is history, a soft band is the wearer's normal (or a
// target), and the coloured dot is the wearer right now.
//
// Every colour, size and font the Quiet screens use is declared here. Screens never hardcode one.

/// Colours and layout constants for the Quiet shell.
enum Quiet {

    static func hex(_ value: UInt32, _ opacity: Double = 1) -> Color {
        Color(.sRGB,
              red: Double((value >> 16) & 0xFF) / 255,
              green: Double((value >> 8) & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255,
              opacity: opacity)
    }

    // MARK: Ground and text

    /// The screen ground.
    static let ground = hex(0x0B0C0E)
    static let textPrimary = hex(0xECEEF1)
    /// Labels, captions and units. 6.2:1 on the ground.
    static let textSecondary = hex(0x8B919B)

    // MARK: Lines and fills

    /// Section rules.
    static let hairline = Color.white.opacity(0.07)
    /// Rules between rows inside a section.
    static let hairlineSoft = Color.white.opacity(0.05)
    /// An empty track (the full extent a value could take).
    static let track = Color.white.opacity(0.09)
    /// A reference range behind a line chart: the wearer's normal, a zone, a target.
    static let band = Color.white.opacity(0.09)
    /// The same reference range at row scale, where it needs to read at 6pt tall.
    static let bandStrong = Color.white.opacity(0.15)
    /// History: every chart line.
    static let line = hex(0xECEEF1, 0.45)
    /// A projection (the dotted continuation of a line).
    static let projection = hex(0xECEEF1, 0.4)
    /// The primary button fill and the outline of the secondary one.
    static let buttonFill = hex(0xECEEF1)
    static let buttonOutline = Color.white.opacity(0.22)

    // MARK: Accents — one per screen

    /// Recovery in its good band, and Fuel.
    static let mint = hex(0x7FE0B5)
    /// Recovery in its middle band.
    static let sand = hex(0xE6CF8F)
    /// Recovery in its low band. Soft on purpose: a rough day should not shout.
    static let rose = hex(0xF2A0A0)
    /// Sleep.
    static let lavender = hex(0xA9A6F5)
    /// Strain and live heart rate.
    static let amber = hex(0xF0B37E)

    // MARK: Sleep stages — lighter means deeper

    static let stageAwake = hex(0x7C8390)
    static let stageLight = hex(0x62618D)
    static let stageREM = hex(0x8684C2)
    static let stageDeep = lavender

    // MARK: Layout

    /// The page's side margin.
    static let margin: CGFloat = 28
    static let hairlineWidth: CGFloat = 1
    /// A plain row (label left, value right).
    static let rowHeight: CGFloat = 46
    /// A row carrying a second line of text.
    static let rowHeightTall: CGFloat = 58
    /// Buttons and anything else meant to be tapped.
    static let minTap: CGFloat = 44
    static let buttonHeight: CGFloat = 52
    /// The custom tab bar, above the home indicator.
    static let tabBarHeight: CGFloat = 56
    /// The vertical gap between a screen's blocks.
    static let blockGap: CGFloat = 26

    /// The accent for a recovery score: mint from 67, sand from 34, rose below. Neutral when unscored.
    static func recoveryAccent(_ score: Double?) -> Color {
        guard let score else { return textSecondary }
        if score >= 67 { return mint }
        if score >= 34 { return sand }
        return rose
    }
}

/// Type styles for the Quiet shell. The system face stands in for Inter and its serif for the
/// sentence, so no font ships with the shell.
enum QuietType {
    /// The one number. Thin, tight, large.
    static func hero(_ size: CGFloat = 128) -> Font { .system(size: size, weight: .thin) }
    /// Tracking for a hero numeral of `size` (-0.05em).
    static func heroTracking(_ size: CGFloat) -> CGFloat { -size * 0.05 }
    /// The unit beside the number ("%", "bpm").
    static let unit = Font.system(size: 22, weight: .light)
    /// The one sentence.
    static let sentence = Font.system(size: 25, weight: .regular, design: .serif).italic()
    /// A sentence used as a screen's headline, where no number leads (Trends).
    static let sentenceLarge = Font.system(size: 30, weight: .regular, design: .serif).italic()
    /// The same voice as an aside: the Today nudge.
    static let aside = Font.system(size: 17, weight: .regular, design: .serif).italic()
    /// The accent overline above the number. Set uppercase with `labelTracking`.
    static let label = Font.system(size: 12, weight: .medium)
    static let labelTracking: CGFloat = 1.2
    static let body = Font.system(size: 14)
    static let secondary = Font.system(size: 13)
    static let caption = Font.system(size: 12)
    /// Chart axis text.
    static let axis = Font.system(size: 11)
    /// A value in a three-up strip.
    static let stripValue = Font.system(size: 22)
    /// A value at the right of a tall row.
    static let rowValue = Font.system(size: 20, weight: .light)
    /// A value heading a Trends row.
    static let trendValue = Font.system(size: 30, weight: .light)
    static let button = Font.system(size: 15, weight: .semibold)
    static let tab = Font.system(size: 12, weight: .medium)
    /// Text typed into a field.
    static let field = Font.system(size: 20, weight: .light)
    /// The small chevrons that step a day or a night.
    static let chevron = Font.system(size: 11, weight: .semibold)
}


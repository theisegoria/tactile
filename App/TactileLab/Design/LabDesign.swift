import SwiftUI

/// Tactile Lab's design tokens: one place for spacing, shape, colour and
/// motion. Views use these instead of literal numbers.
///
/// - Spacing is an 8 pt grid (with a 4 pt half step for tight pairs).
/// - Content (cards, charts, timelines) sits on plain surfaces; Liquid Glass
///   is reserved for the control layer (toolbar, status bar, floating
///   controls), never stacked on itself.
/// - The accent is signal orange; charts use `LabPalette`.
enum LabSpacing {
    /// 4 pt: icon-to-label, tight pairs.
    static let xxs: CGFloat = 4
    /// 8 pt: within a group.
    static let xs: CGFloat = 8
    /// 12 pt: between rows of a card.
    static let s: CGFloat = 12
    /// 16 pt: card padding, between cards.
    static let m: CGFloat = 16
    /// 24 pt: page margins.
    static let l: CGFloat = 24
    /// 32 pt: between page sections.
    static let xl: CGFloat = 32
}

enum LabRadius {
    /// Content cards.
    static let card: CGFloat = 16
    /// Banners and grouped controls.
    static let banner: CGFloat = 12
    /// Small tiles and swatches.
    static let tile: CGFloat = 10
    /// Chips and tags.
    static let chip: CGFloat = 6
}

enum LabLayout {
    /// Widest a page's content column grows before centring.
    static let maxContentWidth: CGFloat = 1200
    /// Smallest window that every screen is laid out for.
    static let minimumWindow = CGSize(width: 860, height: 660)
    /// Default window (fits a 1440 × 900 screen with the menu bar and Dock).
    static let defaultWindow = CGSize(width: 1180, height: 780)
    /// Card column minimum before a two-column layout wraps.
    static let cardMinWidth: CGFloat = 320
    /// Height of a card's chart.
    static let chartHeight: CGFloat = 170
}

/// Colour: semantic system colours plus one accent and a fixed chart palette.
enum LabPalette {
    /// Signal orange, tuned per appearance (the asset catalog's AccentColor
    /// holds the same values for AppKit chrome).
    static let accent = Color("AccentColor")
    /// Trigger resistance in charts.
    static let resistance = accent
    /// Vibration and haptic waveforms in charts.
    static let vibration = Color.indigo
    /// Left actuator / L2 in two-sided charts.
    static let left = Color.teal
    /// Right actuator / R2 in two-sided charts.
    static let right = accent
    /// The live position marker in charts.
    static let live = Color.red
    /// Content card surface (a plain fill, not glass).
    static let cardFill = AnyShapeStyle(.background.secondary)
    /// Card outline.
    static let cardStroke = AnyShapeStyle(.separator)
    /// Notices that need attention (not errors).
    static let caution = Color.yellow
    /// Errors.
    static let danger = Color.red
    /// Things that are fine.
    static let success = Color.green
}

enum LabMotion {
    /// State changes (selection, toggles, appearing rows).
    static let state = Animation.snappy(duration: 0.25)
    /// Larger content changes (switching screens, expanding sections).
    static let content = Animation.smooth(duration: 0.35)

    /// `animation` unless Reduce Motion is on.
    static func respecting(_ reduceMotion: Bool, _ animation: Animation = state) -> Animation? {
        reduceMotion ? nil : animation
    }
}

/// Number formatting shared by every screen (always with units).
enum LabFormat {
    static func ms(_ value: Double, digits: Int = 1) -> String {
        Measurement(value: value, unit: UnitDuration.milliseconds)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(digits))))
    }

    static func hz(_ value: Double, digits: Int = 0) -> String {
        Measurement(value: value, unit: UnitFrequency.hertz)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(digits))))
    }

    static func percent(_ fraction: Double) -> String { fraction.formatted(.percent.precision(.fractionLength(0))) }

    static func decibels(_ value: Double, digits: Int = 1) -> String {
        "\(value.formatted(.number.precision(.fractionLength(digits)).sign(strategy: .always(includingZero: false)))) dB"
    }
}

extension View {
    /// The plain content surface every card sits on.
    func labCardSurface(cornerRadius: CGFloat = LabRadius.card) -> some View {
        background(LabPalette.cardFill, in: .rect(cornerRadius: cornerRadius))
            .overlay { RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(LabPalette.cardStroke, lineWidth: 0.5) }
    }

    /// A tinted notice surface (banners inside content: not glass).
    func labNoticeSurface(_ tint: Color) -> some View {
        background(tint.opacity(0.12), in: .rect(cornerRadius: LabRadius.banner))
            .overlay { RoundedRectangle(cornerRadius: LabRadius.banner).strokeBorder(tint.opacity(0.35), lineWidth: 0.5) }
    }

    /// Page padding and width used by every scrolling screen.
    func labPage() -> some View {
        padding(LabSpacing.l)
            .frame(maxWidth: LabLayout.maxContentWidth)
            .frame(maxWidth: .infinity)
    }
}

import SwiftUI

/// The content card every screen uses: a plain surface (content is never
/// glass; glass is for the control layer), `LabSpacing.m` padding, a hairline
/// border. `tint` washes the surface lightly for state (e.g. a player colour).
struct LabCard<Content: View, Accessory: View>: View {
    let title: String
    var symbol: String?
    var subtitle: String?
    var tint: Color = .clear
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: LabSpacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: LabSpacing.xs) {
                LabSectionHeader(title: title, symbol: symbol, subtitle: subtitle)
                Spacer(minLength: LabSpacing.xs)
                accessory()
            }
            content()
        }
        .padding(LabSpacing.m)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(tint.opacity(0.5), in: .rect(cornerRadius: LabRadius.card))
        .labCardSurface()
    }
}

extension LabCard where Accessory == EmptyView {
    init(title: String, symbol: String? = nil, subtitle: String? = nil, tint: Color = .clear, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, symbol: symbol, subtitle: subtitle, tint: tint, accessory: { EmptyView() }, content: content)
    }
}

/// A card or page section title with an optional symbol and one-line explanation.
struct LabSectionHeader: View {
    let title: String
    var symbol: String?
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let symbol {
                Label { Text(LocalizedStringKey(title)) } icon: { Image(systemName: symbol).foregroundStyle(.tint) }
                    .font(.headline)
            } else { Text(LocalizedStringKey(title)).font(.headline) }
            if let subtitle {
                Text(LocalizedStringKey(subtitle)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A page header: large title, explanation, trailing controls. Same rhythm as Players.
struct LabPageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(LocalizedStringKey(title)).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(LocalizedStringKey(subtitle)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 24)
            trailing()
        }
    }
}

/// A compact metric: caption label over a monospaced value.
struct LabMetric: View {
    let label: String
    let value: String
    var warning = false
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(LocalizedStringKey(label)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: LabSpacing.xxs) {
                if warning { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Warning") }
                Text(value).font(.callout.monospacedDigit().weight(.medium)).foregroundStyle(warning ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
            }
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A key/value row for detail grids.
struct LabDetailRow: View {
    let label: String
    let value: String
    var body: some View {
        GridRow {
            Text(LocalizedStringKey(label)).foregroundStyle(.secondary).gridColumnAlignment(.leading)
            Text(value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

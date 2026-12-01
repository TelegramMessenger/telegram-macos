import HarnessCore
import SwiftUI

struct Card<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }
}

struct IconBadge: View {
    let symbol: String
    var gradient: LinearGradient = Palette.brand
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(gradient, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

struct PageHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 22, weight: .semibold))
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingIcon: View {
    let symbol: String
    var color: Color = Palette.accent
    var size: CGFloat = 24

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    }
}

struct SettingRow<Accessory: View>: View {
    let symbol: String
    let color: Color
    let title: String
    var subtitle: String?
    let accessory: Accessory

    init(_ title: String, symbol: String, color: Color, subtitle: String? = nil, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.symbol = symbol
        self.color = color
        self.subtitle = subtitle
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 12) {
            SettingIcon(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            accessory
        }
        .padding(.vertical, 2)
    }
}

extension SettingRow where Accessory == EmptyView {
    init(_ title: String, symbol: String, color: Color, subtitle: String? = nil) {
        self.init(title, symbol: symbol, color: color, subtitle: subtitle) { EmptyView() }
    }
}

struct Pill: View {
    let text: String
    var color: Color = Palette.mint

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
    }
}

struct FormNote: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

enum Palette {
    static let accent = Color(red: 0.16, green: 0.62, blue: 0.95)
    static let violet = Color(red: 0.49, green: 0.36, blue: 0.98)
    static let mint = Color(red: 0.20, green: 0.80, blue: 0.62)
    static let amber = Color(red: 0.98, green: 0.69, blue: 0.20)
    static let rose = Color(red: 0.96, green: 0.36, blue: 0.42)
    static let hero = LinearGradient(colors: [Color(red: 0.06, green: 0.09, blue: 0.20), Color(red: 0.13, green: 0.10, blue: 0.32), Color(red: 0.05, green: 0.24, blue: 0.40)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let brand = LinearGradient(colors: [accent, violet], startPoint: .topLeading, endPoint: .bottomTrailing)

}

extension Section {
    var color: Color {
        Color(nsColor: nsColor)
    }
}

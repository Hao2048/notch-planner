import SwiftUI

struct PanelButton: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var appearance

    func makeBody(configuration: Configuration) -> some View {
        let theme = PanelTheme(dark: appearance == .dark)
        return configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 15)
            .frame(minHeight: 32)
            .foregroundStyle(primary ? theme.accentInk : theme.ink)
            .background(primary ? theme.action : theme.accentPlate, in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.79 : 1) : 0.49)
            .contentShape(Rectangle())
    }
}

struct PanelTheme {
    let dark: Bool

    var surface: Color { dark ? .clear : rgb(0xFCFCFE) }
    var header: Color { dark ? .clear : rgb(0xF1F3FB) }
    var row: Color { dark ? rgb(0x202024) : .white }
    var ink: Color { dark ? rgb(0xF3F3F8) : rgb(0x202134) }
    var muted: Color { dark ? rgb(0xA7A7AF) : rgb(0x62667D) }
    var line: Color { ink.opacity(dark ? 0.11 : 0.10) }
    var accent: Color { dark ? rgb(0x72BEFF) : rgb(0x4E53CB) }
    var accentPlate: Color { dark ? rgb(0x272B32) : rgb(0xE9EBFF) }
    var action: Color { dark ? rgb(0x72BEFF) : rgb(0x565AD4) }
    var accentInk: Color { dark ? rgb(0x071C2F) : .white }

    var calendar: Color { rgb(0xFF736D) }
    var reminders: Color { rgb(0x70BDFF) }

    func priority(_ value: Priority) -> Color {
        switch value {
        case .high: return dark ? rgb(0xFF9087) : rgb(0xC7423F)
        case .normal: return dark ? rgb(0xE8BE78) : rgb(0xA16406)
        case .low: return muted
        }
    }

    private func rgb(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 255) / 255,
            green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255
        )
    }
}

// A small paper calendar drawn at the window's backing scale.
struct CalendarMark: View {
    let theme: PanelTheme
    let symbol: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(theme.accentPlate)
                .frame(width: 72, height: 65)
                .rotationEffect(.degrees(-14))
                .offset(x: -6, y: 1)
            VStack(spacing: 0) {
                UnevenRoundedRectangle(topLeadingRadius: 11, topTrailingRadius: 11)
                    .fill(theme.action)
                    .frame(height: 17)
                VStack(spacing: 6) {
                    ForEach(0..<2) { row in
                        HStack(spacing: 7) {
                            ForEach(0..<4) { col in
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(row == 0 && col == 1 ? theme.action : theme.muted.opacity(0.28))
                                    .frame(width: 7, height: 7)
                            }
                        }
                    }
                }.frame(maxHeight: .infinity)
            }
            .frame(width: 72, height: 65)
            .background(theme.row, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(theme.line))
            .overlay(alignment: .top) {
                HStack(spacing: 31) {
                    ForEach(0..<2) { _ in
                        Capsule().fill(theme.ink).frame(width: 5, height: 13)
                    }
                }.offset(y: -6)
            }
            .shadow(color: .black.opacity(0.11), radius: 6, y: 4)
            .rotationEffect(.degrees(6))
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(theme.accentInk)
                .frame(width: 33, height: 33)
                .background(theme.action, in: Circle())
                .overlay(Circle().stroke(theme.surface, lineWidth: 3))
                .offset(x: 32, y: 24)
        }
        .frame(width: 108, height: 88)
        .accessibilityHidden(true)
    }
}

struct PlannerGlyph: View {
    let date: Date?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(LinearGradient(colors: [.white, Color(white: 0.90)], startPoint: .top, endPoint: .bottom))
            if let date {
                VStack(spacing: -1) {
                    Text("\(Calendar.current.component(.month, from: date))月")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(Color(red: 0.85, green: 0.18, blue: 0.16))
                    Text(String(Calendar.current.component(.day, from: date)))
                        .font(.system(size: 22, weight: .medium, design: .rounded)).foregroundStyle(.black)
                }
            } else {
                VStack(spacing: 4) {
                    ForEach([Color.blue, .orange, .red], id: \.self) { color in
                        HStack(spacing: 4) {
                            Circle().strokeBorder(color, lineWidth: 1).frame(width: 7, height: 7)
                                .overlay(Circle().fill(color).frame(width: 3, height: 3))
                            Capsule().fill(.black.opacity(0.24)).frame(width: 18, height: 1.5)
                        }
                    }
                }
            }
        }.frame(width: 44, height: 44).accessibilityHidden(true)
    }
}

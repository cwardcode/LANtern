import SwiftUI

extension Color {
    init(hex: String) {
        let v = UInt32(hex.prefix(6), radix: 16) ?? 0x888888
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    var hex: String {
        let c = UIColor(self).cgColor.components ?? [0, 0, 0]
        let rgb = c.count >= 3 ? c : [c[0], c[0], c[0]]
        return String(format: "%02X%02X%02X", Int(rgb[0] * 255), Int(rgb[1] * 255), Int(rgb[2] * 255))
    }

    static let accentGreen = Color(red: 0.0, green: 0.68, blue: 0.43)
}

struct Card<Content: View>: View {
    var title: String?
    var icon: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Label(title, systemImage: icon ?? "circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct ScreenBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
}

extension View {
    func screenBackground() -> some View { modifier(ScreenBackground()) }
    func comfortableTap() -> some View { frame(minHeight: 44) }
}

struct ProgressRing: View {
    var value: Double?  // 0...1; nil means no active job
    var tint: Color

    var body: some View {
        let progress = max(0, min(1, value ?? 0))
        ZStack {
            Circle().stroke(tint.opacity(0.15), lineWidth: 14)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(tint, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.6), value: progress)
            VStack(spacing: 0) {
                Text(value == nil ? "—" : "\(Int(progress * 100))%").font(.largeTitle.weight(.bold))
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.6)
                    .accessibilityLabel(value == nil ? "No active job" : "\(Int(progress * 100)) percent")
            }
        }
    }
}

struct StatusPill: View {
    var text: String
    var color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.footnote.weight(.semibold))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(color.opacity(0.15), in: Capsule())
    }
}

/// A filament spool swatch.
struct SpoolView: View {
    var colorHex: String
    var empty = false

    var body: some View {
        ZStack {
            Circle().fill(empty ? Color.gray.opacity(0.2) : Color(hex: colorHex))
            Circle().fill(Color(.secondarySystemGroupedBackground)).frame(width: 14, height: 14)
            Circle().stroke(.black.opacity(0.12), lineWidth: 1)
        }
    }
}

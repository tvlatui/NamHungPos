import SwiftUI
import UIKit

enum NHThemeId: String, CaseIterable, Identifiable {
    case daylight
    case warm
    case blue
    case compact
    case dark
    case classic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "Mặc định"
        case .daylight: return "Daylight"
        case .warm: return "Ấm áp"
        case .blue: return "Sáng"
        case .compact: return "Nhanh gọn"
        case .dark: return "Nền tối"
        }
    }

    var primarySwatch: Color {
        switch self {
        case .classic: return Color(hex: 0x002F87)
        case .daylight: return Color(hex: 0xF4F1EA)
        case .warm: return Color(hex: 0xF6F5F2)
        case .blue: return Color(hex: 0xF8FAFC)
        case .compact: return Color(hex: 0xF4F4F5)
        case .dark: return Color(hex: 0x0F172A)
        }
    }

    var accentSwatch: Color {
        switch self {
        case .classic: return Color(hex: 0xFF6A00)
        case .daylight: return Color(hex: 0xD97706)
        case .warm: return Color(hex: 0xC2410C)
        case .blue: return Color(hex: 0x1D4ED8)
        case .compact: return Color(hex: 0x0F766E)
        case .dark: return Color(hex: 0xEA580C)
        }
    }

    var colorScheme: ColorScheme {
        self == .dark ? .dark : .light
    }

    var bg: Color {
        switch self {
        case .classic: return Color(hex: 0xF3F6FB)
        case .daylight: return Color(hex: 0xF4F1EA)
        case .warm: return Color(hex: 0xF6F5F2)
        case .blue: return Color(hex: 0xF8FAFC)
        case .compact: return Color(hex: 0xF4F4F5)
        case .dark: return Color(hex: 0x0F172A)
        }
    }

    var surface: Color {
        switch self {
        case .dark: return Color(hex: 0x1E293B)
        default: return Color.white
        }
    }

    var surface2: Color {
        switch self {
        case .classic: return Color(hex: 0xEEF2F7)
        case .daylight: return Color(hex: 0xEFECE5)
        case .warm: return Color(hex: 0xEFEDE8)
        case .blue: return Color(hex: 0xF1F5F9)
        case .compact: return Color(hex: 0xECECEE)
        case .dark: return Color(hex: 0x0B1220)
        }
    }

    var ink: Color {
        switch self {
        case .dark: return Color(hex: 0xF8FAFC)
        case .daylight: return Color(hex: 0x121721)
        case .warm: return Color(hex: 0x171614)
        case .compact: return Color(hex: 0x18181B)
        default: return Color(hex: 0x0F172A)
        }
    }

    var muted: Color {
        switch self {
        case .dark: return Color(hex: 0x94A3B8)
        case .daylight: return Color(hex: 0x6B7280)
        case .warm: return Color(hex: 0x5F5B55)
        case .compact: return Color(hex: 0x52525B)
        default: return Color(hex: 0x64748B)
        }
    }

    var line: Color {
        switch self {
        case .dark: return Color(hex: 0x94A3B8).opacity(0.20)
        case .daylight: return Color(hex: 0x121721).opacity(0.10)
        case .warm: return Color(hex: 0x171614).opacity(0.11)
        default: return Color(hex: 0x0F172A).opacity(0.10)
        }
    }

    var accent: Color { accentSwatch }

    var accentSoft: Color {
        accent.opacity(self == .dark ? 0.20 : 0.12)
    }

    var danger: Color {
        self == .dark ? Color(hex: 0xF87171) : Color(hex: 0xDC2626)
    }

    var dangerSoft: Color {
        danger.opacity(self == .dark ? 0.18 : 0.10)
    }

    var success: Color {
        if self == .dark { return Color(hex: 0x4ADE80) }
        if self == .daylight { return Color(hex: 0x059669) }
        return Color(hex: 0x15803D)
    }

    var successSoft: Color {
        success.opacity(self == .dark ? 0.16 : 0.11)
    }

    var warning: Color {
        self == .dark ? Color(hex: 0xFBBF24) : Color(hex: 0xD97706)
    }

    var info: Color {
        self == .dark ? Color(hex: 0x38BDF8) : Color(hex: 0x0284C7)
    }

    var secondaryFill: Color {
        switch self {
        case .classic: return Color(hex: 0x002F87)
        case .daylight: return Color(hex: 0x0284C7)
        case .warm: return Color(hex: 0x2C2925)
        case .blue: return Color(hex: 0x1E293B)
        case .compact: return Color(hex: 0x27272A)
        case .dark: return Color(hex: 0x334155)
        }
    }

    var costText: Color {
        switch self {
        case .dark: return Color(hex: 0x94A3B8).opacity(0.85)
        case .daylight: return Color(hex: 0x6B7280).opacity(0.88)
        case .classic: return Color(hex: 0x002F87).opacity(0.72)
        case .warm: return Color(hex: 0x78716C).opacity(0.85)
        case .blue: return Color(hex: 0x475569).opacity(0.82)
        case .compact: return Color(hex: 0x52525B).opacity(0.82)
        }
    }
}

// MARK: - Unified Crisp Solid Button Styles (Zero faded/washed-out buttons)

enum NHButtonRole {
    case primary     // Solid theme accent + white text (Bán ngay, Lưu, Thu nợ, Hoàn thành)
    case secondary   // Solid deep slate/navy + white text (Sửa, In, Điều chỉnh, VietQR)
    case danger      // Solid red + white text (Xóa, Hủy, Ghi nợ)
    case outline     // High-contrast surface + solid 1.5px border + ink text (Đóng, Bỏ chọn)
}

struct NHActionButtonStyle: ButtonStyle {
    let role: NHButtonRole
    let theme: NHThemeId
    var compact: Bool = false
    var fullWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .caption.weight(.bold) : .subheadline.weight(.bold))
            .foregroundColor(fgColor)
            .padding(.horizontal, compact ? 11 : 14)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(minHeight: compact ? 34 : 42)
            .background(bgColor)
            .clipShape(RoundedRectangle(cornerRadius: compact ? 9 : 11))
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 9 : 11)
                    .stroke(borderColor, lineWidth: role == .outline ? 1.4 : 0)
            )
            .opacity(configuration.isPressed ? 0.84 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    private var bgColor: Color {
        switch role {
        case .primary: return theme.accent
        case .secondary: return theme.secondaryFill
        case .danger: return Color(hex: 0xDC2626)
        case .outline: return theme.surface
        }
    }

    private var fgColor: Color {
        switch role {
        case .outline: return theme.ink
        default: return .white
        }
    }

    private var borderColor: Color {
        role == .outline ? theme.ink.opacity(0.22) : .clear
    }
}

struct NHCopyButton: View {
    let text: String
    let label: String
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @State private var copied = false

    var body: some View {
        let t = theme.themeId
        Button {
            UIPasteboard.general.string = text
            Haptics.light()
            copied = true
            store.showToast("Đã chép \(label)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(copied ? t.success : t.ink)
                .frame(width: 30, height: 30)
                .background(t.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sao chép \(label)")
    }
}

final class ThemeManager: ObservableObject {
    @Published var themeId: NHThemeId {
        didSet {
            UserDefaults.standard.set(themeId.rawValue, forKey: "nh_ios_theme")
        }
    }

    init() {
        if !UserDefaults.standard.bool(forKey: "nh_ios_theme_daylight_default_v1") {
            UserDefaults.standard.set(true, forKey: "nh_ios_theme_daylight_default_v1")
            UserDefaults.standard.set(NHThemeId.daylight.rawValue, forKey: "nh_ios_theme")
        }
        let saved = UserDefaults.standard.string(forKey: "nh_ios_theme") ?? NHThemeId.daylight.rawValue
        self.themeId = NHThemeId(rawValue: saved) ?? .daylight
    }
}

extension Color {
    init(hex: UInt, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

enum NHFormat {
    private static let vndFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.groupingSeparator = ","
        f.groupingSize = 3
        f.maximumFractionDigits = 0
        return f
    }()

    private static let qtyFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.groupingSeparator = ","
        f.groupingSize = 3
        f.decimalSeparator = "."
        f.maximumFractionDigits = 2
        f.minimumFractionDigits = 0
        return f
    }()

    static func money(_ value: Double) -> String {
        vndFormatter.string(from: NSNumber(value: value.rounded())) ?? "\(Int(value.rounded()))"
    }

    static func moneyVND(_ value: Double) -> String {
        "\(money(value)) đ"
    }

    /// Formats live numeric text input with `,` thousands separator (e.g. "2450000" -> "2,450,000").
    static func formatMoneyInput(_ raw: String, allowNegative: Bool = false) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        let isNeg = allowNegative && trimmed.hasPrefix("-")
        let digits = trimmed.filter { $0.isNumber }
        if digits.isEmpty { return isNeg ? "-" : "" }
        let stripped = digits.drop(while: { $0 == "0" })
        let cleanDigits = stripped.isEmpty ? "0" : String(stripped)
        if let val = Double(cleanDigits) {
            let formatted = money(val)
            return isNeg ? "-\(formatted)" : formatted
        }
        return isNeg ? "-\(cleanDigits)" : cleanDigits
    }

    /// Parses any comma/dot formatted money string ("2,450,000") back to Double cleanly.
    static func parseMoney(_ raw: String) -> Double {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        let isNeg = trimmed.hasPrefix("-")
        let digits = trimmed.filter { $0.isNumber }
        guard let val = Double(digits) else { return 0 }
        return isNeg ? -val : val
    }

    static func qty(_ value: Double) -> String {
        qtyFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private static let viLocale = Locale(identifier: "vi_VN")

    static func normalizeVN(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "d")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: viLocale)
            .lowercased()
    }

    /// Pre-normalizes and splits a search query ONCE before scanning thousands of items.
    static func searchTokens(from query: String) -> [String] {
        let q = normalizeVN(query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return q.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    static func matchesPreparedTokens(haystackNormalized: String, tokens: [String]) -> Bool {
        for tok in tokens {
            if !haystackNormalized.contains(tok) {
                return false
            }
        }
        return true
    }

    static func matchesMultiTokens(haystackNormalized: String, query: String) -> Bool {
        let tokens = searchTokens(from: query)
        if tokens.isEmpty { return true }
        return matchesPreparedTokens(haystackNormalized: haystackNormalized, tokens: tokens)
    }

    /// Matches server.js `buildVariantAttrSuffixServer` for automatic 2-3 char SKU suffix generation
    static func buildVariantAttrSuffix(_ values: [String]) -> String {
        if values.isEmpty { return "" }
        let tokens: [String] = values.compactMap { raw -> String? in
            let clean = normalizeVN(raw).uppercased()
            let words = clean.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
            guard !words.isEmpty else { return nil }
            let joined = words.joined()
            if joined.count <= 3 { return joined }
            if words.count >= 2 {
                if let firstChar = words[1].first, firstChar.isNumber {
                    let prefixChar = String(words[0].prefix(1))
                    return String((prefixChar + String(words[1].prefix(2))).prefix(3))
                }
                return words.prefix(3).compactMap { $0.first.map(String.init) }.joined()
            }
            if let first = joined.first, first.isLetter {
                let rest = String(joined.dropFirst())
                let digits = String(rest.prefix(while: { $0.isNumber }).prefix(2))
                if !digits.isEmpty {
                    return String((String(first) + digits).prefix(3))
                }
            }
            return String(joined.prefix(3))
        }
        let maxLen = max(4, values.count * 3)
        return String(tokens.joined().prefix(maxLen))
    }

    static func formatDateTimeVN(_ raw: String?) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return "—" }
        // Handles "YYYY-MM-DD HH:mm:ss" or ISO "YYYY-MM-DDTHH:mm:ss..."
        let cleaned = raw.replacingOccurrences(of: "T", with: " ")
        let parts = cleaned.split(separator: " ")
        guard let datePart = parts.first else { return raw }
        let ymd = datePart.split(separator: "-")
        guard ymd.count == 3 else { return raw }
        let ddmm = "\(ymd[2])/\(ymd[1])/\(ymd[0])"
        if parts.count >= 2 {
            let hhmm = String(parts[1].prefix(5))
            return "\(ddmm) \(hhmm)"
        }
        return ddmm
    }
}

enum Haptics {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

extension View {
    /// Live `,` thousands-separator formatter for money TextFields (e.g. "2450000" -> "2,450,000").
    func moneyInputFormat(_ text: Binding<String>, allowNegative: Bool = false) -> some View {
        self.onChange(of: text.wrappedValue) { newVal in
            let formatted = NHFormat.formatMoneyInput(newVal, allowNegative: allowNegative)
            if formatted != newVal {
                text.wrappedValue = formatted
            }
        }
    }
}

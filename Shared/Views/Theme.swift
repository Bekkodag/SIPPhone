// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.

import SwiftUI

enum Theme {
    /// MicroSIP: _GLOBAL_DIALER_CALL_COLOR RGB(76, 217, 100)
    static let call = Color(red: 76 / 255, green: 217 / 255, blue: 100 / 255)
    /// MicroSIP: _GLOBAL_DIALER_END_COLOR RGB(255, 59, 48)
    static let end = Color(red: 1, green: 59 / 255, blue: 48 / 255)
    static let accent = Color(red: 0.0, green: 0.48, blue: 1.0)
    static let keyBackground = Color.gray.opacity(0.16)

    static func color(for state: SPRegistrationState) -> Color {
        switch state {
        case .registered: return .green
        case .registering: return .yellow
        case .failed: return .red
        case .unregistered: return .gray
        default: return .gray
        }
    }
}

extension View {
    /// Phone-number keyboard on iOS, nothing on macOS.
    @ViewBuilder func phoneKeyboard() -> some View {
        #if os(iOS)
        self.keyboardType(.phonePad).textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        self
        #endif
    }

    /// SIP addresses need letters, '@' and '.', so the dialer field uses the email keyboard on iOS.
    @ViewBuilder func addressKeyboard() -> some View {
        #if os(iOS)
        self.keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        self.autocorrectionDisabled()
        #endif
    }

    @ViewBuilder func plainTextInput() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        self.autocorrectionDisabled()
        #endif
    }

    @ViewBuilder func inlineTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

func formatDuration(_ seconds: Int) -> String {
    let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
}

struct Avatar: View {
    let text: String
    var size: CGFloat = 40
    var online: Bool? = nil

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(LinearGradient(colors: [Theme.accent.opacity(0.75), Theme.accent], startPoint: .top, endPoint: .bottom))
                .frame(width: size, height: size)
                .overlay(Text(text).font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(.white))
            if let online {
                Circle().fill(online ? Color.green : Color.gray)
                    .frame(width: size * 0.28, height: size * 0.28)
                    .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))
            }
        }
    }
}

/// Round action button used on the call screen and the dialer (MicroSIP: ButtonDialer).
struct RoundButton: View {
    let systemImage: String
    var title: LocalizedStringKey? = nil
    var tint: Color = Theme.keyBackground
    var foreground: Color = .primary
    var size: CGFloat = 64
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.36, weight: .medium))
                    .frame(width: size, height: size)
                    .background(Circle().fill(active ? foreground : tint))
                    .foregroundStyle(active ? (foreground == .white ? Color.black : invertedForeground) : foreground)
                if let title { Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title.map { Text($0) } ?? Text(systemImage))
    }

    private var invertedForeground: Color {
        #if os(iOS)
        return Color(uiColor: .systemBackground)
        #else
        return Color(nsColor: .windowBackgroundColor)
        #endif
    }
}

import SwiftUI

/// 색 상수. 출처: /Users/paraco/Projects/MoruLab/morulab-brand/tokens/tokens.css
/// (확정 색: 그래파이트·오렌지·콘크리트·흰색. steel·raised·live 는 잠정 토큰).
/// 이 앱은 어두운 바탕(그래파이트)만 쓴다 — 그래서 오렌지 심볼·글자가 허용된다(밝은 바탕에 오렌지 로고 금지).
enum Theme {
    /// --morulab-graphite
    static let graphite = Color(hex: 0x14181D)
    /// --morulab-graphite-raised
    static let raised = Color(hex: 0x1E2329)
    /// --morulab-orange
    static let orange = Color(hex: 0xF26A1B)
    /// --morulab-concrete
    static let concrete = Color(hex: 0xF5F2ED)
    /// --morulab-steel
    static let steel = Color(hex: 0x5A6068)
    /// --morulab-live (오류)
    static let live = Color(hex: 0xCC2A1E)
    /// 어두운 바탕에서 읽히는 밝은 오렌지 글자색 — 토큰이 아니라 오렌지 70 % + 흰색 30 % 혼합.
    static let orangeLight = Color(hex: 0xF69761)

    /// 압축 대상 칸 바탕(그래파이트보다 아주 조금 밝게) — 토큰이 아니라 화면용 파생값.
    static let pane = Color(hex: 0x171B20)
    /// 아래 패널 바탕 `#181C21` — 토큰이 아니라 화면용 파생값.
    static let panel = Color(hex: 0x181C21)

    static let animation = Animation.easeOut(duration: 0.24)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1)
    }
}

/// 오렌지 채움 버튼(글자는 그래파이트).
struct FilledButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Theme.graphite)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Theme.orange.opacity(configuration.isPressed ? 0.8 : 1)))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// 테두리형 버튼.
struct OutlineButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body)
            .foregroundStyle(Theme.concrete)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Theme.steel, lineWidth: 1)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(configuration.isPressed ? Theme.raised : Color.clear)))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

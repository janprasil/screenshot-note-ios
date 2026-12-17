import SwiftUI

/// Colors from the tokens of the website and the Mac app (AppPalette).
extension Color {
  static func sn(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
  }

  static let snPrimary = sn(0x6851D8, 0x7758E8)
  static let snAccent = sn(0x6851D8, 0xA18CF7)
  static let snBackground = sn(0xFAF9FC, 0x1E1C25)
  static let snSurface = sn(0xFFFFFF, 0x292631)
  static let snSecondary = sn(0xF0EDF6, 0x34303E)
  static let snBorder = sn(0xE4DEEC, 0x433D50)
  static let snText = sn(0x211E2C, 0xEFEBF7)
  static let snMuted = sn(0x655F73, 0xB4AABF)
  static let snSuccess = sn(0x216E4E, 0x86D9B0)
  static let snWarning = sn(0x805500, 0xF6CD7A)
  static let snDanger = sn(0xA32D41, 0xFFA8B6)
  static let snHero = Color(UIColor(hex: 0x211B36))
  static let snHeroCTA = Color(UIColor(hex: 0xD9CCFF))
  static let snRecord = Color(UIColor(hex: 0xE5484D))
}

extension UIColor {
  convenience init(hex: UInt32) {
    self.init(
      red: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255,
      alpha: 1)
  }
}

struct PrimaryButton: ButtonStyle {
  var fill: Color = .snPrimary
  var text: Color = .white

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 17, weight: .bold))
      .frame(maxWidth: .infinity, minHeight: 54)
      .background(fill.opacity(configuration.isPressed ? 0.85 : 1), in: RoundedRectangle(cornerRadius: 14))
      .foregroundStyle(text)
  }
}

/// Second choice next to PrimaryButton: the same size, outline only.
struct SecondaryButton: ButtonStyle {
  var tint: Color = .snAccent

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 17, weight: .semibold))
      .frame(maxWidth: .infinity, minHeight: 54)
      .background(tint.opacity(configuration.isPressed ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint.opacity(0.5)))
      .foregroundStyle(tint)
  }
}

struct Card<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    content
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.snSurface, in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.snBorder))
  }
}

extension View {
  func screen() -> some View {
    self
      .padding(.horizontal, 20)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(Color.snBackground)
      .foregroundStyle(Color.snText)
  }
}

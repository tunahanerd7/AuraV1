import SwiftUI
import UIKit

// MARK: - 1. MİKRO ETKİLEŞİMLER
class HapticManager {
    static let shared = HapticManager()
    func simpleSuccess() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    func lightImpact() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    func mediumImpact() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    func heavyImpact() { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }
}

// MARK: - 2. ÇEVİRİ
/// Değişken olarak gelen metni telefonun diline göre çevirir (Localizable.xcstrings).
/// Çevirisi yoksa metni olduğu gibi döndürür.
func noctLoc(_ s: String) -> String {
    Bundle.main.localizedString(forKey: s, value: s, table: nil)
}

// MARK: - Yazı boyutu (Dynamic Type)
// Sabit boyutlu yazılar, telefonun yazı boyutu ayarına göre büyür/küçülür.
// Kartlar bozulmasın diye en fazla %30 büyür, en az %85'e iner.
extension Font {
    static func noct(_ size: CGFloat, _ weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        let scaled = UIFontMetrics.default.scaledValue(for: size)
        return .system(size: min(max(scaled, size * 0.85), size * 1.3), weight: weight, design: design)
    }
}


// MARK: - Mesajlardaki linkler tıklanabilir olsun (harita konumu, web siteleri…)
func noctLinked(_ text: String) -> AttributedString {
    var out = AttributedString(text)
    guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return out }
    let ns = text as NSString
    for m in det.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
        guard let url = m.url, let r = Range(m.range, in: text),
              let lo = AttributedString.Index(r.lowerBound, within: out), let hi = AttributedString.Index(r.upperBound, within: out) else { continue }
        out[lo..<hi].link = url
        out[lo..<hi].underlineStyle = .single
    }
    return out
}

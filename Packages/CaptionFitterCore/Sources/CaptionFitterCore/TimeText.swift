import Foundation

/// Times as the player and the editor show them, and as the user types them.
public enum TimeText {
    /// `m:ss.cc`, or `h:mm:ss.cc` for long media.
    public static func string(_ seconds: Double) -> String {
        let centis = Int((max(0, seconds) * 100).rounded())
        let (h, m, s, c) = (centis / 360_000, (centis / 6000) % 60, (centis / 100) % 60, centis % 100)
        return h > 0 ? String(format: "%d:%02d:%02d.%02d", h, m, s, c) : String(format: "%d:%02d.%02d", m, s, c)
    }

    /// Accepts `ss`, `m:ss` or `h:mm:ss`, each with an optional fraction.
    public static func parse(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard (1...3).contains(parts.count) else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Double(part), value >= 0 else { return nil }
            total = total * 60 + value
        }
        // `Double` also reads "inf" and "1e99", which can't be shown as a time again.
        return total < 1_000_000 ? total : nil
    }

    /// `m:ss` or `h:mm:ss`.
    public static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

import Foundation

/// Parses Supabase timestamps, with or without fractional seconds (VIS-01:
/// the plain ISO parser rejected fractional seconds and showed "Unknown").
public enum SonexDate {
    public static func parse(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

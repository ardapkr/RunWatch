import Foundation

/// Text formatting shared by the app, band messages and exports. Manual so it behaves the same on every platform.
public enum Fmt {
    static func pad2(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }

    /// 3725 -> "1:02:05", 272 -> "4:32".
    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? "\(h):\(pad2(m)):\(pad2(sec))" : "\(m):\(pad2(sec))"
    }

    /// Seconds per km -> "4:32". nil or absurd -> "--:--".
    public static func pace(_ secondsPerKm: Double?) -> String {
        guard let p = secondsPerKm, p.isFinite, p > 0, p < 1200 else { return "--:--" }
        return clock(p)
    }

    /// "4:30-4:40"
    public static func paceRange(_ r: ClosedRange<Double>) -> String { "\(pace(r.lowerBound))-\(pace(r.upperBound))" }

    /// Metres -> "12.43" (km, two decimals).
    public static func km(_ metres: Double) -> String { decimal(metres / 1000, places: 2) }

    public static func decimal(_ value: Double, places: Int) -> String {
        guard value.isFinite else { return "-" }
        var p = 1.0
        for _ in 0..<places { p *= 10 }
        let scaled = Int((abs(value) * p).rounded())
        let sign = value < 0 && scaled != 0 ? "-" : ""
        let whole = scaled / Int(p)
        guard places > 0 else { return "\(sign)\(whole)" }
        var frac = "\(scaled % Int(p))"
        while frac.count < places { frac = "0" + frac }
        return "\(sign)\(whole).\(frac)"
    }

    /// Goal amounts for labels: 800 -> "800m", 1500 -> "1.5k", 16000 -> "16k".
    public static func distanceShort(_ metres: Double) -> String {
        if metres < 1000 { return "\(Int(metres.rounded()))m" }
        let k = metres / 1000
        return k == k.rounded() ? "\(Int(k))k" : "\(decimal(k, places: k * 10 == (k * 10).rounded() ? 1 : 2))k"
    }

    /// Durations for labels: 90 -> "90s", 600 -> "10min", 3900 -> "1h05".
    public static func durationShort(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s < 120 && s % 60 != 0 { return "\(s)s" }
        if s < 3600 { return s % 60 == 0 ? "\(s / 60)min" : clock(Double(s)) }
        return "\(s / 3600)h\(pad2((s % 3600) / 60))"
    }
}

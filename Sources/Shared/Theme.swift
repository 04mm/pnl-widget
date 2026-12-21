import SwiftUI

/// Shared look for the app and the widget: dark navy card, mint for profit, coral for loss.
public enum Theme {
    public static let profit = Color(red: 0.20, green: 0.83, blue: 0.60)   // #34D399
    public static let loss = Color(red: 0.97, green: 0.44, blue: 0.44)     // #F87171
    public static let units = Color(red: 0.51, green: 0.65, blue: 1.00)    // #82A6FF
    public static let ink = Color.white
    public static let inkSoft = Color.white.opacity(0.62)
    public static let inkFaint = Color.white.opacity(0.38)
    public static let bgTop = Color(red: 0.06, green: 0.09, blue: 0.16)    // #0F1729
    public static let bgBottom = Color(red: 0.03, green: 0.05, blue: 0.10) // #080D1A

    public static func tint(for net: Double) -> Color { net >= 0 ? profit : loss }

    /// Dark card with a soft glow in the corner, coloured by the day's result.
    public static func background(net: Double?) -> some View {
        ZStack {
            LinearGradient(colors: [bgTop, bgBottom], startPoint: .top, endPoint: .bottom)
            if let net {
                RadialGradient(colors: [tint(for: net).opacity(0.35), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: 220)
            }
        }
    }
}

/// Thin bar showing how much of the money made was kept (green) vs lost (red).
public struct KeepBar: View {
    let made: Double
    let lost: Double
    public init(made: Double, lost: Double) { self.made = made; self.lost = lost }

    public var body: some View {
        GeometryReader { geo in
            let keptFrac = made > 0 ? min(1, max(0, (made - lost) / made)) : 0
            HStack(spacing: 2) {
                if made <= 0 {
                    Capsule().fill(Theme.inkFaint)
                } else {
                    if keptFrac > 0 {
                        Capsule().fill(Theme.profit).frame(width: max(3, geo.size.width * keptFrac - 1))
                    }
                    if keptFrac < 1 { Capsule().fill(Theme.loss) }
                }
            }
        }
        .frame(height: 5)
    }
}

public extension PNLStats {
    /// Profit margin in percentage points, from the server or worked out from revenue.
    var margin: Double? { marginPct ?? (made > 0 ? net / made * 100 : nil) }
    var roi: Double? { roiPct }
}

/// "42%", "-8%", "4.5%" (one decimal under 10).
public func pct(_ v: Double) -> String {
    abs(v) < 10 && v.rounded() != v ? String(format: "%.1f%%", v) : String(format: "%.0f%%", v)
}

/// Small capsule like "ROI 142%", coloured green/red by sign.
public struct PercentPill: View {
    let label: String
    let value: Double?
    let size: CGFloat
    public init(_ label: String, _ value: Double?, size: CGFloat = 11) {
        self.label = label; self.value = value; self.size = size
    }
    public var body: some View {
        let color = (value ?? 0) >= 0 ? Theme.profit : Theme.loss
        HStack(spacing: 3) {
            Text(label).foregroundStyle(Theme.inkSoft)
            Text(value.map(pct) ?? "--").foregroundStyle(value == nil ? Theme.inkSoft : color)
        }
        .font(.system(size: size, weight: .bold, design: .rounded))
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, size * 0.6).padding(.vertical, size * 0.25)
        .background(Capsule().fill(color.opacity(value == nil ? 0.06 : 0.14)))
    }
}

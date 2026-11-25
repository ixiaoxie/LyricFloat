import Foundation

public struct RGB: Equatable {
    public let r: Double, g: Double, b: Double
    public init(_ r:Double,_ g:Double,_ b:Double) { self.r = r; self.g = g; self.b = b }
    public static let white = RGB(1,1,1)
}

public enum ArtworkColor {
    public static func dominant(_ pixels:[RGB]) -> RGB {
        var buckets: [Int:(count:Double,r:Double,g:Double,b:Double)] = [:]
        for p in pixels {
            guard p.r.isFinite, p.g.isFinite, p.b.isFinite else { continue }
            let high = max(p.r,p.g,p.b), low = min(p.r,p.g,p.b)
            // Ignore black/white margins; retain the cover's dominant chromatic region.
            guard high > 0.16, high-low > 0.08, low < 0.93 else { continue }
            let r = max(0,min(7,Int(p.r*7))), g = max(0,min(7,Int(p.g*7))), b = max(0,min(7,Int(p.b*7)))
            let key = r*64+g*8+b
            var value = buckets[key] ?? (0,0,0,0)
            value.count += 1; value.r += p.r; value.g += p.g; value.b += p.b; buckets[key] = value
        }
        guard let value = buckets.sorted(by: { $0.key < $1.key }).max(by: { $0.value.count < $1.value.count })?.value else { return .white }
        var color = RGB(value.r/value.count,value.g/value.count,value.b/value.count)
        // Lift dark colors while preserving hue so lyrics remain readable on a dark surface.
        while luminance(color) < 0.38 { color = RGB(color.r+(1-color.r)*0.08,color.g+(1-color.g)*0.08,color.b+(1-color.b)*0.08) }
        return color
    }
    public static func luminance(_ color:RGB) -> Double {
        func linear(_ v:Double) -> Double { v <= 0.04045 ? v/12.92 : pow((v+0.055)/1.055,2.4) }
        return 0.2126*linear(color.r)+0.7152*linear(color.g)+0.0722*linear(color.b)
    }
}

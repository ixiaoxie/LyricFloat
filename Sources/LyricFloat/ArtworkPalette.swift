import AppKit
import LyricCore

enum ArtworkPalette {
    static func sample(_ image: NSImage) -> (fingerprint: Data, color: NSColor)? {
        guard image.isValid,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:32,pixelsHigh:32,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:128,bitsPerPixel:32),
              let context = NSGraphicsContext(bitmapImageRep:bitmap),
              let bytes = bitmap.bitmapData else { return nil }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
        image.draw(in:NSRect(x:0,y:0,width:32,height:32),from:.zero,operation:.copy,fraction:1)
        NSGraphicsContext.restoreGraphicsState()
        var pixels:[RGB] = []
        for y in 0..<32 { for x in 0..<32 {
            if let c = bitmap.colorAt(x:x,y:y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 {
                pixels.append(RGB(c.redComponent,c.greenComponent,c.blueComponent))
            }
        } }
        let c = ArtworkColor.dominant(pixels)
        let fingerprint = Data(bytes: bytes, count: bitmap.bytesPerPlane)
        return (fingerprint, NSColor(srgbRed:c.r,green:c.g,blue:c.b,alpha:1))
    }
}

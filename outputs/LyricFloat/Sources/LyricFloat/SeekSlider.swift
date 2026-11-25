import AppKit

final class SeekSliderCell: NSSliderCell {
    override func drawBar(inside rect: NSRect, flipped: Bool) {
        let bar = NSRect(x:rect.minX,y:rect.midY-2,width:rect.width,height:4)
        NSColor.white.withAlphaComponent(0.17).setFill()
        NSBezierPath(roundedRect:bar,xRadius:2,yRadius:2).fill()
        let fraction = maxValue > minValue ? (doubleValue-minValue)/(maxValue-minValue) : 0
        NSColor.white.withAlphaComponent(isEnabled ? 0.95 : 0.4).setFill()
        NSBezierPath(roundedRect:NSRect(x:bar.minX,y:bar.minY,width:bar.width*max(0,min(1,fraction)),height:4),xRadius:2,yRadius:2).fill()
    }
    override func drawKnob(_ knobRect:NSRect) {
        let bar = barRect(flipped:controlView?.isFlipped ?? false)
        let fraction = maxValue > minValue ? (doubleValue-minValue)/(maxValue-minValue) : 0
        let x = bar.minX+bar.width*max(0,min(1,fraction))
        NSColor.white.withAlphaComponent(isEnabled ? 1 : 0.4).setFill()
        NSBezierPath(ovalIn:NSRect(x:x-4,y:bar.midY-4,width:8,height:8)).fill()
    }
}

final class SeekSlider: NSSlider {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private(set) var isScrubbing = false
    var onTracking: ((Bool) -> Void)?
    var onPreview: ((Double) -> Void)?
    var onCommit: ((Double) -> Void)?
    override init(frame frameRect:NSRect) {
        super.init(frame:frameRect)
        cell = SeekSliderCell()
        minValue = 0; maxValue = 1; isContinuous = true
        target = self; action = #selector(changed)
        setAccessibilityLabel("播放进度")
        toolTip = "拖动以调整 Apple Music 播放位置"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let window else { return }
        isScrubbing = true; onTracking?(true)
        updatePosition(with:event)
        // Track event coordinates directly: this also works in a non-key, nonactivating panel.
        while let drag = window.nextEvent(matching:[.leftMouseDragged,.leftMouseUp]) {
            updatePosition(with:drag)
            if drag.type == .leftMouseUp { break }
        }
        isScrubbing = false; onCommit?(doubleValue); onTracking?(false)
    }
    private func updatePosition(with event:NSEvent) {
        let point = convert(event.locationInWindow,from:nil)
        let bar = (cell as? NSSliderCell)?.barRect(flipped:isFlipped) ?? bounds
        let fraction = max(0,min(1,(point.x-bar.minX)/max(1,bar.width)))
        doubleValue = minValue+Double(fraction)*(maxValue-minValue)
        needsDisplay = true; onPreview?(doubleValue)
    }
    @objc private func changed() {
        if isScrubbing { onPreview?(doubleValue) }
        else { onCommit?(doubleValue) }
    }
}

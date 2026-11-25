import AppKit

final class FloatingLyricSettings: NSObject, NSPopoverDelegate {
    var onAppearanceChange: ((LyricTint, Double, Int) -> Void)?
    var onTimingChange: ((Int) -> Void)?
    var onClose: (() -> Void)?
    private let popover = NSPopover()
    private let colors = NSPopUpButton()
    private let opacity = NSSlider()
    private let opacityValue = NSTextField(labelWithString: "")
    private let fontSize = NSStepper()
    private let fontValue = NSTextField(labelWithString: "")
    private var timingButtons: [NSButton] = []
    private let timingValue = NSTextField(labelWithString: "")
    private var displayedOffset: Double?

    override init() {
        super.init()
        let content = NSViewController()
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: 306, height: 164))
        popover.contentViewController = content
        popover.contentSize = content.view.frame.size
        popover.behavior = .transient
        popover.delegate = self

        func add(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat = 23) {
            view.frame = NSRect(x: x, y: y, width: width, height: height)
            content.view.addSubview(view)
        }
        func label(_ title: String, y: CGFloat) {
            add(NSTextField(labelWithString: title), 16, y, 110)
        }

        label("歌词字号", y: 123)
        add(fontValue, 132, 123, 57)
        fontSize.minValue = Double(FloatingLyricAppearance.fontRange.lowerBound)
        fontSize.maxValue = Double(FloatingLyricAppearance.fontRange.upperBound)
        fontSize.increment = 1
        fontSize.valueWraps = false
        fontSize.setAccessibilityLabel("歌词字号，每次调整 1 点")
        fontSize.toolTip = "每次调整 1 pt"
        add(fontSize, 191, 122, 19, 25)

        label("歌词颜色", y: 91)
        LyricTint.configure(colors)
        add(colors, 128, 88, 162, 27)

        label("文字不透明度", y: 59)
        opacity.minValue = FloatingLyricAppearance.minimumOpacity
        opacity.maxValue = 1
        opacity.isContinuous = true
        opacity.setAccessibilityLabel("文字不透明度")
        add(opacity, 130, 60, 115)
        opacityValue.alignment = .right
        add(opacityValue, 246, 59, 44)

        label("校时 · 0.5 秒/次", y: 29)
        timingValue.font = .systemFont(ofSize: 10)
        timingValue.textColor = .secondaryLabelColor
        add(timingValue, 16, 9, 112, 16)
        let timingActions = [("提前", "歌词提前 0.5 秒"), ("延后", "歌词延后 0.5 秒"), ("恢复", "恢复原始时间")]
        for (index, labels) in timingActions.enumerated() {
            let button = NSButton(title: labels.0, target: self, action: #selector(changeTiming(_:)))
            button.tag = index
            button.controlSize = .small
            button.toolTip = labels.1
            button.setAccessibilityLabel(labels.1)
            timingButtons.append(button)
            add(button, 128 + CGFloat(index) * 54, 21, 54)
        }

        for control in [fontSize, colors, opacity] as [NSControl] {
            control.target = self
            control.action = #selector(changeAppearance)
        }
    }

    func present(from anchor: NSView) {
        if popover.isShown { popover.performClose(nil); return }
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        if !popover.isShown { onClose?() }
    }

    func updateAppearance(tint: LyricTint, opacity value: Double, font: Int) {
        colors.selectItem(at: LyricTint.allCases.firstIndex(of: tint) ?? 0)
        opacity.doubleValue = value
        fontSize.integerValue = font
        updateLabels()
    }

    func updateTiming(_ offset: Double?) {
        guard offset != displayedOffset || timingValue.stringValue.isEmpty else { return }
        displayedOffset = offset
        timingButtons.forEach { $0.isEnabled = offset != nil }
        guard let offset else { timingValue.stringValue = "等待歌曲播放"; return }
        if offset == 0 { timingValue.stringValue = "原始时间" }
        else { timingValue.stringValue = "\(offset > 0 ? "已提前" : "已延后") \(String(format: "%.1f", abs(offset))) 秒" }
    }

    func close() { if popover.isShown { popover.performClose(nil) } }

    func popoverDidClose(_ notification: Notification) { onClose?() }

    private func updateLabels() {
        fontValue.stringValue = "\(fontSize.integerValue) pt"
        opacityValue.stringValue = "\(Int((opacity.doubleValue * 100).rounded()))%"
    }

    @objc private func changeAppearance() {
        guard LyricTint.allCases.indices.contains(colors.indexOfSelectedItem) else { return }
        updateLabels()
        onAppearanceChange?(LyricTint.allCases[colors.indexOfSelectedItem], opacity.doubleValue, fontSize.integerValue)
    }

    @objc private func changeTiming(_ sender: NSButton) { onTimingChange?(sender.tag) }
}

import AppKit

final class FloatingLyricSettings: NSObject, NSPopoverDelegate {
    var onAppearanceChange: ((LyricTint, Double, Int) -> Void)?
    var onFloatingVisibilityChange: ((Bool) -> Void)?
    var onIslandVisibilityChange: ((Bool) -> Void)?
    var onTimingChange: ((Int) -> Void)?
    private weak var anchor: OverlayView?
    private let popover = NSPopover()
    private let visibility = NSButton(checkboxWithTitle: "显示悬浮歌词", target: nil, action: nil)
    private let islandVisibility = NSButton(checkboxWithTitle: "显示刘海歌词", target: nil, action: nil)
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
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: 324, height: 196))
        popover.contentViewController = content
        popover.contentSize = content.view.frame.size
        popover.behavior = .transient
        popover.delegate = self

        let padding: CGFloat = 16
        let labelWidth: CGFloat = 104
        let controlX = padding + labelWidth + 8
        let controlWidth = content.view.bounds.width - controlX - padding
        let fontRowY: CGFloat = 136
        let colorRowY: CGFloat = 104
        let opacityRowY: CGFloat = 72
        let timingRowY: CGFloat = 40

        func add(_ view: NSView, x: CGFloat, centerY: CGFloat, width: CGFloat, height: CGFloat) {
            view.frame = NSRect(x: x, y: centerY - height / 2, width: width, height: height)
            content.view.addSubview(view)
        }
        func addLabel(_ label: NSTextField, centerY: CGFloat) {
            add(label, x: padding, centerY: centerY, width: labelWidth, height: label.fittingSize.height)
        }

        let columnWidth = (content.view.bounds.width - 2 * padding) / 2
        for (index, button) in [visibility, islandVisibility].enumerated() {
            button.target = self
            button.action = #selector(changeVisibility(_:))
            add(button, x: padding + CGFloat(index) * columnWidth, centerY: 168, width: columnWidth, height: 24)
        }

        addLabel(NSTextField(labelWithString: "悬浮歌词字号"), centerY: fontRowY)
        let fontValueWidth: CGFloat = 42
        add(fontValue, x: controlX, centerY: fontRowY, width: fontValueWidth, height: fontValue.fittingSize.height)
        fontSize.minValue = Double(FloatingLyricAppearance.fontRange.lowerBound)
        fontSize.maxValue = Double(FloatingLyricAppearance.fontRange.upperBound)
        fontSize.increment = 1
        fontSize.valueWraps = false
        fontSize.setAccessibilityLabel("歌词字号，每次调整 1 点")
        fontSize.toolTip = "每次调整 1 pt"
        add(fontSize, x: controlX + fontValueWidth + 6, centerY: fontRowY, width: 20, height: 25)

        addLabel(NSTextField(labelWithString: "歌词颜色"), centerY: colorRowY)
        LyricTint.configure(colors)
        add(colors, x: controlX, centerY: colorRowY, width: controlWidth, height: 27)

        addLabel(NSTextField(labelWithString: "悬浮窗不透明度"), centerY: opacityRowY)
        opacity.minValue = FloatingLyricAppearance.minimumOpacity
        opacity.maxValue = 1
        opacity.isContinuous = true
        opacity.setAccessibilityLabel("悬浮窗不透明度")
        opacityValue.alignment = .right
        let percentWidth: CGFloat = 40
        let sliderWidth = controlWidth - percentWidth - 8
        add(opacity, x: controlX, centerY: opacityRowY, width: sliderWidth, height: 23)
        add(opacityValue, x: controlX + controlWidth - percentWidth, centerY: opacityRowY, width: percentWidth, height: opacityValue.fittingSize.height)

        let timingLabel = NSTextField(labelWithString: "校时 · 0.5 秒/次")
        timingValue.font = .systemFont(ofSize: 10)
        timingValue.textColor = .secondaryLabelColor
        let captionGap: CGFloat = 2
        addLabel(timingLabel, centerY: timingRowY + (timingValue.fittingSize.height + captionGap) / 2)
        addLabel(timingValue, centerY: timingRowY - (timingLabel.fittingSize.height + captionGap) / 2)
        let timingActions = [("提前", "歌词提前 0.5 秒"), ("延后", "歌词延后 0.5 秒"), ("恢复", "恢复原始时间")]
        let buttonGap: CGFloat = 6
        let buttonWidth = (controlWidth - 2 * buttonGap) / 3
        for (index, labels) in timingActions.enumerated() {
            let button = NSButton(title: labels.0, target: self, action: #selector(changeTiming(_:)))
            button.tag = index
            button.controlSize = .small
            button.toolTip = labels.1
            button.setAccessibilityLabel(labels.1)
            timingButtons.append(button)
            let x = controlX + CGFloat(index) * (buttonWidth + buttonGap)
            add(button, x: x, centerY: timingRowY, width: buttonWidth, height: 23)
        }

        for control in [fontSize, colors, opacity] as [NSControl] {
            control.target = self
            control.action = #selector(changeAppearance)
        }
    }

    func present(from view: OverlayView, at point: NSPoint, floatingEnabled: Bool, islandEnabled: Bool) {
        if popover.isShown {
            popover.performClose(nil)
            view.closeQuickAdjust()
            return
        }
        visibility.state = floatingEnabled ? .on : .off
        islandVisibility.state = islandEnabled ? .on : .off
        anchor = view
        let target = NSRect(origin: point, size: NSSize(width: 1, height: 1))
        popover.show(relativeTo: target, of: view, preferredEdge: .minY)
        if !popover.isShown { anchor?.closeQuickAdjust() }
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

    func popoverDidClose(_ notification: Notification) { anchor?.closeQuickAdjust() }

    private func updateLabels() {
        fontValue.stringValue = "\(fontSize.integerValue) pt"
        opacityValue.stringValue = "\(Int((opacity.doubleValue * 100).rounded()))%"
    }

    @objc private func changeVisibility(_ sender: NSButton) {
        let enabled = sender.state == .on
        if sender === islandVisibility {
            if !enabled && anchor?.mode != .floating { close() }
            onIslandVisibilityChange?(enabled)
        } else {
            if !enabled && anchor?.mode == .floating { close() }
            onFloatingVisibilityChange?(enabled)
        }
    }

    @objc private func changeAppearance() {
        guard LyricTint.allCases.indices.contains(colors.indexOfSelectedItem) else { return }
        updateLabels()
        onAppearanceChange?(LyricTint.allCases[colors.indexOfSelectedItem], opacity.doubleValue, fontSize.integerValue)
    }

    @objc private func changeTiming(_ sender: NSButton) { onTimingChange?(sender.tag) }
}

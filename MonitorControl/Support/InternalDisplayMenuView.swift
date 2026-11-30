//  Copyright © MonitorControl. @JoniVR, @theOneyouseek, @waydabber and others

import Cocoa

@available(macOS 11.0, *)
final class InternalDisplayMenuView: NSView {
  private let horizontalInset: CGFloat = 15
  private let toggleButton: InternalDisplayToggleButton
  private let autoCheckbox: NSButton
  private let autoLabel: NSTextField
  private let showTopSeparator: Bool
  private let showBottomSeparator: Bool
  private let topSeparatorY: CGFloat
  private let bottomSeparatorY: CGFloat
  private let onAutoTurnOffChanged: (Bool) -> Void

  override var isFlipped: Bool {
    true
  }

  init(
    width: CGFloat,
    isHidden: Bool,
    autoTurnOff: Bool,
    showTopSeparator: Bool,
    showBottomSeparator: Bool,
    onToggle: @escaping () -> Void,
    onAutoTurnOffChanged: @escaping (Bool) -> Void
  ) {
    self.showTopSeparator = showTopSeparator
    self.showBottomSeparator = showBottomSeparator
    self.onAutoTurnOffChanged = onAutoTurnOffChanged

    let contentWidth = max(160, width - self.horizontalInset * 2)
    let toggleTitle = isHidden
      ? NSLocalizedString("Turn Internal Display ON", comment: "Shown in menu and settings")
      : NSLocalizedString("Turn Internal Display OFF", comment: "Shown in menu and settings")
    let symbolName = isHidden ? "laptopcomputer" : "rectangle.on.rectangle.slash"

    self.toggleButton = InternalDisplayToggleButton(
      frame: NSRect(x: 0, y: 0, width: contentWidth, height: 30),
      title: toggleTitle,
      symbolName: symbolName,
      onClick: onToggle
    )

    self.autoCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    self.autoCheckbox.state = autoTurnOff ? .on : .off

    let autoTitle = NSLocalizedString("Automatically turn off internal display when an external display is connected", comment: "Shown in menu")
    let labelWidth = max(120, contentWidth - 22)
    self.autoLabel = NSTextField(wrappingLabelWithString: autoTitle)
    self.autoLabel.font = NSFont.systemFont(ofSize: 11.5)
    self.autoLabel.textColor = NSColor.labelColor
    self.autoLabel.preferredMaxLayoutWidth = labelWidth
    self.autoLabel.maximumNumberOfLines = 0
    self.autoLabel.lineBreakMode = .byWordWrapping
    self.autoLabel.isSelectable = false

    let measuredSize = self.autoLabel.sizeThatFits(NSSize(width: labelWidth, height: .greatestFiniteMagnitude))
    let labelHeight = max(16, ceil(measuredSize.height))

    var cursorY: CGFloat = showTopSeparator ? 6 : 4
    self.topSeparatorY = cursorY
    if showTopSeparator {
      cursorY += 9
    }

    self.toggleButton.frame = NSRect(x: self.horizontalInset, y: cursorY, width: contentWidth, height: 30)
    cursorY += 30 + 8

    let checkboxY = cursorY - 1
    self.autoCheckbox.frame = NSRect(x: self.horizontalInset - 1, y: checkboxY, width: 18, height: 18)
    self.autoLabel.frame = NSRect(x: self.horizontalInset + 21, y: cursorY, width: labelWidth, height: labelHeight)
    cursorY += max(18, labelHeight)

    cursorY += showBottomSeparator ? 9 : 6
    self.bottomSeparatorY = cursorY
    if showBottomSeparator {
      cursorY += 5
    }

    super.init(frame: NSRect(x: 0, y: 0, width: width, height: cursorY))

    self.autoCheckbox.target = self
    self.autoCheckbox.action = #selector(self.checkboxClicked(_:))

    let labelClick = NSClickGestureRecognizer(target: self, action: #selector(self.labelClicked(_:)))
    self.autoLabel.addGestureRecognizer(labelClick)

    self.addSubview(self.toggleButton)
    self.addSubview(self.autoCheckbox)
    self.addSubview(self.autoLabel)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    let lineWidth = self.bounds.width - self.horizontalInset * 2
    NSColor.separatorColor.withAlphaComponent(0.45).setFill()
    if self.showTopSeparator {
      NSRect(x: self.horizontalInset, y: self.topSeparatorY, width: lineWidth, height: 1).fill()
    }
    if self.showBottomSeparator {
      NSRect(x: self.horizontalInset, y: self.bottomSeparatorY, width: lineWidth, height: 1).fill()
    }
  }

  @objc private func checkboxClicked(_ sender: NSButton) {
    self.onAutoTurnOffChanged(sender.state == .on)
  }

  @objc private func labelClicked(_: NSClickGestureRecognizer) {
    let nextState = self.autoCheckbox.state != .on
    self.autoCheckbox.state = nextState ? .on : .off
    self.onAutoTurnOffChanged(nextState)
  }
}

@available(macOS 11.0, *)
private final class InternalDisplayToggleButton: NSView {
  private let iconView = NSImageView()
  private let titleLabel = NSTextField(labelWithString: "")
  private let onClick: () -> Void
  private var isHovered = false
  private var isPressed = false
  private var trackingArea: NSTrackingArea?

  override var isFlipped: Bool {
    true
  }

  init(frame frameRect: NSRect, title: String, symbolName: String, onClick: @escaping () -> Void) {
    self.onClick = onClick
    super.init(frame: frameRect)

    let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)
    self.iconView.image = image
    self.iconView.contentTintColor = NSColor.labelColor
    self.iconView.imageScaling = .scaleProportionallyDown

    self.titleLabel.stringValue = title
    self.titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
    self.titleLabel.textColor = NSColor.labelColor
    self.titleLabel.lineBreakMode = .byTruncatingTail
    self.titleLabel.isSelectable = false

    let paddingX: CGFloat = 8
    let iconSize: CGFloat = 14
    self.iconView.frame = NSRect(x: paddingX, y: (frameRect.height - iconSize) / 2, width: iconSize, height: iconSize)
    let labelX = paddingX + iconSize + 6
    let labelHeight: CGFloat = 16
    self.titleLabel.frame = NSRect(
      x: labelX,
      y: (frameRect.height - labelHeight) / 2,
      width: max(40, frameRect.width - labelX - paddingX),
      height: labelHeight
    )

    self.addSubview(self.iconView)
    self.addSubview(self.titleLabel)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let existing = self.trackingArea {
      self.removeTrackingArea(existing)
    }
    let area = NSTrackingArea(
      rect: self.bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    self.addTrackingArea(area)
    self.trackingArea = area
  }

  override func mouseEntered(with _: NSEvent) {
    self.isHovered = true
    self.needsDisplay = true
  }

  override func mouseExited(with _: NSEvent) {
    self.isHovered = false
    self.isPressed = false
    self.needsDisplay = true
  }

  override func mouseDown(with _: NSEvent) {
    self.isPressed = true
    self.needsDisplay = true
  }

  override func mouseUp(with event: NSEvent) {
    let point = self.convert(event.locationInWindow, from: nil)
    let inside = self.bounds.contains(point)
    self.isPressed = false
    self.needsDisplay = true
    if inside {
      self.onClick()
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    let isDark = [NSAppearance.Name.darkAqua, NSAppearance.Name.vibrantDark].contains(self.effectiveAppearance.name)
    let rect = self.bounds.insetBy(dx: 0.5, dy: 0.5)
    let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)

    let fillColor: NSColor
    if self.isPressed {
      fillColor = isDark ? NSColor.white.withAlphaComponent(0.22) : NSColor.black.withAlphaComponent(0.14)
    } else if self.isHovered {
      fillColor = isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.white.withAlphaComponent(0.85)
    } else {
      fillColor = isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.white.withAlphaComponent(0.55)
    }
    fillColor.setFill()
    path.fill()

    let strokeColor = isDark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.10)
    strokeColor.setStroke()
    path.lineWidth = 1
    path.stroke()
  }
}

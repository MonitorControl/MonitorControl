//  Copyright © MonitorControl. @JoniVR, @theOneyouseek, @waydabber and others

import Cocoa
import os.log

/// One DDC write. `alt` sends it on the vendor specific (LG) alternate sub-address instead of the standard one.
struct InputSourceStep: Codable, Equatable {
  var vcp: UInt8
  var value: UInt16
  var alt: Bool = false

  static func standard(_ value: UInt16) -> InputSourceStep {
    InputSourceStep(vcp: Command.inputSelect.rawValue, value: value, alt: false)
  }

  /// LG specific input select: VCP 0xF4 on sub-address 0x50 (same as m1ddc `input-alt`).
  static func lg(_ value: UInt16) -> InputSourceStep {
    InputSourceStep(vcp: 0xF4, value: value, alt: true)
  }
}

/// Text form used in settings, steps separated by commas:
/// `17` is VCP 0x60 = 17, `LG 208` is the LG alternate 0xF4 = 208, `F4=208` / `LG F4=208` set any VCP code (hex) explicitly.
/// Values are decimal, or hex with a 0x prefix.
extension InputSourceStep {
  var text: String {
    let prefix = self.alt ? "LG " : ""
    if self.alt, self.vcp == 0xF4 {
      return "LG \(self.value)"
    }
    if !self.alt, self.vcp == Command.inputSelect.rawValue {
      return "\(self.value)"
    }
    return prefix + String(format: "%02X", self.vcp) + "=\(self.value)"
  }

  init?(text: String) {
    var token = text.trimmingCharacters(in: .whitespaces)
    var alt = false
    if token.uppercased().hasPrefix("LG") {
      alt = true
      token = String(token.dropFirst(2)).trimmingCharacters(in: .whitespaces)
    }
    var vcp: UInt8 = alt ? 0xF4 : Command.inputSelect.rawValue
    if let equals = token.firstIndex(of: "=") {
      guard let code = UInt8(token[..<equals].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "0x", with: "", options: .caseInsensitive), radix: 16) else {
        return nil
      }
      vcp = code
      token = String(token[token.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
    }
    let value: UInt16?
    if token.lowercased().hasPrefix("0x") {
      value = UInt16(token.dropFirst(2), radix: 16)
    } else {
      value = UInt16(token)
    }
    guard let value = value else {
      return nil
    }
    self.init(vcp: vcp, value: value, alt: alt)
  }

  static func steps(fromText text: String) -> [InputSourceStep]? {
    let tokens = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    let steps = tokens.compactMap { InputSourceStep(text: $0) }
    return steps.isEmpty || steps.count != tokens.count ? nil : steps
  }

  static func text(for steps: [InputSourceStep]) -> String {
    steps.map(\.text).joined(separator: ", ")
  }
}

/// A selectable input. Some displays need more than one write to reach an input, so an input is a list of steps sent back to back.
struct InputSource: Codable, Equatable {
  var name: String
  var steps: [InputSourceStep]
}

enum InputSourcePresets {
  static let lgVendorNumber: UInt32 = 0x1E6D

  static let standard: [InputSource] = [
    InputSource(name: "DisplayPort 1", steps: [.standard(15)]),
    InputSource(name: "DisplayPort 2", steps: [.standard(16)]),
    InputSource(name: "HDMI 1", steps: [.standard(17)]),
    InputSource(name: "HDMI 2", steps: [.standard(18)]),
    InputSource(name: "USB-C", steps: [.standard(27)]),
  ]

  static let lg: [InputSource] = [
    InputSource(name: "USB-C", steps: [.lg(210)]),
    InputSource(name: "DisplayPort", steps: [.standard(15), .lg(208)]),
    InputSource(name: "HDMI 1", steps: [.standard(17), .lg(144)]),
    InputSource(name: "HDMI 2", steps: [.standard(18), .lg(145)]),
  ]

  /// Per model fixes, keyed by EDID model number, for LG displays that do not follow the common LG values.
  static let lgModelOverrides: [UInt32: [String: [InputSourceStep]]] = [
    // LG ULTRAGEAR+ 27" 5K (EDID model 0x7847): switching back to USB-C from another input only works
    // when 0xF4 = 208 (DP) is sent right before 0xF4 = 209. 210 alone, or 27 on VCP 0x60, is ignored.
    0x7847: ["USB-C": [.lg(208), .lg(209)]],
  ]

  static func defaults(vendorNumber: UInt32?, modelNumber: UInt32?) -> [InputSource] {
    guard vendorNumber == self.lgVendorNumber else {
      return self.standard
    }
    var sources = self.lg
    if let modelNumber = modelNumber, let overrides = self.lgModelOverrides[modelNumber] {
      for index in sources.indices {
        if let steps = overrides[sources[index].name] {
          sources[index].steps = steps
        }
      }
    }
    return sources
  }
}

extension OtherDisplay {
  private var inputSourcesPrefKey: String {
    "inputSources" + self.prefsId
  }

  /// The inputs offered for this display: the saved list if there is one, otherwise the preset for its vendor and model.
  var inputSources: [InputSource] {
    get {
      if let data = prefs.data(forKey: self.inputSourcesPrefKey), let saved = try? JSONDecoder().decode([InputSource].self, from: data), !saved.isEmpty {
        return saved
      }
      return InputSourcePresets.defaults(vendorNumber: self.vendorNumber, modelNumber: self.modelNumber)
    }
    set {
      if let data = try? JSONEncoder().encode(newValue) {
        prefs.set(data, forKey: self.inputSourcesPrefKey)
      }
    }
  }

  private var macInputPrefKey: String {
    "inputSourceMac" + self.prefsId
  }

  /// Name of the input this Mac is connected to. Displays do not report their current input reliably, but whenever this Mac
  /// can show its menu on the display, the display is on this input, so the menu marks it as the selected one.
  /// Defaults to USB-C on LG displays (their usual Mac connection); other displays have no default.
  var macInputName: String? {
    get {
      if let saved = prefs.string(forKey: self.macInputPrefKey) {
        return saved.isEmpty ? nil : saved
      }
      if self.vendorNumber == InputSourcePresets.lgVendorNumber, self.inputSources.contains(where: { $0.name == "USB-C" }) {
        return "USB-C"
      }
      return nil
    }
    set {
      prefs.set(newValue ?? "", forKey: self.macInputPrefKey)
    }
  }

  var hasCustomInputSources: Bool {
    prefs.data(forKey: self.inputSourcesPrefKey) != nil
  }

  func resetInputSources() {
    prefs.removeObject(forKey: self.inputSourcesPrefKey)
  }

  var canSwitchInput: Bool {
    !self.isVirtual && !self.isDummy && !self.readPrefAsBool(key: .forceSw) && (Arm64DDC.isArm64 ? self.arm64ddc : self.ddc != nil)
  }

  /// Sends every step of `source`, in order. Unlike `writeDDCValues` this never skips a value that equals the last one written:
  /// switching to the same input twice, or a step list that repeats a value, must still reach the display.
  func switchInput(to source: InputSource) {
    guard app.sleepID == 0, app.reconfigureID == 0, self.canSwitchInput else {
      return
    }
    os_log("Switching input of display %{public}@ to %{public}@", type: .info, "\(self.identifier)", source.name)
    DisplayManager.shared.globalDDCQueue.async(flags: .barrier) {
      for step in source.steps {
        if Arm64DDC.isArm64 {
          let dataAddress = step.alt ? ARM64_DDC_ALT_DATA_ADDRESS : ARM64_DDC_DATA_ADDRESS
          let success = Arm64DDC.write(service: self.arm64avService, command: step.vcp, value: step.value, dataAddress: dataAddress)
          os_log("Input step VCP 0x%{public}02X = %{public}d (alt: %{public}@) success: %{public}@", type: .info, step.vcp, step.value, "\(step.alt)", "\(success)")
        } else if !step.alt {
          // The Intel DDC path has no way to address the alternate sub-address, so vendor specific steps are skipped there.
          _ = self.ddc?.write(command: step.vcp, value: step.value, errorRecoveryWaitTime: 2000)
        }
      }
    }
  }
}

/// Target for the input source menu items.
class InputSourceMenuHandler: NSObject {
  static let shared = InputSourceMenuHandler()

  private class Selection: NSObject {
    let display: OtherDisplay
    let source: InputSource

    init(display: OtherDisplay, source: InputSource) {
      self.display = display
      self.source = source
    }
  }

  /// Submenu form, used where the inline section does not fit (combined sliders, macOS 10).
  func makeMenuItem(for display: OtherDisplay, title: String) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    let submenu = NSMenu()
    for sourceItem in self.makeSourceItems(for: display) {
      submenu.addItem(sourceItem)
    }
    item.submenu = submenu
    return item
  }

  /// Inline form, like the Output section of the macOS Sound menu: a section header followed by one item per input.
  func makeSectionItems(for display: OtherDisplay, title: String) -> [NSMenuItem] {
    let header: NSMenuItem
    if #available(macOS 14.0, *) {
      header = NSMenuItem.sectionHeader(title: title)
    } else {
      header = NSMenuItem(title: "", action: nil, keyEquivalent: "")
      header.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.boldSystemFont(ofSize: NSFont.smallSystemFontSize)])
      header.isEnabled = false
    }
    return [header] + self.makeSourceItems(for: display)
  }

  /// One item per input. Items of the display the global shortcuts act on show the shortcut for their slot, as menus do.
  private func makeSourceItems(for display: OtherDisplay) -> [NSMenuItem] {
    let showShortcuts = InputSourceShortcuts.targetDisplay()?.identifier == display.identifier
    let macInputName = display.macInputName
    return display.inputSources.enumerated().map { index, source in
      let sourceItem = NSMenuItem(title: source.name, action: #selector(self.selectInputSource(_:)), keyEquivalent: "")
      sourceItem.target = self
      sourceItem.representedObject = Selection(display: display, source: source)
      let isSelected = source.name == macInputName
      if !DEBUG_MACOS10, #available(macOS 11.0, *) {
        sourceItem.image = InputSourceIcon.circleImage(for: source.name, selected: isSelected)
      } else {
        sourceItem.image = InputSourceIcon(name: source.name)?.image
        sourceItem.state = isSelected ? .on : .off
      }
      sourceItem.setAccessibilityValue(isSelected ? NSLocalizedString("This Mac", comment: "Shown in the input source settings") : nil)
      if showShortcuts, index < KeyboardShortcuts.Name.inputSourceSlots.count, let shortcut = KeyboardShortcuts.getShortcut(for: KeyboardShortcuts.Name.inputSourceSlots[index]), let character = shortcut.menuKeyEquivalent {
        sourceItem.keyEquivalent = character.lowercased()
        sourceItem.keyEquivalentModifierMask = shortcut.modifiers
      }
      return sourceItem
    }
  }

  @objc func selectInputSource(_ sender: NSMenuItem) {
    guard let selection = sender.representedObject as? Selection else {
      return
    }
    selection.display.switchInput(to: selection.source)
  }
}

/// Port outline icons for the input source menu. SF Symbols has no HDMI or DisplayPort glyphs, so the outlines are drawn
/// here as template images: menus tint them like any symbol, including the white of a highlighted item.
enum InputSourceIcon {
  case usbC, displayPort, hdmi

  init?(name: String) {
    let name = name.lowercased()
    if name.contains("usb") || name.contains("thunderbolt") {
      self = .usbC
    } else if name.contains("displayport") || name.hasPrefix("dp") {
      self = .displayPort
    } else if name.contains("hdmi") {
      self = .hdmi
    } else {
      return nil
    }
  }

  /// Draws the port outline in an 18 × 14 point box whose origin is the current origin.
  func drawOutline(color: NSColor) {
    let lineWidth: CGFloat = 1.3
    let outer: NSBezierPath
    let contact: NSRect
    switch self {
    case .usbC:
      let rect = NSRect(x: 2, y: 4, width: 14, height: 6)
      outer = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
      contact = NSRect(x: 5, y: 6.35, width: 8, height: 1.3)
    case .displayPort:
      // Rectangle with one chamfered corner.
      outer = NSBezierPath()
      outer.move(to: NSPoint(x: 1.5, y: 10.5))
      outer.line(to: NSPoint(x: 16.5, y: 10.5))
      outer.line(to: NSPoint(x: 16.5, y: 3.5))
      outer.line(to: NSPoint(x: 4.5, y: 3.5))
      outer.line(to: NSPoint(x: 1.5, y: 6.5))
      outer.close()
      contact = NSRect(x: 4.5, y: 7.2, width: 9.5, height: 1.3)
    case .hdmi:
      // Wide top, both bottom corners chamfered.
      outer = NSBezierPath()
      outer.move(to: NSPoint(x: 1.5, y: 10.5))
      outer.line(to: NSPoint(x: 16.5, y: 10.5))
      outer.line(to: NSPoint(x: 16.5, y: 7.5))
      outer.line(to: NSPoint(x: 13.5, y: 3.5))
      outer.line(to: NSPoint(x: 4.5, y: 3.5))
      outer.line(to: NSPoint(x: 1.5, y: 7.5))
      outer.close()
      contact = NSRect(x: 4.5, y: 7.2, width: 9, height: 1.3)
    }
    color.set()
    outer.lineWidth = lineWidth
    outer.lineJoinStyle = .round
    outer.stroke()
    NSBezierPath(roundedRect: contact, xRadius: 0.65, yRadius: 0.65).fill()
  }

  var image: NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 14), flipped: false) { _ in
      self.drawOutline(color: .black)
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "\(self)"
    return image
  }

  /// Icon in a circle, as in the Output section of the macOS Sound menu: the selected input gets the accent color.
  /// Inputs without a known port shape get a generic display symbol.
  @available(macOS 11.0, *)
  static func circleImage(for name: String, selected: Bool) -> NSImage {
    let diameter: CGFloat = 26
    let icon = Self(name: name)
    let image = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
      let circleColor = selected ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.12)
      let glyphColor = selected ? NSColor.white : NSColor.labelColor.withAlphaComponent(0.8)
      circleColor.setFill()
      NSBezierPath(ovalIn: rect).fill()
      if let icon = icon {
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: rect.midX - 9 * 0.9, yBy: rect.midY - 7 * 0.9)
        transform.scale(by: 0.9)
        transform.concat()
        icon.drawOutline(color: glyphColor)
        NSGraphicsContext.restoreGraphicsState()
      } else if let symbol = NSImage(systemSymbolName: "display", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .regular)) {
        let tinted = NSImage(size: symbol.size, flipped: false) { symbolRect in
          symbol.draw(in: symbolRect)
          glyphColor.set()
          symbolRect.fill(using: .sourceAtop)
          return true
        }
        tinted.draw(in: NSRect(x: rect.midX - symbol.size.width / 2, y: rect.midY - symbol.size.height / 2, width: symbol.size.width, height: symbol.size.height))
      }
      return true
    }
    image.accessibilityDescription = icon.map { "\($0)" }
    return image
  }
}

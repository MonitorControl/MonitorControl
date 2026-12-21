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

  func makeMenuItem(for display: OtherDisplay, title: String) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    let submenu = NSMenu()
    for source in display.inputSources {
      let sourceItem = NSMenuItem(title: source.name, action: #selector(self.selectInputSource(_:)), keyEquivalent: "")
      sourceItem.target = self
      sourceItem.representedObject = Selection(display: display, source: source)
      submenu.addItem(sourceItem)
    }
    item.submenu = submenu
    return item
  }

  @objc func selectInputSource(_ sender: NSMenuItem) {
    guard let selection = sender.representedObject as? Selection else {
      return
    }
    selection.display.switchInput(to: selection.source)
  }
}

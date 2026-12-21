//  Copyright © MonitorControl. @JoniVR, @theOneyouseek, @waydabber and others

import Cocoa
import os.log
import Settings

extension Settings.PaneIdentifier {
  static let inputSources = Self("Input Sources")
}

extension KeyboardShortcuts.Name {
  /// Slot N switches the display to the Nth entry of its input source list.
  static let inputSourceSlots: [KeyboardShortcuts.Name] = (1 ... InputSourceShortcuts.slotCount).map { Self("inputSource\($0)") }
}

enum InputSourceShortcuts {
  static let slotCount = 4

  static func register() {
    for (index, name) in KeyboardShortcuts.Name.inputSourceSlots.enumerated() {
      KeyboardShortcuts.onKeyDown(for: name) {
        self.trigger(slot: index)
      }
    }
  }

  /// The display a shortcut acts on: the current display if it can switch inputs, otherwise the first external display that can.
  static func targetDisplay() -> OtherDisplay? {
    if let current = DisplayManager.shared.getCurrentDisplay() as? OtherDisplay, current.canSwitchInput {
      return current
    }
    return DisplayManager.shared.getOtherDisplays().first { $0.canSwitchInput }
  }

  static func trigger(slot: Int) {
    guard let display = self.targetDisplay() else {
      os_log("Input source shortcut %{public}d pressed, but no display can switch inputs", type: .info, slot + 1)
      return
    }
    let sources = display.inputSources
    guard slot < sources.count else {
      return
    }
    display.switchInput(to: sources[slot])
  }
}

class InputSourcePrefsViewController: NSViewController, SettingsPane {
  let paneIdentifier = Settings.PaneIdentifier.inputSources
  let paneTitle: String = NSLocalizedString("Input Source", comment: "Shown in the main prefs window")

  var toolbarItemIcon: NSImage {
    if !DEBUG_MACOS10, #available(macOS 11.0, *) {
      return NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: "Input Source")!
    } else {
      return NSImage(named: NSImage.infoName)!
    }
  }

  private var slotLabels: [NSTextField] = []
  private let macInputPopUp = NSPopUpButton()
  private var macInputDisplay: OtherDisplay?

  override func loadView() {
    let grid = NSGridView()
    grid.translatesAutoresizingMaskIntoConstraints = false
    grid.rowSpacing = 10
    grid.columnSpacing = 12

    for name in KeyboardShortcuts.Name.inputSourceSlots {
      let label = NSTextField(labelWithString: "")
      label.alignment = .right
      self.slotLabels.append(label)
      let recorder = KeyboardShortcuts.RecorderCocoa(for: name)
      recorder.translatesAutoresizingMaskIntoConstraints = false
      recorder.widthAnchor.constraint(equalToConstant: 160).isActive = true
      grid.addRow(with: [label, recorder])
    }
    let macInputLabel = NSTextField(labelWithString: NSLocalizedString("This Mac:", comment: "Shown in the input source settings"))
    macInputLabel.alignment = .right
    self.macInputPopUp.target = self
    self.macInputPopUp.action = #selector(self.macInputChanged(_:))
    self.macInputPopUp.translatesAutoresizingMaskIntoConstraints = false
    self.macInputPopUp.widthAnchor.constraint(equalToConstant: 160).isActive = true
    grid.addRow(with: [macInputLabel, self.macInputPopUp])
    grid.row(at: grid.numberOfRows - 1).topPadding = 8
    grid.column(at: 0).xPlacement = .trailing

    let note = NSTextField(wrappingLabelWithString: NSLocalizedString("Shortcuts switch the display under the mouse pointer (or the first external display) to the input in the same position of its list. They also work while the display shows another device.", comment: "Shown in the input source settings") + "\n\n" + NSLocalizedString("The menu marks the input this Mac is connected to as the current one, because displays do not report their current input reliably.", comment: "Shown in the input source settings"))
    note.textColor = .secondaryLabelColor
    note.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    note.translatesAutoresizingMaskIntoConstraints = false

    let container = NSView()
    container.addSubview(grid)
    container.addSubview(note)
    NSLayoutConstraint.activate([
      container.widthAnchor.constraint(equalToConstant: 420),
      grid.topAnchor.constraint(equalTo: container.topAnchor, constant: 20),
      grid.centerXAnchor.constraint(equalTo: container.centerXAnchor),
      note.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 16),
      note.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 30),
      note.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -30),
      note.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -20),
    ])
    self.view = container
  }

  override func viewWillAppear() {
    super.viewWillAppear()
    // Label each slot with the input it reaches on the display shortcuts would act on right now.
    let sources = InputSourceShortcuts.targetDisplay()?.inputSources ?? []
    for (index, label) in self.slotLabels.enumerated() {
      label.stringValue = index < sources.count ? sources[index].name + ":" : String(format: NSLocalizedString("Input %d", comment: "Shown in the input source settings"), index + 1) + ":"
    }
    self.macInputDisplay = InputSourceShortcuts.targetDisplay()
    self.macInputPopUp.removeAllItems()
    self.macInputPopUp.addItem(withTitle: NSLocalizedString("Not set", comment: "Shown in the input source settings"))
    self.macInputPopUp.menu?.addItem(NSMenuItem.separator())
    for source in sources {
      self.macInputPopUp.addItem(withTitle: source.name)
    }
    if let name = self.macInputDisplay?.macInputName, let item = self.macInputPopUp.item(withTitle: name) {
      self.macInputPopUp.select(item)
    } else {
      self.macInputPopUp.selectItem(at: 0)
    }
    self.macInputPopUp.isEnabled = self.macInputDisplay != nil
  }

  @objc private func macInputChanged(_ sender: NSPopUpButton) {
    self.macInputDisplay?.macInputName = sender.indexOfSelectedItem == 0 ? nil : sender.titleOfSelectedItem
    app.updateMenusAndKeys()
  }
}

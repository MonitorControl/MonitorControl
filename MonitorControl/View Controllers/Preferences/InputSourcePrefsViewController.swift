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

class InputSourcePrefsViewController: NSViewController, SettingsPane, NSTableViewDataSource, NSTableViewDelegate {
  let paneIdentifier = Settings.PaneIdentifier.inputSources
  let paneTitle: String = NSLocalizedString("Input Source", comment: "Shown in the main prefs window")

  var toolbarItemIcon: NSImage {
    if !DEBUG_MACOS10, #available(macOS 11.0, *) {
      return NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: "Input Source")!
    } else {
      return NSImage(named: NSImage.infoName)!
    }
  }

  private enum Column {
    static let slot = NSUserInterfaceItemIdentifier("slot")
    static let name = NSUserInterfaceItemIdentifier("name")
    static let commands = NSUserInterfaceItemIdentifier("commands")
  }

  private enum EditButton: Int {
    case add, remove, moveUp, moveDown
  }

  private let displayPopUp = NSPopUpButton()
  private var displays: [OtherDisplay] = []
  /// The display being edited. Its list, shortcut labels and "This Mac" choice are what the pane shows.
  private var display: OtherDisplay?
  private var sources: [InputSource] = []

  private let tableView = NSTableView()
  private let editButtons = NSSegmentedControl()
  private let switchNowButton = NSButton()
  private let restoreDefaultsButton = NSButton()

  private var slotLabels: [NSTextField] = []
  private let macInputPopUp = NSPopUpButton()

  // MARK: - Layout

  override func loadView() {
    let displayLabel = NSTextField(labelWithString: NSLocalizedString("Display:", comment: "Shown in the input source settings"))
    self.displayPopUp.target = self
    self.displayPopUp.action = #selector(self.displayChanged(_:))
    let displayRow = NSStackView(views: [displayLabel, self.displayPopUp])
    displayRow.spacing = 8

    let scrollView = self.makeTable()

    self.editButtons.segmentCount = 4
    self.editButtons.trackingMode = .momentary
    let symbols = ["plus", "minus", "chevron.up", "chevron.down"]
    let fallbacks = ["+", "−", "↑", "↓"]
    for index in 0 ..< 4 {
      if !DEBUG_MACOS10, #available(macOS 11.0, *), let image = NSImage(systemSymbolName: symbols[index], accessibilityDescription: fallbacks[index]) {
        self.editButtons.setImage(image, forSegment: index)
      } else {
        self.editButtons.setLabel(fallbacks[index], forSegment: index)
      }
      self.editButtons.setWidth(26, forSegment: index)
    }
    self.editButtons.target = self
    self.editButtons.action = #selector(self.editButtonClicked(_:))

    self.switchNowButton.title = NSLocalizedString("Switch Now", comment: "Shown in the input source settings")
    self.switchNowButton.bezelStyle = .rounded
    self.switchNowButton.target = self
    self.switchNowButton.action = #selector(self.switchNow(_:))
    self.restoreDefaultsButton.title = NSLocalizedString("Restore Defaults", comment: "Shown in the input source settings")
    self.restoreDefaultsButton.bezelStyle = .rounded
    self.restoreDefaultsButton.target = self
    self.restoreDefaultsButton.action = #selector(self.restoreDefaults(_:))
    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let buttonRow = NSStackView(views: [self.editButtons, spacer, self.switchNowButton, self.restoreDefaultsButton])
    buttonRow.spacing = 8

    let syntaxHelp = self.makeSmallLabel(NSLocalizedString("Commands are sent in order, separated by commas. 17 sets the standard input select code (VCP 60) to 17. LG 208 uses the LG specific code (VCP F4 on the alternate address). F4=208 or LG F4=208 sets any VCP code, given in hex. Values are decimal, or hex with 0x.", comment: "Shown in the input source settings"))

    let separator = NSBox()
    separator.boxType = .separator

    let grid = NSGridView()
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

    let note = self.makeSmallLabel(NSLocalizedString("Shortcuts switch the display under the mouse pointer (or the first external display) to the input in the same position of its list. They also work while the display shows another device.", comment: "Shown in the input source settings") + "\n\n" + NSLocalizedString("The menu marks the input this Mac is connected to as the current one, because displays do not report their current input reliably.", comment: "Shown in the input source settings"))

    let stack = NSStackView(views: [displayRow, scrollView, buttonRow, syntaxHelp, separator, grid, note])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    stack.setCustomSpacing(16, after: syntaxHelp)
    stack.setCustomSpacing(16, after: separator)
    stack.setCustomSpacing(16, after: grid)
    stack.edgeInsets = NSEdgeInsets(top: 20, left: 30, bottom: 20, right: 30)
    stack.translatesAutoresizingMaskIntoConstraints = false
    for view in [scrollView, buttonRow, syntaxHelp, separator, note] {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -60).isActive = true
    }
    stack.widthAnchor.constraint(equalToConstant: 480).isActive = true
    grid.centerXAnchor.constraint(equalTo: stack.centerXAnchor).isActive = true
    self.view = stack
  }

  private func makeTable() -> NSScrollView {
    let columns: [(NSUserInterfaceItemIdentifier, String, CGFloat)] = [
      (Column.slot, "#", 24),
      (Column.name, NSLocalizedString("Name", comment: "Shown in the input source settings"), 130),
      (Column.commands, NSLocalizedString("Commands", comment: "Shown in the input source settings"), 240),
    ]
    for (identifier, title, width) in columns {
      let column = NSTableColumn(identifier: identifier)
      column.title = title
      column.width = width
      column.minWidth = identifier == Column.slot ? 24 : 60
      if identifier == Column.slot {
        column.maxWidth = 24
      }
      self.tableView.addTableColumn(column)
    }
    self.tableView.dataSource = self
    self.tableView.delegate = self
    self.tableView.usesAlternatingRowBackgroundColors = true
    self.tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    self.tableView.allowsEmptySelection = true
    let scrollView = NSScrollView()
    scrollView.documentView = self.tableView
    scrollView.hasVerticalScroller = true
    scrollView.borderType = .bezelBorder
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.heightAnchor.constraint(equalToConstant: 150).isActive = true
    return scrollView
  }

  private func makeSmallLabel(_ text: String) -> NSTextField {
    let label = NSTextField(wrappingLabelWithString: text)
    label.textColor = .secondaryLabelColor
    label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    label.translatesAutoresizingMaskIntoConstraints = false
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
  }

  // MARK: - State

  override func viewWillAppear() {
    super.viewWillAppear()
    self.displays = DisplayManager.shared.getOtherDisplays().filter(\.canSwitchInput)
    let previous = self.display?.identifier
    self.displayPopUp.removeAllItems()
    for display in self.displays {
      let friendlyName = display.readPrefAsString(key: .friendlyName)
      self.displayPopUp.addItem(withTitle: friendlyName.isEmpty ? display.name : friendlyName)
    }
    let target = self.displays.firstIndex { $0.identifier == previous } ?? self.displays.firstIndex { $0.identifier == InputSourceShortcuts.targetDisplay()?.identifier } ?? 0
    self.selectDisplay(at: target)
  }

  private func selectDisplay(at index: Int) {
    self.display = index < self.displays.count ? self.displays[index] : nil
    if self.display != nil {
      self.displayPopUp.selectItem(at: index)
    }
    self.displayPopUp.isEnabled = self.displays.count > 1
    self.sources = self.display?.inputSources ?? []
    self.tableView.reloadData()
    self.refreshDependentControls()
  }

  /// Everything that shows the list: slot labels, the "This Mac" choices, button states and the status menu.
  private func refreshDependentControls() {
    for (index, label) in self.slotLabels.enumerated() {
      label.stringValue = index < self.sources.count ? self.sources[index].name + ":" : String(format: NSLocalizedString("Input %d", comment: "Shown in the input source settings"), index + 1) + ":"
    }
    self.macInputPopUp.removeAllItems()
    self.macInputPopUp.addItem(withTitle: NSLocalizedString("Not set", comment: "Shown in the input source settings"))
    self.macInputPopUp.menu?.addItem(NSMenuItem.separator())
    for source in self.sources {
      self.macInputPopUp.addItem(withTitle: source.name)
    }
    if let name = self.display?.macInputName, let item = self.macInputPopUp.item(withTitle: name) {
      self.macInputPopUp.select(item)
    } else {
      self.macInputPopUp.selectItem(at: 0)
    }
    self.macInputPopUp.isEnabled = self.display != nil
    self.updateButtonStates()
  }

  private func updateButtonStates() {
    let row = self.tableView.selectedRow
    let hasDisplay = self.display != nil
    self.editButtons.setEnabled(hasDisplay, forSegment: EditButton.add.rawValue)
    self.editButtons.setEnabled(row >= 0 && self.sources.count > 1, forSegment: EditButton.remove.rawValue)
    self.editButtons.setEnabled(row > 0, forSegment: EditButton.moveUp.rawValue)
    self.editButtons.setEnabled(row >= 0 && row < self.sources.count - 1, forSegment: EditButton.moveDown.rawValue)
    self.switchNowButton.isEnabled = row >= 0
    self.restoreDefaultsButton.isEnabled = self.display?.hasCustomInputSources ?? false
  }

  private func save() {
    self.display?.inputSources = self.sources
    self.refreshDependentControls()
    app.updateMenusAndKeys()
  }

  // MARK: - Table

  func numberOfRows(in _: NSTableView) -> Int {
    self.sources.count
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard let identifier = tableColumn?.identifier, row < self.sources.count else {
      return nil
    }
    let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView ?? self.makeCell(identifier: identifier)
    switch identifier {
    case Column.slot:
      cell.textField?.stringValue = "\(row + 1)"
    case Column.name:
      cell.textField?.stringValue = self.sources[row].name
    default:
      cell.textField?.stringValue = InputSourceStep.text(for: self.sources[row].steps)
    }
    return cell
  }

  private func makeCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
    let cell = NSTableCellView()
    cell.identifier = identifier
    let textField = NSTextField(labelWithString: "")
    textField.identifier = identifier
    textField.lineBreakMode = .byTruncatingTail
    textField.translatesAutoresizingMaskIntoConstraints = false
    if identifier == Column.slot {
      textField.textColor = .secondaryLabelColor
      textField.alignment = .center
    } else {
      textField.isEditable = true
      textField.target = self
      textField.action = #selector(self.cellEdited(_:))
    }
    if identifier == Column.commands {
      textField.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    }
    cell.addSubview(textField)
    cell.textField = textField
    NSLayoutConstraint.activate([
      textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
      textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
      textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
    ])
    return cell
  }

  func tableViewSelectionDidChange(_: Notification) {
    self.updateButtonStates()
  }

  @objc private func cellEdited(_ sender: NSTextField) {
    let row = self.tableView.row(for: sender)
    guard row >= 0, row < self.sources.count else {
      return
    }
    let text = sender.stringValue.trimmingCharacters(in: .whitespaces)
    if sender.identifier == Column.name {
      let oldName = self.sources[row].name
      guard !text.isEmpty, text != oldName else {
        sender.stringValue = oldName
        return
      }
      self.sources[row].name = text
      // Keep "This Mac" pointing at the same input after a rename.
      if let display = self.display, display.macInputName == oldName {
        display.macInputName = text
      }
    } else {
      guard let steps = InputSourceStep.steps(fromText: text) else {
        NSSound.beep()
        sender.stringValue = InputSourceStep.text(for: self.sources[row].steps)
        return
      }
      self.sources[row].steps = steps
      sender.stringValue = InputSourceStep.text(for: steps)
    }
    self.save()
  }

  // MARK: - Actions

  @objc private func displayChanged(_ sender: NSPopUpButton) {
    self.selectDisplay(at: sender.indexOfSelectedItem)
  }

  @objc private func editButtonClicked(_ sender: NSSegmentedControl) {
    let row = self.tableView.selectedRow
    switch EditButton(rawValue: sender.selectedSegment) {
    case .add:
      let name = String(format: NSLocalizedString("Input %d", comment: "Shown in the input source settings"), self.sources.count + 1)
      self.sources.append(InputSource(name: name, steps: [.standard(15)]))
      self.save()
      self.tableView.reloadData()
      let newRow = self.sources.count - 1
      self.tableView.selectRowIndexes(IndexSet(integer: newRow), byExtendingSelection: false)
      self.tableView.scrollRowToVisible(newRow)
      self.tableView.editColumn(self.tableView.column(withIdentifier: Column.name), row: newRow, with: nil, select: true)
    case .remove:
      guard row >= 0, self.sources.count > 1 else {
        return
      }
      self.sources.remove(at: row)
      self.save()
      self.tableView.reloadData()
      self.tableView.selectRowIndexes(IndexSet(integer: min(row, self.sources.count - 1)), byExtendingSelection: false)
    case .moveUp, .moveDown:
      let target = sender.selectedSegment == EditButton.moveUp.rawValue ? row - 1 : row + 1
      guard row >= 0, target >= 0, target < self.sources.count else {
        return
      }
      self.sources.swapAt(row, target)
      self.save()
      self.tableView.reloadData()
      self.tableView.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
    case nil:
      break
    }
    self.updateButtonStates()
  }

  @objc private func switchNow(_: NSButton) {
    let row = self.tableView.selectedRow
    guard let display = self.display, row >= 0, row < self.sources.count else {
      return
    }
    display.switchInput(to: self.sources[row])
  }

  @objc private func restoreDefaults(_: NSButton) {
    self.display?.resetInputSources()
    self.sources = self.display?.inputSources ?? []
    self.tableView.reloadData()
    self.refreshDependentControls()
    app.updateMenusAndKeys()
  }

  @objc private func macInputChanged(_ sender: NSPopUpButton) {
    self.display?.macInputName = sender.indexOfSelectedItem == 0 ? nil : sender.titleOfSelectedItem
    app.updateMenusAndKeys()
  }
}

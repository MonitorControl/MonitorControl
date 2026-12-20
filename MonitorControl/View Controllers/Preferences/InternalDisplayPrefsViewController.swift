//  Copyright © MonitorControl. @JoniVR, @theOneyouseek, @waydabber and others

import Cocoa
import Settings

class InternalDisplayPrefsViewController: NSViewController, SettingsPane {
  let paneIdentifier = Settings.PaneIdentifier.internalDisplay
  let paneTitle: String = NSLocalizedString("Built-in Display", comment: "Shown in the main prefs window")

  var toolbarItemIcon: NSImage {
    if !DEBUG_MACOS10, #available(macOS 11.0, *) {
      return NSImage(systemSymbolName: "laptopcomputer", accessibilityDescription: "Built-in Display")!
    } else {
      return NSImage(named: NSImage.computerName)!
    }
  }

  private var statusLabel: NSTextField!
  private var fallbackLabel: NSTextField!
  private var toggleButton: NSButton!

  private var standardDimRadio: NSButton!
  private var hardwareDisconnectRadio: NSButton!
  private var hardwareAvailabilityLabel: NSTextField!

  private var autoTurnOffCheckbox: NSButton!
  private var shortcutContainer: NSView!

  private var stateObserver: NSObjectProtocol?

  override func loadView() {
    self.statusLabel = NSTextField(wrappingLabelWithString: "")
    self.fallbackLabel = NSTextField(wrappingLabelWithString: "")
    self.toggleButton = NSButton(title: "", target: nil, action: nil)
    self.standardDimRadio = NSButton(radioButtonWithTitle: "", target: nil, action: nil)
    self.hardwareDisconnectRadio = NSButton(radioButtonWithTitle: "", target: nil, action: nil)
    self.hardwareAvailabilityLabel = NSTextField(wrappingLabelWithString: "")
    self.autoTurnOffCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    self.shortcutContainer = NSView()

    let rootView = NSView(frame: NSRect(x: 0, y: 0, width: 730, height: 360))
    rootView.translatesAutoresizingMaskIntoConstraints = false
    self.view = rootView
    self.buildLayout()
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    self.stateObserver = NotificationCenter.default.addObserver(
      forName: .internalDisplayStateDidChange,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.populateSettings()
    }
    self.populateSettings()
  }

  deinit {
    if let observer = self.stateObserver {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  func populateSettings() {
    guard self.isViewLoaded else {
      return
    }
    let controller = InternalDisplayController.shared
    let mode = controller.preferredMode
    self.standardDimRadio.state = mode == .standardDim ? .on : .off
    self.hardwareDisconnectRadio.state = mode == .hardwareDisconnect ? .on : .off
    self.hardwareDisconnectRadio.isEnabled = controller.isHardwareDisconnectAvailable
    self.hardwareAvailabilityLabel.isHidden = controller.isHardwareDisconnectAvailable

    self.autoTurnOffCheckbox.state = controller.autoTurnOffOnExternal ? .on : .off

    if !controller.hasBuiltInDisplayHardware {
      self.statusLabel.stringValue = NSLocalizedString("No built-in display detected on this Mac.", comment: "Built-in display status")
      self.toggleButton.title = NSLocalizedString("Turn Internal Display OFF", comment: "Shown in menu and settings")
      self.toggleButton.isEnabled = false
    } else if controller.isHidden {
      if controller.isHardwareDisconnectActive {
        self.statusLabel.stringValue = NSLocalizedString("Built-in display is OFF (Hardware Disconnect).", comment: "Built-in display status")
      } else {
        self.statusLabel.stringValue = NSLocalizedString("Built-in display is OFF (Standard Dim).", comment: "Built-in display status")
      }
      self.toggleButton.title = NSLocalizedString("Turn Internal Display ON", comment: "Shown in menu and settings")
      self.toggleButton.isEnabled = true
    } else if !controller.hasExternalDisplay {
      self.statusLabel.stringValue = NSLocalizedString("Built-in display is ON. Connect an external display to turn it off.", comment: "Built-in display status")
      self.toggleButton.title = NSLocalizedString("Turn Internal Display OFF", comment: "Shown in menu and settings")
      self.toggleButton.isEnabled = false
    } else {
      self.statusLabel.stringValue = NSLocalizedString("Built-in display is ON.", comment: "Built-in display status")
      self.toggleButton.title = NSLocalizedString("Turn Internal Display OFF", comment: "Shown in menu and settings")
      self.toggleButton.isEnabled = true
    }

    if let fallback = controller.lastFallbackMessage, !fallback.isEmpty {
      self.fallbackLabel.stringValue = fallback
      self.fallbackLabel.isHidden = false
    } else {
      self.fallbackLabel.stringValue = ""
      self.fallbackLabel.isHidden = true
    }
  }

  private func buildLayout() {
    self.configureControls()

    let grid = NSGridView(numberOfColumns: 2, rows: 0)
    grid.translatesAutoresizingMaskIntoConstraints = false
    grid.columnSpacing = 8
    grid.rowSpacing = 8
    grid.column(at: 0).xPlacement = .trailing
    grid.column(at: 1).xPlacement = .leading
    grid.column(at: 0).width = 210
    grid.column(at: 1).width = 470

    let statusStack = NSStackView(views: [self.statusLabel, self.fallbackLabel, self.toggleButton])
    statusStack.orientation = .vertical
    statusStack.alignment = .leading
    statusStack.spacing = 6
    grid.addRow(with: [
      self.makeSectionLabel(NSLocalizedString("Status:", comment: "Built-in display settings label")),
      statusStack,
    ])

    self.addSeparatorRow(to: grid)

    let standardDesc = self.makeDescriptionLabel(
      NSLocalizedString("Dims brightness to zero, blacks out gamma, and mirrors the built-in display to your external monitor. Reliable across macOS updates.", comment: "Standard Dim description")
    )
    let hardwareDesc = self.makeDescriptionLabel(
      NSLocalizedString("Powers down the internal display pipeline completely for best performance and battery life. Uses low-level system controls; on rare occasions a restart may be needed to recover.", comment: "Hardware Disconnect description")
    )
    let modeStack = NSStackView(views: [
      self.standardDimRadio,
      standardDesc,
      self.hardwareDisconnectRadio,
      hardwareDesc,
      self.hardwareAvailabilityLabel,
    ])
    modeStack.orientation = .vertical
    modeStack.alignment = .leading
    modeStack.spacing = 4
    modeStack.setCustomSpacing(10, after: standardDesc)
    grid.addRow(with: [
      self.makeSectionLabel(NSLocalizedString("Turn-off mode:", comment: "Built-in display settings label")),
      modeStack,
    ])

    self.addSeparatorRow(to: grid)

    let autoDesc = self.makeDescriptionLabel(
      NSLocalizedString("Automatically turns off the built-in display whenever an external monitor is connected, and restores it when disconnected.", comment: "Auto turn-off description")
    )
    let autoStack = NSStackView(views: [self.autoTurnOffCheckbox, autoDesc])
    autoStack.orientation = .vertical
    autoStack.alignment = .leading
    autoStack.spacing = 4
    grid.addRow(with: [
      self.makeSectionLabel(NSLocalizedString("Automation:", comment: "Built-in display settings label")),
      autoStack,
    ])

    let shortcutDesc = self.makeDescriptionLabel(
      NSLocalizedString("Global keyboard shortcut to toggle the built-in display on or off.", comment: "Built-in display shortcut description")
    )
    let shortcutStack = NSStackView(views: [self.shortcutContainer, shortcutDesc])
    shortcutStack.orientation = .vertical
    shortcutStack.alignment = .leading
    shortcutStack.spacing = 4
    grid.addRow(with: [
      self.makeSectionLabel(NSLocalizedString("Toggle shortcut:", comment: "Built-in display settings label")),
      shortcutStack,
    ])

    self.view.addSubview(grid)
    NSLayoutConstraint.activate([
      self.view.widthAnchor.constraint(equalToConstant: 730),
      grid.topAnchor.constraint(equalTo: self.view.topAnchor, constant: 20),
      grid.bottomAnchor.constraint(equalTo: self.view.bottomAnchor, constant: -20),
      grid.leadingAnchor.constraint(equalTo: self.view.leadingAnchor, constant: 20),
      grid.trailingAnchor.constraint(equalTo: self.view.trailingAnchor, constant: -20),
    ])
  }

  private func configureControls() {
    self.statusLabel.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    self.statusLabel.preferredMaxLayoutWidth = 460

    self.fallbackLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    self.fallbackLabel.textColor = NSColor.systemOrange
    self.fallbackLabel.preferredMaxLayoutWidth = 460
    self.fallbackLabel.isHidden = true

    self.toggleButton.bezelStyle = .rounded
    self.toggleButton.target = self
    self.toggleButton.action = #selector(self.toggleButtonClicked(_:))

    self.standardDimRadio.title = NSLocalizedString("Standard Dim (Default)", comment: "Turn-off mode option")
    self.standardDimRadio.target = self
    self.standardDimRadio.action = #selector(self.modeRadioChanged(_:))

    self.hardwareDisconnectRadio.title = NSLocalizedString("Hardware Disconnect (Advanced)", comment: "Turn-off mode option")
    self.hardwareDisconnectRadio.target = self
    self.hardwareDisconnectRadio.action = #selector(self.modeRadioChanged(_:))

    self.hardwareAvailabilityLabel.stringValue = NSLocalizedString("Hardware Disconnect is not supported on this macOS version.", comment: "Hardware Disconnect availability warning")
    self.hardwareAvailabilityLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    self.hardwareAvailabilityLabel.textColor = NSColor.systemOrange
    self.hardwareAvailabilityLabel.preferredMaxLayoutWidth = 460

    self.autoTurnOffCheckbox.title = NSLocalizedString("Automatically turn off internal display when an external display is connected", comment: "Auto turn-off checkbox")
    self.autoTurnOffCheckbox.target = self
    self.autoTurnOffCheckbox.action = #selector(self.autoTurnOffCheckboxClicked(_:))

    self.shortcutContainer.translatesAutoresizingMaskIntoConstraints = false
    let recorder = KeyboardShortcuts.RecorderCocoa(for: .toggleInternalDisplay)
    recorder.placeholderString = NSLocalizedString("Toggle", comment: "Shown in record shortcut box")
    self.shortcutContainer.addSubview(recorder)
    NSLayoutConstraint.activate([
      self.shortcutContainer.widthAnchor.constraint(equalToConstant: 180),
      self.shortcutContainer.heightAnchor.constraint(equalToConstant: 24),
      recorder.leadingAnchor.constraint(equalTo: self.shortcutContainer.leadingAnchor),
      recorder.trailingAnchor.constraint(equalTo: self.shortcutContainer.trailingAnchor),
      recorder.topAnchor.constraint(equalTo: self.shortcutContainer.topAnchor),
      recorder.bottomAnchor.constraint(equalTo: self.shortcutContainer.bottomAnchor),
    ])
  }

  private func makeSectionLabel(_ text: String) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    label.alignment = .right
    return label
  }

  private func makeDescriptionLabel(_ text: String) -> NSTextField {
    let label = NSTextField(wrappingLabelWithString: text)
    label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    label.textColor = NSColor.secondaryLabelColor
    label.preferredMaxLayoutWidth = 455
    return label
  }

  private func addSeparatorRow(to grid: NSGridView) {
    let separator = NSBox()
    separator.boxType = .separator
    separator.translatesAutoresizingMaskIntoConstraints = false
    let row = grid.addRow(with: [separator])
    row.mergeCells(in: NSRange(location: 0, length: 2))
    separator.widthAnchor.constraint(equalToConstant: 690).isActive = true
  }

  @objc private func toggleButtonClicked(_: NSButton) {
    InternalDisplayController.shared.toggleInternalDisplay(userInitiated: true)
    self.populateSettings()
  }

  @objc private func modeRadioChanged(_ sender: NSButton) {
    if sender === self.standardDimRadio {
      InternalDisplayController.shared.applyPreferredMode(.standardDim)
      self.populateSettings()
      return
    }

    if prefs.bool(forKey: PrefKey.internalDisplayHardwareWarningAccepted.rawValue) {
      InternalDisplayController.shared.applyPreferredMode(.hardwareDisconnect)
      self.populateSettings()
      return
    }

    let alert = NSAlert()
    alert.messageText = NSLocalizedString("Enable Hardware Disconnect?", comment: "Shown in the alert dialog")
    alert.informativeText = NSLocalizedString(
      "Hardware Disconnect uses low-level system controls to power off the internal display pipeline completely. On rare occasions, a restart may be required to bring the built-in display back if recovery fails.",
      comment: "Shown in the alert dialog"
    )
    alert.addButton(withTitle: NSLocalizedString("Enable", comment: "Shown in the alert dialog"))
    alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Shown in the alert dialog"))
    alert.alertStyle = .warning

    let applyChoice: (NSApplication.ModalResponse) -> Void = { response in
      if response == .alertFirstButtonReturn {
        prefs.set(true, forKey: PrefKey.internalDisplayHardwareWarningAccepted.rawValue)
        InternalDisplayController.shared.applyPreferredMode(.hardwareDisconnect)
      }
      self.populateSettings()
    }

    if let window = self.view.window {
      alert.beginSheetModal(for: window, completionHandler: applyChoice)
    } else {
      applyChoice(alert.runModal())
    }
  }

  @objc private func autoTurnOffCheckboxClicked(_ sender: NSButton) {
    InternalDisplayController.shared.autoTurnOffOnExternal = sender.state == .on
    self.populateSettings()
  }
}

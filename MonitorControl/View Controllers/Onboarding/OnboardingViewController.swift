//  Copyright © MonitorControl. @JoniVR, @theOneyouseek, @waydabber and others

import Cocoa

class OnboardingViewController: NSViewController {
  @IBOutlet private var permissionsButton: NSButton!
  @IBOutlet private var permissionsDescriptionTextField: NSTextField?

  override func viewDidLoad() {
    super.viewDidLoad()
    self.updatePermissionsDescription()
    self.setPermissionsButtonState()
  }

  // MARK: - Actions

  @IBAction func toggleStartAtLoginTouched(_ sender: NSButton) {
    app.setStartAtLogin(enabled: sender.state == .on)
  }

  @IBAction func askForPermissionsButtonTouched(_: NSButton) {
    app.checkPermissions(firstAsk: true)
  }

  @IBAction func closeButtonTouched(_: NSButton) {
    self.view.window?.close()
  }

  // MARK: - Style

  private func updatePermissionsDescription() {
    if #available(macOS 27.3, *) {
      self.permissionsDescriptionTextField?.stringValue = NSLocalizedString(
        "To use the standard brightness and volume keys, add MonitorControl in System Settings > Privacy & Security > System & App Protection Override.\nYou can also use the menu sliders and custom keyboard shortcuts in Settings > Keyboard without granting this access.",
        comment: "Shown in the onboarding window"
      )
    }
  }

  private func setPermissionsButtonState() {
    let volumePermissions: Bool = [KeyboardVolume.media.rawValue, KeyboardVolume.both.rawValue].contains(prefs.integer(forKey: PrefKey.keyboardVolume.rawValue))
    let brigthnessPermissions: Bool = [KeyboardBrightness.media.rawValue, KeyboardBrightness.both.rawValue].contains(prefs.integer(forKey: PrefKey.keyboardBrightness.rawValue))
    let permissionsRequired: Bool = volumePermissions || brigthnessPermissions
    let enabled: Bool = !MediaKeyTapManager.readPrivileges(prompt: false) && permissionsRequired
    self.permissionsButton.image = enabled ? nil : NSImage(named: "onboarding_icon_checkmark")
  }
}

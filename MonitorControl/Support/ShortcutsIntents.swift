//  Copyright © MonitorControl. @JoniVR, @theOneyouseek, @waydabber and others

#if canImport(AppIntents)
  import AppIntents
  import Cocoa
  import os.log

  @available(macOS 13.0, *)
  struct DisplayEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Display"
    static var defaultQuery = DisplayEntityQuery()

    var id: UInt32

    @Property(title: "Name")
    var name: String

    @Property(title: "Is Built-in")
    var isBuiltIn: Bool

    var displayRepresentation: DisplayRepresentation {
      DisplayRepresentation(
        title: "\(self.name)",
        subtitle: self.isBuiltIn ? "Built-in Display" : "External Display"
      )
    }

    init(display: Display) {
      self.id = display.identifier
      let friendlyName = display.readPrefAsString(key: .friendlyName)
      self.name = friendlyName.isEmpty ? display.name : friendlyName
      self.isBuiltIn = CGDisplayIsBuiltin(display.identifier) != 0
    }
  }

  @available(macOS 13.0, *)
  struct DisplayEntityQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [UInt32]) async throws -> [DisplayEntity] {
      let idSet = Set(identifiers)
      return DisplayManager.shared.getAllDisplays()
        .filter { idSet.contains($0.identifier) }
        .map { DisplayEntity(display: $0) }
    }

    @MainActor
    func suggestedEntities() async throws -> [DisplayEntity] {
      DisplayManager.shared.getAllDisplays().map { DisplayEntity(display: $0) }
    }

    @MainActor
    func defaultResult() async -> DisplayEntity? {
      if let current = DisplayManager.shared.getCurrentDisplay() {
        return DisplayEntity(display: current)
      }
      return DisplayManager.shared.getAllDisplays().first.map { DisplayEntity(display: $0) }
    }
  }

  @available(macOS 13.0, *)
  enum ShortcutsError: Swift.Error, CustomLocalizedStringResourceConvertible {
    case noMatchingDisplays
    case unsupportedControl(String)

    var localizedStringResource: LocalizedStringResource {
      switch self {
      case .noMatchingDisplays:
        return "No matching connected displays were found."
      case let .unsupportedControl(detail):
        return "\(detail)"
      }
    }
  }

  @available(macOS 13.0, *)
  @MainActor
  private enum ShortcutsDisplayHelper {
    static func clampedNormalized(_ percent: Int) -> Float {
      Float(min(max(percent, 0), 100)) / 100.0
    }

    static func resolveDisplays(for entity: DisplayEntity?) throws -> [Display] {
      let all = DisplayManager.shared.getAllDisplays()
      if let entity = entity {
        let matched = all.filter { $0.identifier == entity.id }
        guard !matched.isEmpty else {
          throw ShortcutsError.noMatchingDisplays
        }
        return matched
      }
      guard !all.isEmpty else {
        throw ShortcutsError.noMatchingDisplays
      }
      return all
    }

    static func resolveOtherDisplays(for entity: DisplayEntity?, command: Command) throws -> [OtherDisplay] {
      let displays = try self.resolveDisplays(for: entity)
      let eligible = displays.compactMap { $0 as? OtherDisplay }.filter {
        !$0.readPrefAsBool(key: .unavailableDDC, for: command)
      }
      guard !eligible.isEmpty else {
        throw ShortcutsError.unsupportedControl("No connected display supports this DDC control.")
      }
      return eligible
    }

    static func applyBrightness(percent: Int, to display: Display, showOSD: Bool) -> Bool {
      guard !display.readPrefAsBool(key: .unavailableDDC, for: .brightness) else {
        return false
      }
      let value = self.clampedNormalized(percent)
      let success = display.setBrightness(value)
      if success {
        if let slider = display.sliderHandler[.brightness] {
          slider.setValue(value, displayID: display.identifier)
        }
        display.brightnessSyncSourceValue = value
        if showOSD, !display.readPrefAsBool(key: .hideOsd) {
          if display is AppleDisplay || (display as? OtherDisplay)?.isSw() == true {
            OSDUtils.showOsd(displayID: display.identifier, command: .brightness, value: value * 64, maxValue: 64)
          } else {
            OSDUtils.showOsd(displayID: display.identifier, command: .brightness, value: value, roundChiclet: false)
          }
        }
      }
      return success
    }

    static func applyContrast(percent: Int, to display: OtherDisplay, showOSD: Bool) -> Bool {
      guard !display.isSw() else {
        return false
      }
      let value = self.clampedNormalized(percent)
      let ddcValue = display.convValueToDDC(for: .contrast, from: value)
      display.writeDDCValues(command: .contrast, value: ddcValue)
      display.savePref(value, for: .contrast)
      if let slider = display.sliderHandler[.contrast] {
        slider.setValue(value, displayID: display.identifier)
      }
      if showOSD, !display.readPrefAsBool(key: .hideOsd) {
        OSDUtils.showOsd(displayID: display.identifier, command: .contrast, value: value, roundChiclet: false)
      }
      return true
    }

    static func applyVolume(percent: Int, to display: OtherDisplay, showOSD: Bool) -> Bool {
      let value = self.clampedNormalized(percent)
      var muteValue: Int?
      if display.readPrefAsInt(for: .audioMuteScreenBlank) == 1, value > 0 {
        muteValue = 2
      } else if display.readPrefAsInt(for: .audioMuteScreenBlank) != 1, value == 0 {
        muteValue = 1
      }
      if let muteValue = muteValue {
        if display.readPrefAsBool(key: .enableMuteUnmute) {
          display.writeDDCValues(command: .audioMuteScreenBlank, value: UInt16(muteValue))
        }
        display.savePref(muteValue, for: .audioMuteScreenBlank)
      }
      if !display.readPrefAsBool(key: .enableMuteUnmute) || value != 0 {
        display.writeDDCValues(command: .audioSpeakerVolume, value: display.convValueToDDC(for: .audioSpeakerVolume, from: value))
      }
      display.savePref(value, for: .audioSpeakerVolume)
      if let slider = display.sliderHandler[.audioSpeakerVolume] {
        slider.setValue(value, displayID: display.identifier)
      }
      if showOSD, !display.readPrefAsBool(key: .hideOsd) {
        OSDUtils.showOsd(displayID: display.identifier, command: .audioSpeakerVolume, value: value, roundChiclet: false)
      }
      return true
    }
  }

  @available(macOS 13.0, *)
  struct SetBrightnessIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Display Brightness"
    static var description = IntentDescription("Sets the brightness of a connected display, or all displays if none is selected.")

    @Parameter(title: "Brightness (%)", controlStyle: .slider, inclusiveRange: (0, 100))
    var brightness: Int

    @Parameter(title: "Display", description: "Leave empty to adjust all connected displays.")
    var display: DisplayEntity?

    @Parameter(title: "Show On-Screen Display", default: true)
    var showOSD: Bool

    static var parameterSummary: some ParameterSummary {
      Summary("Set \(\.$display) brightness to \(\.$brightness)%") {
        \.$showOSD
      }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
      let targets = try ShortcutsDisplayHelper.resolveDisplays(for: self.display)
      var updated = 0
      for target in targets {
        if ShortcutsDisplayHelper.applyBrightness(percent: self.brightness, to: target, showOSD: self.showOSD) {
          updated += 1
        }
      }
      guard updated > 0 else {
        throw ShortcutsError.unsupportedControl("Brightness control is unavailable for the selected display.")
      }
      os_log("Shortcuts SetBrightnessIntent set %d%% on %d display(s).", type: .info, self.brightness, updated)
      return .result()
    }
  }

  @available(macOS 13.0, *)
  struct GetBrightnessIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Display Brightness"
    static var description = IntentDescription("Returns the current brightness percentage (0–100) of a display.")

    @Parameter(title: "Display")
    var display: DisplayEntity

    static var parameterSummary: some ParameterSummary {
      Summary("Get brightness of \(\.$display)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
      let targets = try ShortcutsDisplayHelper.resolveDisplays(for: self.display)
      guard let target = targets.first else {
        throw ShortcutsError.noMatchingDisplays
      }
      let percent = Int((target.getBrightness() * 100.0).rounded())
      return .result(value: min(max(percent, 0), 100))
    }
  }

  @available(macOS 13.0, *)
  struct SetContrastIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Display Contrast"
    static var description = IntentDescription("Sets the DDC contrast of an external display, or all external displays if none is selected.")

    @Parameter(title: "Contrast (%)", controlStyle: .slider, inclusiveRange: (0, 100))
    var contrast: Int

    @Parameter(title: "Display", description: "Leave empty to adjust all supported external displays.")
    var display: DisplayEntity?

    @Parameter(title: "Show On-Screen Display", default: true)
    var showOSD: Bool

    static var parameterSummary: some ParameterSummary {
      Summary("Set \(\.$display) contrast to \(\.$contrast)%") {
        \.$showOSD
      }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
      let targets = try ShortcutsDisplayHelper.resolveOtherDisplays(for: self.display, command: .contrast)
      var updated = 0
      for target in targets {
        if ShortcutsDisplayHelper.applyContrast(percent: self.contrast, to: target, showOSD: self.showOSD) {
          updated += 1
        }
      }
      guard updated > 0 else {
        throw ShortcutsError.unsupportedControl("Contrast control is unavailable for the selected display.")
      }
      os_log("Shortcuts SetContrastIntent set %d%% on %d display(s).", type: .info, self.contrast, updated)
      return .result()
    }
  }

  @available(macOS 13.0, *)
  struct SetVolumeIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Display Volume"
    static var description = IntentDescription("Sets the DDC speaker volume of an external display, or all external displays if none is selected.")

    @Parameter(title: "Volume (%)", controlStyle: .slider, inclusiveRange: (0, 100))
    var volume: Int

    @Parameter(title: "Display", description: "Leave empty to adjust all supported external displays.")
    var display: DisplayEntity?

    @Parameter(title: "Show On-Screen Display", default: true)
    var showOSD: Bool

    static var parameterSummary: some ParameterSummary {
      Summary("Set \(\.$display) volume to \(\.$volume)%") {
        \.$showOSD
      }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
      let targets = try ShortcutsDisplayHelper.resolveOtherDisplays(for: self.display, command: .audioSpeakerVolume)
      for target in targets {
        _ = ShortcutsDisplayHelper.applyVolume(percent: self.volume, to: target, showOSD: self.showOSD)
      }
      os_log("Shortcuts SetVolumeIntent set %d%% on %d display(s).", type: .info, self.volume, targets.count)
      return .result()
    }
  }

  @available(macOS 13.0, *)
  struct ToggleMuteIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Display Mute"
    static var description = IntentDescription("Toggles audio mute on an external display, or all external displays if none is selected.")

    @Parameter(title: "Display", description: "Leave empty to toggle mute on all supported external displays.")
    var display: DisplayEntity?

    static var parameterSummary: some ParameterSummary {
      Summary("Toggle mute on \(\.$display)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
      let targets = try ShortcutsDisplayHelper.resolveOtherDisplays(for: self.display, command: .audioSpeakerVolume)
      for target in targets {
        target.toggleMute()
      }
      os_log("Shortcuts ToggleMuteIntent toggled mute on %d display(s).", type: .info, targets.count)
      return .result()
    }
  }

  @available(macOS 13.0, *)
  struct MonitorControlShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
      AppShortcut(
        intent: SetBrightnessIntent(),
        phrases: [
          "Set display brightness in \(.applicationName)",
          "Change screen brightness with \(.applicationName)",
        ],
        shortTitle: "Set Display Brightness",
        systemImageName: "sun.max"
      )
      AppShortcut(
        intent: SetVolumeIntent(),
        phrases: [
          "Set display volume in \(.applicationName)",
        ],
        shortTitle: "Set Display Volume",
        systemImageName: "speaker.wave.2"
      )
      AppShortcut(
        intent: ToggleMuteIntent(),
        phrases: [
          "Toggle display mute in \(.applicationName)",
        ],
        shortTitle: "Toggle Display Mute",
        systemImageName: "speaker.slash"
      )
    }
  }
#endif

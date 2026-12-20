//  Copyright © MonitorControl. @JoniVR, @theOneyouseek, @waydabber and others

import Cocoa
import CoreGraphics
import Foundation
import os.log

final class InternalDisplayController {
  static let shared = InternalDisplayController()

  private(set) var activeMode: InternalDisplayActiveMode = .none
  private(set) var lastFallbackMessage: String?

  private var isStarted = false
  private var isPerformingTransition = false
  private var pendingReHideAfterWake = false
  private var userManuallyRestoredWhileExternalConnected = false
  private var knownExternalDisplayCount = 0
  private var fallbackPollTimer: Timer?
  private let clamshellMonitor = ClamshellMonitor()
  private let skyLightQueue = DispatchQueue(label: "MonitorControl.SkyLightRecovery", qos: .userInitiated)

  private init() {}

  var isHidden: Bool {
    self.activeMode.isHidden
  }

  var isStandardDimActive: Bool {
    if case .standardDim = self.activeMode {
      return true
    }
    return false
  }

  var isHardwareDisconnectActive: Bool {
    if case .hardwareDisconnect = self.activeMode {
      return true
    }
    return false
  }

  var standardDimExternalDisplayID: CGDirectDisplayID? {
    if case let .standardDim(saved) = self.activeMode {
      return saved.externalID
    }
    return nil
  }

  var preferredMode: InternalDisplayOffMode {
    get {
      InternalDisplayOffMode(rawValue: prefs.integer(forKey: PrefKey.internalDisplayOffMode.rawValue)) ?? .standardDim
    }
    set {
      prefs.set(newValue.rawValue, forKey: PrefKey.internalDisplayOffMode.rawValue)
    }
  }

  var autoTurnOffOnExternal: Bool {
    get {
      prefs.bool(forKey: PrefKey.autoTurnOffInternalDisplay.rawValue)
    }
    set {
      prefs.set(newValue, forKey: PrefKey.autoTurnOffInternalDisplay.rawValue)
      if newValue {
        self.userManuallyRestoredWhileExternalConnected = false
      }
      self.notifyStateDidChange()
      if newValue, !self.isHidden, self.hasExternalDisplay, !DisplayTopologyHelper.isSessionLocked() {
        self.turnOffInternalDisplay(userInitiated: false)
      }
    }
  }

  var isHardwareDisconnectAvailable: Bool {
    SkyLightDisplayBridge.shared.isAvailable
  }

  var hasBuiltInDisplayHardware: Bool {
    self.isHidden || DisplayTopologyHelper.builtInDisplayID() != nil
  }

  var hasExternalDisplay: Bool {
    !DisplayTopologyHelper.externalDisplayIDs().isEmpty
  }

  var shouldShowMenuSection: Bool {
    self.isHidden || (DisplayTopologyHelper.builtInDisplayID() != nil && self.hasExternalDisplay)
  }

  func isHiddenDisplay(_ displayID: CGDirectDisplayID) -> Bool {
    switch self.activeMode {
    case .none:
      return false
    case let .standardDim(saved):
      return displayID == saved.builtinID || CGDisplayIsBuiltin(displayID) != 0
    case let .hardwareDisconnect(saved):
      return displayID == saved.builtinID || CGDisplayIsBuiltin(displayID) != 0
    }
  }

  func start(safeMode: Bool = false) {
    guard !self.isStarted else {
      return
    }
    self.isStarted = true
    self.recoverStrandedStateIfNeeded(forceRestore: safeMode)
    self.subscribeSessionAndClamshellObservers()
    self.knownExternalDisplayCount = DisplayTopologyHelper.externalDisplayIDs().count

    if !safeMode, self.autoTurnOffOnExternal, self.hasExternalDisplay, !DisplayTopologyHelper.isSessionLocked() {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        if self.autoTurnOffOnExternal, !self.isHidden, self.hasExternalDisplay, !DisplayTopologyHelper.isSessionLocked() {
          self.turnOffInternalDisplay(userInitiated: false)
        }
      }
    }
  }

  func toggleInternalDisplay(userInitiated: Bool = true) {
    if self.isHidden {
      self.turnOnInternalDisplay(reason: "toggle", userInitiated: userInitiated, allowRelaunchRecovery: true)
    } else {
      self.turnOffInternalDisplay(userInitiated: userInitiated)
    }
  }

  func applyPreferredMode(_ mode: InternalDisplayOffMode) {
    let previous = self.preferredMode
    self.preferredMode = mode
    guard previous != mode else {
      self.notifyStateDidChange()
      return
    }
    if self.isHidden {
      self.turnOnInternalDisplay(reason: "modeSwitch", userInitiated: false, allowRelaunchRecovery: false)
      if self.hasExternalDisplay {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
          self.turnOffInternalDisplay(userInitiated: true)
        }
      }
    } else {
      self.notifyStateDidChange()
    }
  }

  func turnOffInternalDisplay(userInitiated: Bool = true) {
    guard !self.isHidden, !self.isPerformingTransition else {
      return
    }
    guard let builtinID = DisplayTopologyHelper.builtInDisplayID() else {
      os_log("turnOffInternalDisplay aborted: no built-in display found", type: .info)
      return
    }
    guard let externalID = DisplayTopologyHelper.preferredMirrorTarget(from: DisplayTopologyHelper.externalDisplayIDs()) else {
      os_log("turnOffInternalDisplay aborted: no external display connected", type: .info)
      return
    }
    if !userInitiated, DisplayTopologyHelper.isSessionLocked() {
      os_log("turnOffInternalDisplay skipped: session is locked", type: .info)
      return
    }

    self.isPerformingTransition = true
    defer { self.isPerformingTransition = false }

    self.lastFallbackMessage = nil
    self.userManuallyRestoredWhileExternalConnected = false

    if self.preferredMode == .hardwareDisconnect {
      if self.performHardwareDisconnect(builtinID: builtinID, externalID: externalID) {
        os_log("Built-in display turned off using Hardware Disconnect", type: .info)
      } else {
        self.lastFallbackMessage = NSLocalizedString(
          "Hardware Disconnect isn't available right now, so Standard Dim was used instead.",
          comment: "Fallback notice when Hardware Disconnect fails"
        )
        os_log("Hardware Disconnect unavailable or failed; falling back to Standard Dim", type: .info)
        _ = self.performStandardDim(builtinID: builtinID, externalID: externalID)
      }
    } else {
      _ = self.performStandardDim(builtinID: builtinID, externalID: externalID)
    }

    self.notifyStateDidChange()
    menu?.updateMenus(dontClose: true)
    app?.updateMediaKeyTap()
  }

  func turnOnInternalDisplay(reason: String, userInitiated: Bool = false, allowRelaunchRecovery: Bool = false) {
    guard self.isHidden, !self.isPerformingTransition else {
      return
    }
    self.isPerformingTransition = true
    defer { self.isPerformingTransition = false }

    if userInitiated, self.hasExternalDisplay {
      self.userManuallyRestoredWhileExternalConnected = true
    }
    os_log("Restoring built-in display, reason=%{public}@", type: .info, reason)

    switch self.activeMode {
    case let .standardDim(saved):
      self.restoreStandardDim(saved)
    case let .hardwareDisconnect(saved):
      self.restoreHardwareDisconnect(saved, allowRelaunchRecovery: allowRelaunchRecovery)
    case .none:
      break
    }

    self.activeMode = .none
    self.notifyStateDidChange()
    menu?.updateMenus(dontClose: true)
    app?.updateMediaKeyTap()
  }

  func handleDisplayReconfiguration() {
    guard !self.isPerformingTransition else {
      return
    }
    let externalCount = DisplayTopologyHelper.externalDisplayIDs().count
    let previousCount = self.knownExternalDisplayCount
    self.knownExternalDisplayCount = externalCount

    if externalCount == 0 {
      self.handleAllExternalsDisconnected()
      return
    }

    if case let .standardDim(saved) = self.activeMode {
      self.reapplyStandardDimBlackoutAfterReconfig(saved)
    } else {
      self.scheduleAutoTurnOffIfNeeded(previousExternalCount: previousCount)
    }

    self.notifyStateDidChange()
  }

  func handleWillSleep() {
    if self.isHardwareDisconnectActive {
      self.pendingReHideAfterWake = true
      self.turnOnInternalDisplay(reason: "willSleep", userInitiated: false, allowRelaunchRecovery: false)
    } else if self.isStandardDimActive {
      self.pendingReHideAfterWake = true
    }
  }

  func handleDidWake() {
    let shouldReHide = self.pendingReHideAfterWake || (self.autoTurnOffOnExternal && !self.userManuallyRestoredWhileExternalConnected)
    self.pendingReHideAfterWake = false

    if case let .standardDim(saved) = self.activeMode, !saved.blackoutSuspendedForLock {
      self.applyBlackoutGamma(displayID: saved.builtinID)
    } else if shouldReHide, !self.isHidden, self.hasExternalDisplay, !DisplayTopologyHelper.isSessionLocked() {
      self.turnOffInternalDisplay(userInitiated: false)
    }
  }

  func handleApplicationWillTerminate() {
    if self.isHidden {
      self.turnOnInternalDisplay(reason: "terminate", userInitiated: false, allowRelaunchRecovery: false)
    }
  }

  func handleSettingsReset() {
    if self.isHidden {
      self.turnOnInternalDisplay(reason: "settingsReset", userInitiated: false, allowRelaunchRecovery: false)
    }
    self.lastFallbackMessage = nil
    self.userManuallyRestoredWhileExternalConnected = false
    self.pendingReHideAfterWake = false
    self.notifyStateDidChange()
  }
}

extension InternalDisplayController {
  // MARK: - Private: Reconfiguration Helpers

  private func handleAllExternalsDisconnected() {
    self.userManuallyRestoredWhileExternalConnected = false
    self.pendingReHideAfterWake = false
    if self.isHidden {
      self.turnOnInternalDisplay(reason: "noExternalDisplay", userInitiated: false, allowRelaunchRecovery: true)
    } else {
      self.notifyStateDidChange()
    }
  }

  private func reapplyStandardDimBlackoutAfterReconfig(_ saved: StandardDimSavedState) {
    guard !saved.blackoutSuspendedForLock else {
      return
    }
    self.applyBlackoutGamma(displayID: saved.builtinID)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
      if case let .standardDim(currentSaved) = self.activeMode, !currentSaved.blackoutSuspendedForLock {
        self.applyBlackoutGamma(displayID: currentSaved.builtinID)
      }
    }
  }

  private func scheduleAutoTurnOffIfNeeded(previousExternalCount: Int) {
    guard !self.isHidden, self.autoTurnOffOnExternal, app.sleepID == 0, !DisplayTopologyHelper.isSessionLocked() else {
      return
    }
    guard previousExternalCount == 0 || !self.userManuallyRestoredWhileExternalConnected else {
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
      guard !self.isHidden, self.autoTurnOffOnExternal, !self.userManuallyRestoredWhileExternalConnected, self.hasExternalDisplay, app.sleepID == 0, !DisplayTopologyHelper.isSessionLocked() else {
        return
      }
      self.turnOffInternalDisplay(userInitiated: false)
    }
  }

  // MARK: - Private: Standard Dim

  private func performStandardDim(builtinID: CGDirectDisplayID, externalID: CGDirectDisplayID) -> Bool {
    var currentBrightness: Float = 0.5
    if DisplayServicesGetBrightness(builtinID, &currentBrightness) != 0 || currentBrightness <= 0.01 {
      currentBrightness = 0.5
    }

    prefs.set(currentBrightness, forKey: PrefKey.internalDisplayStrandedBrightness.rawValue)
    prefs.set(Int(builtinID), forKey: PrefKey.internalDisplayStrandedBuiltinID.rawValue)

    let snapshot = MirrorSnapshot.capture(builtinID: builtinID, externalID: externalID)
    var config: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&config) == .success, let config = config else {
      self.clearStrandedStandardDimPrefs()
      return false
    }

    if CGDisplayMirrorsDisplay(externalID) != kCGNullDirectDisplay {
      CGConfigureDisplayMirrorOfDisplay(config, externalID, kCGNullDirectDisplay)
    }
    CGConfigureDisplayMirrorOfDisplay(config, builtinID, externalID)
    if let externalMode = snapshot.externalMode {
      CGConfigureDisplayWithDisplayMode(config, externalID, externalMode, nil)
    }

    let completeStatus = CGCompleteDisplayConfiguration(config, .forAppOnly)
    guard completeStatus == .success else {
      CGCancelDisplayConfiguration(config)
      self.clearStrandedStandardDimPrefs()
      os_log("Standard Dim CGCompleteDisplayConfiguration failed: %{public}d", type: .error, completeStatus.rawValue)
      return false
    }

    _ = DisplayServicesSetBrightness(builtinID, 0.0)
    self.applyBlackoutGamma(displayID: builtinID)

    let saved = StandardDimSavedState(
      builtinID: builtinID,
      builtinUUID: SkyLightDisplayBridge.uuidString(for: builtinID),
      externalID: externalID,
      previousBrightness: currentBrightness,
      mirrorSnapshot: snapshot,
      blackoutSuspendedForLock: false
    )
    self.activeMode = .standardDim(saved)
    self.startFallbackPollTimer()
    return true
  }

  private func restoreStandardDim(_ saved: StandardDimSavedState) {
    self.stopFallbackPollTimer()
    CGDisplayRestoreColorSyncSettings()

    let targetID = self.resolveBuiltInID(preferredID: saved.builtinID, uuid: saved.builtinUUID)
    _ = DisplayServicesSetBrightness(targetID, saved.previousBrightness)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
      var checkBrightness: Float = 0
      if DisplayServicesGetBrightness(targetID, &checkBrightness) == 0, abs(checkBrightness - saved.previousBrightness) > 0.03 {
        _ = DisplayServicesSetBrightness(targetID, saved.previousBrightness)
      }
    }

    _ = saved.mirrorSnapshot.restore(builtinID: targetID, option: .forAppOnly)
    self.clearStrandedStandardDimPrefs()
    if !prefs.bool(forKey: PrefKey.disableCombinedBrightness.rawValue) {
      DisplayManager.shared.restoreSwBrightnessForAllDisplays(async: false)
    }
  }

  private func applyBlackoutGamma(displayID: CGDirectDisplayID) {
    CGSetDisplayTransferByFormula(displayID, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0)
  }

  private func clearStrandedStandardDimPrefs() {
    prefs.removeObject(forKey: PrefKey.internalDisplayStrandedBrightness.rawValue)
    prefs.removeObject(forKey: PrefKey.internalDisplayStrandedBuiltinID.rawValue)
  }

  // MARK: - Private: Hardware Disconnect

  private func performHardwareDisconnect(builtinID: CGDirectDisplayID, externalID: CGDirectDisplayID) -> Bool {
    guard SkyLightDisplayBridge.shared.isAvailable else {
      return false
    }

    let uuid = SkyLightDisplayBridge.uuidString(for: builtinID)
    let snapshot = MirrorSnapshot.capture(builtinID: builtinID, externalID: externalID)

    prefs.set(true, forKey: PrefKey.internalDisplayHardwareArmed.rawValue)
    prefs.set(Int(builtinID), forKey: PrefKey.internalDisplayArmedBuiltinID.rawValue)
    prefs.set(uuid ?? "", forKey: PrefKey.internalDisplayArmedBuiltinUUID.rawValue)

    var config: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&config) == .success, let config = config else {
      self.clearHardwareArmedPrefs()
      return false
    }

    let disableStatus = SkyLightDisplayBridge.shared.setDisplayEnabled(config: config, displayID: builtinID, enabled: false)
    guard disableStatus == .success else {
      CGCancelDisplayConfiguration(config)
      self.clearHardwareArmedPrefs()
      os_log("SkyLight setDisplayEnabled(false) failed: %{public}d", type: .error, disableStatus.rawValue)
      return false
    }

    let completeStatus = CGCompleteDisplayConfiguration(config, .forSession)
    guard completeStatus == .success else {
      CGCancelDisplayConfiguration(config)
      self.clearHardwareArmedPrefs()
      os_log("Hardware Disconnect CGCompleteDisplayConfiguration failed: %{public}d", type: .error, completeStatus.rawValue)
      return false
    }

    let saved = HardwareDisconnectSavedState(builtinID: builtinID, builtinUUID: uuid, mirrorSnapshot: snapshot)
    self.activeMode = .hardwareDisconnect(saved)
    return true
  }

  private func restoreHardwareDisconnect(_ saved: HardwareDisconnectSavedState, allowRelaunchRecovery: Bool) {
    let targetID = self.resolveBuiltInID(preferredID: saved.builtinID, uuid: saved.builtinUUID)
    let succeeded = self.reenableOffMainThread(builtinID: targetID, timeout: 4.0)
    if succeeded {
      self.clearHardwareArmedPrefs()
      if let snapshot = saved.mirrorSnapshot, snapshot.builtinMirrorsMaster != kCGNullDirectDisplay || !snapshot.displaysMirroringBuiltin.isEmpty {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
          guard !self.isHidden else {
            return
          }
          let resolvedID = self.resolveBuiltInID(preferredID: targetID, uuid: saved.builtinUUID)
          _ = snapshot.restore(builtinID: resolvedID, option: .forSession)
        }
      }
      return
    }

    os_log("Hardware Disconnect guarded reenable failed or timed out", type: .error)
    if allowRelaunchRecovery {
      self.relaunchAppForRecovery()
    }
  }

  private func reenableOffMainThread(builtinID: CGDirectDisplayID, timeout: TimeInterval) -> Bool {
    guard SkyLightDisplayBridge.shared.isAvailable else {
      return false
    }
    let semaphore = DispatchSemaphore(value: 0)
    var success = false

    self.skyLightQueue.async {
      defer { semaphore.signal() }
      var config: CGDisplayConfigRef?
      guard CGBeginDisplayConfiguration(&config) == .success, let config = config else {
        return
      }
      let enableStatus = SkyLightDisplayBridge.shared.setDisplayEnabled(config: config, displayID: builtinID, enabled: true)
      guard enableStatus == .success else {
        CGCancelDisplayConfiguration(config)
        return
      }
      let completeStatus = CGCompleteDisplayConfiguration(config, .forSession)
      if completeStatus != .success {
        CGCancelDisplayConfiguration(config)
        return
      }
      success = true
    }

    return semaphore.wait(timeout: .now() + timeout) == .success && success
  }

  private func clearHardwareArmedPrefs() {
    prefs.removeObject(forKey: PrefKey.internalDisplayHardwareArmed.rawValue)
    prefs.removeObject(forKey: PrefKey.internalDisplayArmedBuiltinID.rawValue)
    prefs.removeObject(forKey: PrefKey.internalDisplayArmedBuiltinUUID.rawValue)
  }

  private func resolveBuiltInID(preferredID: CGDirectDisplayID, uuid: String?) -> CGDirectDisplayID {
    if let uuid = uuid, let resolved = SkyLightDisplayBridge.displayID(forUUIDString: uuid) {
      return resolved
    }
    if let currentBuiltIn = DisplayTopologyHelper.builtInDisplayID() {
      return currentBuiltIn
    }
    return preferredID
  }

  private func relaunchAppForRecovery() {
    self.clearHardwareArmedPrefs()
    let bundlePath = Bundle.main.bundlePath
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = ["-n", bundlePath]
    do {
      try process.run()
    } catch {
      os_log("Failed to relaunch MonitorControl for recovery: %{public}@", type: .error, error.localizedDescription)
    }
    NSApplication.shared.terminate(nil)
  }

  // MARK: - Private: Crash Recovery, Lock/Unlock, Clamshell & State Guard

  private func recoverStrandedStateIfNeeded(forceRestore: Bool) {
    if prefs.bool(forKey: PrefKey.internalDisplayHardwareArmed.rawValue) {
      let armedID = CGDirectDisplayID(prefs.integer(forKey: PrefKey.internalDisplayArmedBuiltinID.rawValue))
      let armedUUID = prefs.string(forKey: PrefKey.internalDisplayArmedBuiltinUUID.rawValue)
      let targetID = self.resolveBuiltInID(preferredID: armedID, uuid: armedUUID)
      if targetID != 0 {
        _ = self.reenableOffMainThread(builtinID: targetID, timeout: 4.0)
      }
      self.clearHardwareArmedPrefs()
      os_log("Recovered stranded Hardware Disconnect state at startup", type: .info)
    }

    let strandedBuiltinID = CGDirectDisplayID(prefs.integer(forKey: PrefKey.internalDisplayStrandedBuiltinID.rawValue))
    if strandedBuiltinID != 0 {
      var savedBrightness = prefs.float(forKey: PrefKey.internalDisplayStrandedBrightness.rawValue)
      if savedBrightness <= 0.01 {
        savedBrightness = 0.5
      }
      CGDisplayRestoreColorSyncSettings()
      let targetID = DisplayTopologyHelper.builtInDisplayID() ?? strandedBuiltinID
      _ = DisplayServicesSetBrightness(targetID, savedBrightness)
      self.clearStrandedStandardDimPrefs()
      os_log("Recovered stranded Standard Dim state at startup", type: .info)
    }

    if forceRestore, self.isHidden {
      self.turnOnInternalDisplay(reason: "safeMode", userInitiated: false, allowRelaunchRecovery: false)
    }
  }

  private func subscribeSessionAndClamshellObservers() {
    let center = DistributedNotificationCenter.default()
    center.addObserver(self, selector: #selector(self.handleSessionLocked), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
    center.addObserver(self, selector: #selector(self.handleSessionUnlocked), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)

    self.clamshellMonitor.onStateChanged = { [weak self] closed in
      self?.handleClamshellChanged(closed: closed)
    }
    self.clamshellMonitor.start()
  }

  @objc private func handleSessionLocked() {
    guard case var .standardDim(saved) = self.activeMode else {
      return
    }
    saved.blackoutSuspendedForLock = true
    self.activeMode = .standardDim(saved)
    CGDisplayRestoreColorSyncSettings()
    os_log("Session locked: Standard Dim blackout temporarily lifted", type: .info)
  }

  @objc private func handleSessionUnlocked() {
    guard case var .standardDim(saved) = self.activeMode else {
      return
    }
    saved.blackoutSuspendedForLock = false
    self.activeMode = .standardDim(saved)

    guard self.hasExternalDisplay else {
      self.turnOnInternalDisplay(reason: "noExternalOnUnlock", userInitiated: false, allowRelaunchRecovery: false)
      return
    }

    if CGDisplayMirrorsDisplay(saved.builtinID) != kCGNullDirectDisplay {
      _ = DisplayServicesSetBrightness(saved.builtinID, 0.0)
      self.applyBlackoutGamma(displayID: saved.builtinID)
      os_log("Session unlocked: Standard Dim blackout re-applied", type: .info)
    } else {
      os_log("Session unlocked: mirror lost during lock, re-hiding internal display", type: .info)
      self.turnOnInternalDisplay(reason: "mirrorLostAfterUnlock", userInitiated: false, allowRelaunchRecovery: false)
      self.turnOffInternalDisplay(userInitiated: false)
    }
  }

  private func handleClamshellChanged(closed: Bool) {
    if closed {
      if self.isHardwareDisconnectActive {
        self.pendingReHideAfterWake = true
        self.turnOnInternalDisplay(reason: "clamshellClosed", userInitiated: false, allowRelaunchRecovery: false)
      }
      return
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
      let shouldReHide = self.pendingReHideAfterWake || (self.autoTurnOffOnExternal && !self.userManuallyRestoredWhileExternalConnected)
      self.pendingReHideAfterWake = false
      if shouldReHide, !self.isHidden, self.hasExternalDisplay, !DisplayTopologyHelper.isSessionLocked() {
        self.turnOffInternalDisplay(userInitiated: false)
      }
    }
  }

  private func startFallbackPollTimer() {
    self.stopFallbackPollTimer()
    let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
      self?.checkStandardDimIntegrity()
    }
    RunLoop.main.add(timer, forMode: .common)
    self.fallbackPollTimer = timer
  }

  private func stopFallbackPollTimer() {
    self.fallbackPollTimer?.invalidate()
    self.fallbackPollTimer = nil
  }

  private func checkStandardDimIntegrity() {
    guard case let .standardDim(saved) = self.activeMode else {
      self.stopFallbackPollTimer()
      return
    }
    guard !saved.blackoutSuspendedForLock, !self.isPerformingTransition else {
      return
    }
    if !self.hasExternalDisplay || CGDisplayMirrorsDisplay(saved.builtinID) == kCGNullDirectDisplay {
      os_log("Standard Dim state guard detected lost mirror or external display; restoring", type: .info)
      self.turnOnInternalDisplay(reason: "stateGuard", userInitiated: false, allowRelaunchRecovery: false)
    }
  }

  private func notifyStateDidChange() {
    DispatchQueue.main.async {
      NotificationCenter.default.post(name: .internalDisplayStateDidChange, object: self)
    }
  }
}

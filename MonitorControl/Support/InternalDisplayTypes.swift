//  Copyright © MonitorControl. @JoniVR, @theOneyouseek, @waydabber and others

import Cocoa
import ColorSync
import CoreGraphics
import Foundation
import os.log

enum InternalDisplayOffMode: Int {
  case standardDim = 0
  case hardwareDisconnect = 1
}

enum InternalDisplayError: LocalizedError {
  case noBuiltInDisplay
  case noExternalDisplay
  case hardwareDisconnectUnavailable
  case displayConfigFailed(CGError)
  case mirrorRestoreFailed

  var errorDescription: String? {
    switch self {
    case .noBuiltInDisplay:
      return NSLocalizedString("No built-in display detected.", comment: "Internal display error")
    case .noExternalDisplay:
      return NSLocalizedString("Connect an external display to turn off the built-in display.", comment: "Internal display error")
    case .hardwareDisconnectUnavailable:
      return NSLocalizedString("Hardware Disconnect isn't supported on this macOS version.", comment: "Internal display error")
    case let .displayConfigFailed(status):
      return String(format: NSLocalizedString("macOS refused the display configuration change (error %d).", comment: "Internal display error"), status.rawValue)
    case .mirrorRestoreFailed:
      return NSLocalizedString("The previous display arrangement couldn't be restored.", comment: "Internal display error")
    }
  }
}

struct MirrorSnapshot {
  let builtinMirrorsMaster: CGDirectDisplayID
  let displaysMirroringBuiltin: [CGDirectDisplayID]
  let externalDisplayID: CGDirectDisplayID
  let externalMode: CGDisplayMode?

  static func capture(builtinID: CGDirectDisplayID, externalID: CGDirectDisplayID) -> MirrorSnapshot {
    let master = CGDisplayMirrorsDisplay(builtinID)
    var mirroringBuiltin: [CGDirectDisplayID] = []
    for displayID in DisplayTopologyHelper.onlineDisplayIDs() where displayID != builtinID {
      if CGDisplayMirrorsDisplay(displayID) == builtinID {
        mirroringBuiltin.append(displayID)
      }
    }
    let externalMode = CGDisplayCopyDisplayMode(externalID)
    return MirrorSnapshot(
      builtinMirrorsMaster: master,
      displaysMirroringBuiltin: mirroringBuiltin,
      externalDisplayID: externalID,
      externalMode: externalMode
    )
  }

  func restore(builtinID: CGDirectDisplayID, option: CGConfigureOption) -> Bool {
    guard CGDisplayIsOnline(builtinID) != 0 else {
      return false
    }
    var config: CGDisplayConfigRef?
    let beginStatus = CGBeginDisplayConfiguration(&config)
    guard beginStatus == .success, let config = config else {
      os_log("MirrorSnapshot restore CGBeginDisplayConfiguration failed: %{public}d", type: .error, beginStatus.rawValue)
      return false
    }

    let masterTarget: CGDirectDisplayID
    if self.builtinMirrorsMaster != kCGNullDirectDisplay, CGDisplayIsOnline(self.builtinMirrorsMaster) != 0 {
      masterTarget = self.builtinMirrorsMaster
    } else {
      masterTarget = kCGNullDirectDisplay
    }
    CGConfigureDisplayMirrorOfDisplay(config, builtinID, masterTarget)

    for mirroredID in self.displaysMirroringBuiltin where CGDisplayIsOnline(mirroredID) != 0 {
      CGConfigureDisplayMirrorOfDisplay(config, mirroredID, builtinID)
    }

    let completeStatus = CGCompleteDisplayConfiguration(config, option)
    if completeStatus != .success {
      CGCancelDisplayConfiguration(config)
      os_log("MirrorSnapshot restore CGCompleteDisplayConfiguration failed: %{public}d", type: .error, completeStatus.rawValue)
      return false
    }
    return true
  }
}

struct StandardDimSavedState {
  let builtinID: CGDirectDisplayID
  let builtinUUID: String?
  let externalID: CGDirectDisplayID
  let previousBrightness: Float
  let mirrorSnapshot: MirrorSnapshot
  var blackoutSuspendedForLock: Bool
}

struct HardwareDisconnectSavedState {
  let builtinID: CGDirectDisplayID
  let builtinUUID: String?
  let mirrorSnapshot: MirrorSnapshot?
}

enum InternalDisplayActiveMode {
  case none
  case standardDim(StandardDimSavedState)
  case hardwareDisconnect(HardwareDisconnectSavedState)

  var isHidden: Bool {
    switch self {
    case .none:
      return false
    case .standardDim, .hardwareDisconnect:
      return true
    }
  }
}

final class SkyLightDisplayBridge {
  static let shared = SkyLightDisplayBridge()

  typealias ConfigureDisplayEnabledFn = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError

  private var handle: UnsafeMutableRawPointer?
  private var configureDisplayEnabledFn: ConfigureDisplayEnabledFn?

  var isAvailable: Bool {
    self.configureDisplayEnabledFn != nil
  }

  private init() {
    let path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
    guard let loaded = dlopen(path, RTLD_LAZY) else {
      os_log("Unable to open SkyLight framework", type: .info)
      return
    }
    self.handle = loaded
    let symbol = dlsym(loaded, "CGSConfigureDisplayEnabled") ?? dlsym(loaded, "SLSConfigureDisplayEnabled")
    if let symbol = symbol {
      self.configureDisplayEnabledFn = unsafeBitCast(symbol, to: ConfigureDisplayEnabledFn.self)
      os_log("SkyLight display enable/disable symbol loaded successfully", type: .info)
    } else {
      os_log("SkyLight CGS/SLSConfigureDisplayEnabled symbol unavailable", type: .info)
    }
  }

  func setDisplayEnabled(config: CGDisplayConfigRef?, displayID: CGDirectDisplayID, enabled: Bool) -> CGError {
    guard let fn = self.configureDisplayEnabledFn else {
      return .notImplemented
    }
    return fn(config, displayID, enabled)
  }

  static func uuidString(for displayID: CGDirectDisplayID) -> String? {
    guard let uuidRef = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
      return nil
    }
    return CFUUIDCreateString(kCFAllocatorDefault, uuidRef) as String?
  }

  static func displayID(forUUIDString uuidString: String) -> CGDirectDisplayID? {
    guard !uuidString.isEmpty, let uuidRef = CFUUIDCreateFromString(kCFAllocatorDefault, uuidString as CFString) else {
      return nil
    }
    let resolved = CGDisplayGetDisplayIDFromUUID(uuidRef)
    return resolved == kCGNullDirectDisplay ? nil : resolved
  }
}

enum DisplayTopologyHelper {
  static func onlineDisplayIDs() -> [CGDirectDisplayID] {
    var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
    var displayCount: UInt32 = 0
    guard CGGetOnlineDisplayList(16, &displayIDs, &displayCount) == .success else {
      return []
    }
    return Array(displayIDs.prefix(Int(displayCount))).filter { $0 != 0 }
  }

  static func builtInDisplayID() -> CGDirectDisplayID? {
    self.onlineDisplayIDs().first { CGDisplayIsBuiltin($0) != 0 }
  }

  static func externalDisplayIDs() -> [CGDirectDisplayID] {
    self.onlineDisplayIDs().filter {
      CGDisplayIsBuiltin($0) == 0 && !DisplayManager.isDummy(displayID: $0)
    }
  }

  static func preferredMirrorTarget(from externals: [CGDirectDisplayID]) -> CGDirectDisplayID? {
    guard !externals.isEmpty else {
      return nil
    }
    let mainID = CGMainDisplayID()
    if externals.contains(mainID) {
      return mainID
    }
    return externals.max { lhs, rhs in
      let lhsBounds = CGDisplayBounds(lhs)
      let rhsBounds = CGDisplayBounds(rhs)
      return (lhsBounds.width * lhsBounds.height) < (rhsBounds.width * rhsBounds.height)
    }
  }

  static func isSessionLocked() -> Bool {
    guard let sessionInfo = CGSessionCopyCurrentDictionary() as? [String: Any] else {
      return false
    }
    if let locked = sessionInfo["CGSSessionScreenIsLocked"] as? Bool {
      return locked
    }
    if let lockedNumber = sessionInfo["CGSSessionScreenIsLocked"] as? NSNumber {
      return lockedNumber.boolValue
    }
    return false
  }
}

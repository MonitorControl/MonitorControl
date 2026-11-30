//  Copyright © MonitorControl. @JoniVR, @theOneyouseek, @waydabber and others

import Foundation
import IOKit
import os.log

final class ClamshellMonitor {
  var onStateChanged: ((Bool) -> Void)?
  private(set) var isClosed = false

  private var notificationPort: IONotificationPortRef?
  private var notification: io_object_t = 0
  private var rootDomain: io_service_t = 0
  private let queue = DispatchQueue(label: "MonitorControl.ClamshellMonitor")

  deinit {
    self.stop()
  }

  func start() {
    guard self.rootDomain == 0 else {
      return
    }
    let mainPort: mach_port_t
    if #available(macOS 12.0, *) {
      mainPort = kIOMainPortDefault
    } else {
      mainPort = kIOMasterPortDefault
    }
    let service = IOServiceGetMatchingService(mainPort, IOServiceMatching("IOPMrootDomain"))
    guard service != 0 else {
      os_log("ClamshellMonitor: failed to find IOPMrootDomain", type: .info)
      return
    }
    self.rootDomain = service
    self.isClosed = self.readClamshellClosedState(service: service) ?? false

    guard let port = IONotificationPortCreate(mainPort) else {
      os_log("ClamshellMonitor: IONotificationPortCreate failed", type: .error)
      self.stop()
      return
    }
    self.notificationPort = port
    IONotificationPortSetDispatchQueue(port, self.queue)

    let callback: IOServiceInterestCallback = { refcon, service, _, _ in
      guard let refcon = refcon else {
        return
      }
      let monitor = Unmanaged<ClamshellMonitor>.fromOpaque(refcon).takeUnretainedValue()
      monitor.handleInterestNotification(service: service)
    }

    let status = IOServiceAddInterestNotification(
      port,
      service,
      kIOGeneralInterest,
      callback,
      Unmanaged.passUnretained(self).toOpaque(),
      &self.notification
    )
    if status != KERN_SUCCESS {
      os_log("ClamshellMonitor: IOServiceAddInterestNotification failed: %{public}d", type: .error, status)
      self.stop()
    }
  }

  func stop() {
    if self.notification != 0 {
      IOObjectRelease(self.notification)
      self.notification = 0
    }
    if let port = self.notificationPort {
      IONotificationPortDestroy(port)
      self.notificationPort = nil
    }
    if self.rootDomain != 0 {
      IOObjectRelease(self.rootDomain)
      self.rootDomain = 0
    }
  }

  private func handleInterestNotification(service: io_service_t) {
    guard let closed = self.readClamshellClosedState(service: service), closed != self.isClosed else {
      return
    }
    self.isClosed = closed
    os_log("Clamshell state changed: closed=%{bool,public}d", type: .info, closed)
    DispatchQueue.main.async {
      self.onStateChanged?(closed)
    }
  }

  private func readClamshellClosedState(service: io_service_t) -> Bool? {
    guard let prop = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
      return nil
    }
    if let boolValue = prop as? Bool {
      return boolValue
    }
    if let numberValue = prop as? NSNumber {
      return numberValue.boolValue
    }
    return nil
  }
}

import Cocoa

extension NSNotification.Name {
  static let accessibilityApi = NSNotification.Name(rawValue: "com.apple.accessibility.api")
  static let internalDisplayStateDidChange = NSNotification.Name("MonitorControl.internalDisplayStateDidChange")
}

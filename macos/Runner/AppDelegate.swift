import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var appearanceObservation: NSKeyValueObservation?

  override func application(_ application: NSApplication, open urls: [URL]) {
    ScheduleInbox.receive(urls)
    application.activate(ignoringOtherApps: true)
    mainFlutterWindow?.makeKeyAndOrderFront(nil)
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    // Tahoe renders the layered app icon itself. Use flat Dock variants on older macOS.
    if #available(macOS 26.0, *) { return }
    appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
      DispatchQueue.main.async { self?.updateDockIcon() }
    }
  }

  private func updateDockIcon() {
    let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    if let icon = NSImage(named: isDark ? "DesktopIconDark" : "DesktopIconLight") {
      NSApp.applicationIconImage = icon
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

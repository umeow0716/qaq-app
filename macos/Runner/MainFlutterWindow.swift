import Cocoa
import Quartz
import FlutterMacOS

class MainFlutterWindow: NSWindow, QLPreviewPanelDataSource {
  private var previewURL: NSURL?
  private var sharingPicker: NSSharingServicePicker?

  override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
    previewURL != nil
  }

  override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
    panel.dataSource = self
  }

  override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
    panel.dataSource = nil
  }

  func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURL == nil ? 0 : 1 }

  func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
    previewURL
  }

  private func preview(_ path: String) -> Bool {
    guard FileManager.default.isReadableFile(atPath: path), let panel = QLPreviewPanel.shared() else { return false }
    let url = NSURL(fileURLWithPath: path)
    if panel.isVisible && previewURL == url {
      panel.orderOut(nil)
      return true
    }
    previewURL = url
    panel.updateController()
    panel.reloadData()
    panel.makeKeyAndOrderFront(nil)
    return true
  }

  private func share(_ path: String) -> Bool {
    guard let view = contentView, FileManager.default.isReadableFile(atPath: path) else { return false }
    let picker = NSSharingServicePicker(items: [URL(fileURLWithPath: path)])
    sharingPicker = picker
    let point = view.convert(mouseLocationOutsideOfEventStream, from: nil)
    let anchor = view.bounds.contains(point) ? point : NSPoint(x: view.bounds.midX, y: view.bounds.midY)
    picker.show(relativeTo: NSRect(origin: anchor, size: .zero), of: view, preferredEdge: .minY)
    return true
  }

  private static func deviceInfo() -> [String: String] {
    var size = 0
    var model = "Mac"
    if sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 {
      var buffer = [CChar](repeating: 0, count: size)
      if sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 { model = String(cString: buffer) }
    }
    let v = ProcessInfo.processInfo.operatingSystemVersion
    return ["model": model, "system": "macOS", "release": "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"]
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let channel = FlutterMethodChannel(
      name: "qaq/global", binaryMessenger: flutterViewController.engine.binaryMessenger)
    let network = AppleNetworkBridge()
    ScheduleInbox.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "get_feedback_device_info":
        result(MainFlutterWindow.deviceInfo())
      case "take_schedule":
        result(ScheduleInbox.takeNext())
      case "update_home_screen_weight":
        result(ScheduleInbox.updateWidget(call.arguments))
      case "preview_file":
        guard let path = call.arguments as? String else { result(false); return }
        result(self?.preview(path) ?? false)
      case "share_file":
        guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else { result(false); return }
        result(self?.share(path) ?? false)
      case "reveal_download":
        guard let path = call.arguments as? String else {
          result(FlutterError(code: "INVALID_DOWNLOAD_PATH", message: nil, details: nil))
          return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        result(nil)
      default:
        network.handle(call, result: result)
      }
    }

    super.awakeFromNib()
  }
}

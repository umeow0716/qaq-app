import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let channel = FlutterMethodChannel(
      name: "qaq/global", binaryMessenger: flutterViewController.engine.binaryMessenger)
    let network = AppleNetworkBridge()
    channel.setMethodCallHandler { call, result in
      switch call.method {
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

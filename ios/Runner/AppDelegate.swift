import UIKit
import QuickLook
import Flutter
import UserNotifications
import WidgetKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, QLPreviewControllerDataSource {
  private var previewItem: NSURL?

  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { previewItem == nil ? 0 : 1 }

  func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
    previewItem!
  }

  override func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                            completionHandler: @escaping () -> Void) {
    if identifier == BackgroundDownloads.identifier {
      BackgroundDownloads.shared.eventsFinished = completionHandler
      _ = BackgroundDownloads.shared.session
    } else {
      super.application(application, handleEventsForBackgroundURLSession: identifier, completionHandler: completionHandler)
    }
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    }
    if(!UserDefaults.standard.bool(forKey: "Notification")) {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UserDefaults.standard.set(true, forKey: "Notification")
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "qaq/global",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    SceneDelegate.channel = channel
    BackgroundDownloads.shared.channel = channel
    let network = AppleNetworkBridge()
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "take_schedule":
        result(SceneDelegate.takeNext())
      case "get_feedback_device_info":
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        result(["model": model, "system": UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS",
                "release": UIDevice.current.systemVersion])
      case "preview_file":
        guard let path = call.arguments as? String, let presenter = Self.topViewController(),
              FileManager.default.fileExists(atPath: path) else { result(false); return }
        let url = NSURL(fileURLWithPath: path)
        guard QLPreviewController.canPreview(url) else { result(false); return }
        self.previewItem = url
        let preview = QLPreviewController()
        preview.dataSource = self
        presenter.present(preview, animated: true) { result(true) }
      case "download":
        result(BackgroundDownloads.shared.enqueue(call.arguments as? [String: String] ?? [:]))
      case "begin_transfer", "end_transfer":
        guard let id = call.arguments as? String else { result(false); return }
        if call.method == "begin_transfer" { BackgroundDownloads.shared.begin(id) }
        else { BackgroundDownloads.shared.end(id) }
        result(true)
      case "update_home_screen_weight":
        guard let url = CourseSnapshot.url, let archive = CourseSnapshot.archive else {
          result(false)
          return
        }
        do {
          if let args = call.arguments as? [String: Any],
             let png = args["png"] as? FlutterStandardTypedData, let lessons = args["lessons"] as? [[String: Any]] {
            let data = try PropertyListSerialization.data(
              fromPropertyList: ["png": png.data, "lessons": lessons], format: .binary, options: 0)
            try data.write(to: archive, options: .atomic)
          } else if call.arguments == nil {
            if FileManager.default.fileExists(atPath: archive.path) {
              try FileManager.default.removeItem(at: archive)
            }
          } else {
            result(false)
            return
          }
          if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
          WidgetCenter.shared.reloadTimelines(ofKind: CourseSnapshot.kind)
          result(true)
        } catch {
          result(false)
        }
      case "share_file":
        self.shareFile(call, result: result)
      default:
        network.handle(call, result: result)
      }
    }
  }

  private func shareFile(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard
      let arguments = call.arguments as? [String: Any],
      let path = arguments["path"] as? String,
      !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      result(FlutterError(code: "INVALID_SHARE_PATH", message: "A file path is required.", details: nil))
      return
    }

    guard FileManager.default.fileExists(atPath: path) else {
      result(FlutterError(code: "SHARE_FILE_NOT_FOUND", message: "The file does not exist.", details: nil))
      return
    }

    DispatchQueue.main.async {
      guard let presenter = Self.topViewController() else {
        result(FlutterError(code: "SHARE_FILE_FAILED", message: "Unable to find a view controller.", details: nil))
        return
      }

      let controller = UIActivityViewController(activityItems: [URL(fileURLWithPath: path)], applicationActivities: nil)
      if let popover = controller.popoverPresentationController {
        popover.sourceView = presenter.view
        popover.sourceRect = CGRect(
          x: presenter.view.bounds.midX,
          y: presenter.view.bounds.midY,
          width: 1,
          height: 1
        )
        popover.permittedArrowDirections = []
      }
      presenter.present(controller, animated: true) {
        result(true)
      }
    }
  }

  private static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let root = scenes
      .flatMap { $0.windows }
      .first(where: { $0.isKeyWindow })?
      .rootViewController

    var current = root
    while let presented = current?.presentedViewController {
      current = presented
    }
    if let navigation = current as? UINavigationController {
      return navigation.visibleViewController ?? navigation
    }
    if let tab = current as? UITabBarController {
      return tab.selectedViewController ?? tab
    }
    return current
  }
}

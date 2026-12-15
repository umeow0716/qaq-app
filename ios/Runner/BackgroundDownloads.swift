import Flutter
import UIKit
import UserNotifications

// Only direct, unauthenticated HTTPS downloads can outlive the Flutter process.
// WebKit and the in-process VPN retain ownership of their own requests.
final class BackgroundDownloads: NSObject, URLSessionDownloadDelegate {
  static let shared = BackgroundDownloads()
  static let identifier = "dev.umeow.qaq.downloads"
  var eventsFinished: (() -> Void)?
  var channel: FlutterMethodChannel?
  private var extensions: [String: UIBackgroundTaskIdentifier] = [:]

  lazy var session: URLSession = {
    let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    config.sessionSendsLaunchEvents = true
    return URLSession(configuration: config, delegate: self, delegateQueue: .main)
  }()

  func begin(_ id: String) {
    guard extensions[id] == nil else { return }
    extensions[id] = UIApplication.shared.beginBackgroundTask(withName: "QAQ download") { [weak self] in
      self?.end(id)
    }
  }

  func end(_ id: String) {
    if let task = extensions.removeValue(forKey: id), task != .invalid {
      UIApplication.shared.endBackgroundTask(task)
    }
  }

  private struct Target: Codable {
    let folder: String
    let name: String
    let success: String
    let failure: String
  }

  func enqueue(_ args: [String: String]) -> Bool {
    guard let raw = args["url"], let url = URL(string: raw), url.scheme == "https",
          url.user == nil, url.password == nil,
          let name = args["name"], let folder = args["folder"],
          let success = args["success"], let failure = args["failure"] else { return false }
    let target = Target(folder: folder, name: name, success: success, failure: failure)
    guard let encoded = try? JSONEncoder().encode(target) else { return false }
    var request = URLRequest(url: url)
    if let referer = args["referer"] { request.setValue(referer, forHTTPHeaderField: "Referer") }
    let task = session.downloadTask(with: request)
    task.taskDescription = String(decoding: encoded, as: UTF8.self)
    task.resume()
    return true
  }

  private func target(_ task: URLSessionTask) -> Target? {
    guard let value = task.taskDescription else { return nil }
    return try? JSONDecoder().decode(Target.self, from: Data(value.utf8))
  }

  func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                  didWriteData bytes: Int64, totalBytesWritten written: Int64,
                  totalBytesExpectedToWrite total: Int64) {
    guard let item = target(task) else { return }
    channel?.invokeMethod("progress", arguments: [
      "id": "background-\(task.taskIdentifier)", "name": item.name, "received": written, "total": total
    ])
  }

  func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                  didFinishDownloadingTo location: URL) {
    guard let item = target(task), let response = task.response as? HTTPURLResponse,
          (200..<300).contains(response.statusCode), response.mimeType != "text/html" else { return }
    let root = URL.documentsDirectory.appending(path: "QAQ", directoryHint: .isDirectory)
    let folder = root.appending(path: item.folder, directoryHint: .isDirectory).standardizedFileURL
    guard folder.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/"),
          !item.name.contains("/"), !item.name.isEmpty else { return }
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      var file = folder.appendingPathComponent(item.name)
      if file.pathExtension.isEmpty, let ext = (response.suggestedFilename as NSString?)?.pathExtension, !ext.isEmpty {
        file.appendPathExtension(ext)
      }
      let base = file.deletingPathExtension().lastPathComponent
      let suffix = file.pathExtension.isEmpty ? "" : "." + file.pathExtension
      var index = 1
      while FileManager.default.fileExists(atPath: file.path) {
        file = folder.appendingPathComponent("\(base) (\(index))\(suffix)")
        index += 1
      }
      try FileManager.default.moveItem(at: location, to: file)
      finish(task, item: item, file: file)
    } catch {
      finish(task, item: item, file: nil)
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    if let item = target(task) { finish(task, item: item, file: nil) }
  }

  private func finish(_ task: URLSessionTask, item: Target, file: URL?) {
    task.taskDescription = nil
    let id = "background-\(task.taskIdentifier)"
    channel?.invokeMethod("finished", arguments: ["id": id])
    let content = UNMutableNotificationContent()
    content.title = file?.lastPathComponent ?? item.name
    content.body = file == nil ? item.failure : item.success
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    let completion = eventsFinished
    eventsFinished = nil
    completion?()
  }
}

import Flutter
import UIKit

// A scene may receive a document before Flutter's first frame or before login.
final class SceneDelegate: FlutterSceneDelegate {
  private static var pending: [String] = []
  static var channel: FlutterMethodChannel?

  static func takeNext() -> String? {
    pending.isEmpty ? nil : pending.removeFirst()
  }

  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
                      options connectionOptions: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    receive(connectionOptions.urlContexts)
  }

  override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: contexts)
    receive(contexts)
  }

  private func receive(_ contexts: Set<UIOpenURLContext>) {
    for context in contexts {
      let url = context.url
      if url.isFileURL && url.pathExtension.lowercased() == "qaqschedule" {
        DispatchQueue.global(qos: .userInitiated).async {
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          var contents: String?
          NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: nil) { file in
            guard let handle = try? FileHandle(forReadingFrom: file) else { return }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: 1_048_577), data.count <= 1_048_576 else { return }
            contents = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
          }
          let value = contents ?? ""
          DispatchQueue.main.async { Self.enqueue(value) }
        }
      } else if url.scheme == "qaq", url.host == "course-table",
                ["/view", "/share"].contains(url.path) {
        Self.enqueue(url.absoluteString)
      }
    }
  }

  private static func enqueue(_ value: String) {
    guard pending.count < 8 else { return }
    pending.append(value)
    channel?.invokeMethod("scheduleAvailable", arguments: nil)
  }
}

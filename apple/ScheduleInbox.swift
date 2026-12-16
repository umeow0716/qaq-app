#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif
import WidgetKit

enum ScheduleInbox {
  private static var pending: [String] = []
  static var channel: FlutterMethodChannel?

  static func takeNext() -> String? {
    pending.isEmpty ? nil : pending.removeFirst()
  }

  static func receive(_ urls: [URL]) {
    for url in urls {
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

  static func updateWidget(_ arguments: Any?) -> Bool {
    guard let url = CourseSnapshot.url, let archive = CourseSnapshot.archive else {
      return false
    }
    do {
      if let args = arguments as? [String: Any],
         let png = args["png"] as? FlutterStandardTypedData, let lessons = args["lessons"] as? [[String: Any]] {
        let data = try PropertyListSerialization.data(
          fromPropertyList: ["png": png.data, "lessons": lessons], format: .binary, options: 0)
        try data.write(to: archive, options: .atomic)
      } else if arguments == nil {
        if FileManager.default.fileExists(atPath: archive.path) {
          try FileManager.default.removeItem(at: archive)
        }
      } else {
        return false
      }
      if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
      WidgetCenter.shared.reloadTimelines(ofKind: CourseSnapshot.kind)
      return true
    } catch {
      return false
    }
  }
}

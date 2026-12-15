import Foundation

enum CourseSnapshot {
  static let kind = "CourseWidget"
  static var archive: URL? { url?.deletingPathExtension().appendingPathExtension("plist") }
  static var url: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.umeow.qaq")?
      .appendingPathComponent("course_widget.png")
  }
}

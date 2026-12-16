import Foundation
#if os(macOS)
import Security
#endif

enum CourseSnapshot {
  static let kind = "CourseWidget"
  static var archive: URL? { url?.deletingPathExtension().appendingPathExtension("plist") }
  private static var group: String? {
    #if os(macOS)
    guard let task = SecTaskCreateFromSelf(nil),
          let groups = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) as? [String]
    else { return nil }
    return groups.first { $0.hasSuffix(".dev.umeow.qaq.mac") }
    #else
    return "group.dev.umeow.qaq"
    #endif
  }

  static var url: URL? {
    guard let group else { return nil }
    return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
      .appendingPathComponent("course_widget.png")
  }
}

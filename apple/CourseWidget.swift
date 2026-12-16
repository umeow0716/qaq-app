import ImageIO
import SwiftUI
import WidgetKit

struct Lesson: Decodable {
  let day: Int
  let start, end, name, room: String
}

struct Snapshot: Decodable {
  let png: Data
  let lessons: [Lesson]
}

struct CourseEntry: TimelineEntry {
  let date: Date
  var image: CGImage?
  var lessons: [Lesson] = []
  var day: Date?
}

struct CourseProvider: TimelineProvider {
  func placeholder(in context: Context) -> CourseEntry { CourseEntry(date: Date()) }

  func getSnapshot(in context: Context, completion: @escaping (CourseEntry) -> Void) {
    completion(context.isPreview ? placeholder(in: context) : currentEntry(context))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<CourseEntry>) -> Void) {
    let entry = currentEntry(context)
    var policy: TimelineReloadPolicy = .never
    if let day = entry.day, let first = entry.lessons.first {
      let calendar = Calendar.current
      let end = first.end.split(separator: ":").compactMap { Int($0) }
      if !calendar.isDateInToday(day) {
        policy = .after(calendar.startOfDay(for: day))
      } else if end.count == 2, let next = calendar.date(bySettingHour: end[0], minute: end[1], second: 0, of: day) {
        policy = .after(next)
      }
    }
    completion(Timeline(entries: [entry], policy: policy))
  }

  private func currentEntry(_ context: Context) -> CourseEntry {
    let now = Date()
    let snapshot = CourseSnapshot.archive.flatMap { try? Data(contentsOf: $0) }
      .flatMap { try? PropertyListDecoder().decode(Snapshot.self, from: $0) }
    if let snapshot, context.family == .systemSmall || context.family == .systemMedium {
      let calendar = Calendar.current
      let time = String(format: "%02d:%02d", calendar.component(.hour, from: now), calendar.component(.minute, from: now))
      for offset in 0...7 {
        guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
        let weekday = (calendar.component(.weekday, from: day) + 5) % 7 + 1
        let lessons = snapshot.lessons.filter { $0.day == weekday && (offset > 0 || $0.end > time) }
        if !lessons.isEmpty { return CourseEntry(date: now, lessons: lessons, day: day) }
      }
    }
    guard let data = snapshot?.png ?? CourseSnapshot.url.flatMap({ try? Data(contentsOf: $0) }),
          let source = CGImageSourceCreateWithData(data as CFData, nil) else { return CourseEntry(date: now) }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: 1200,
    ]
    return CourseEntry(date: now, image: CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary))
  }
}

struct Agenda: View {
  let entry: CourseEntry
  @Environment(\.widgetFamily) var family

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Image(systemName: "calendar")
        Text(entry.day ?? entry.date, format: .dateTime.weekday(.abbreviated).month().day())
        Spacer()
      }.foregroundStyle(.indigo).font(.caption.bold())
      if family == .systemSmall, let lesson = entry.lessons.first {
        Text(lesson.name).font(.headline).lineLimit(2)
        Text("\(lesson.start)–\(lesson.end)").font(.caption.monospacedDigit())
        if !lesson.room.isEmpty { Text(lesson.room).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
      } else {
        ForEach(entry.lessons.prefix(3), id: \.start) { lesson in
          HStack {
            Text(lesson.start).monospacedDigit().foregroundStyle(.secondary)
            Text(lesson.name).bold()
            Spacer()
            Text(lesson.room).foregroundStyle(.secondary)
          }.font(.subheadline).lineLimit(1)
        }
      }
    }.padding(14).privacySensitive()
  }
}

@main
struct CourseWidget: Widget {
  private var families: [WidgetFamily] {
    var result: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge]
    if #available(macOS 14, iOS 17, *) { result.append(.systemExtraLarge) }
    return result
  }

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: CourseSnapshot.kind, provider: CourseProvider()) { entry in
      let content = Group {
        if !entry.lessons.isEmpty {
          Agenda(entry: entry)
        } else if let image = entry.image {
          Image(image, scale: 1, label: Text("QAQ 課表"))
            .resizable().scaledToFit().privacySensitive()
        } else {
          Label("請在 QAQ 課表選單選擇「設為小工具課表」", systemImage: "calendar").padding()
        }
      }
      .widgetURL(URL(string: "qaq://course-table/view"))
      if #available(macOS 14, iOS 17, *) {
        content.containerBackground(.background, for: .widget)
      } else {
        content
      }
    }
    .configurationDisplayName("QAQ 課表")
    .supportedFamilies(families)
    .contentMarginsDisabled()
    .description("顯示在 QAQ 選取的課表。")
  }
}

import SwiftUI
import WidgetKit

private struct ScheduleEntry: TimelineEntry {
    let date: Date
    let snapshot: DesktopWidgetSnapshot?
}

private struct ScheduleProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScheduleEntry {
        let now = Calendar.current.date(bySettingHour: 9, minute: 20, second: 0, of: Date()) ?? Date()
        let courses = [
            DesktopWidgetSnapshot.Course(start: now.addingTimeInterval(-2_700), end: now.addingTimeInterval(-300),
                                         time: "08:35", subject: "历史", className: "八2班"),
            DesktopWidgetSnapshot.Course(start: now.addingTimeInterval(300), end: now.addingTimeInterval(2_700),
                                         time: "09:25", subject: "科学", className: "七1班")
        ]
        return ScheduleEntry(date: now, snapshot: .init(expires: now.addingTimeInterval(86_400), courses: courses))
    }

    func getSnapshot(in context: Context, completion: @escaping (ScheduleEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScheduleEntry>) -> Void) {
        let now = Date()
        let current = entry(at: now)
        guard let snapshot = current.snapshot else {
            completion(Timeline(entries: [current], policy: .after(now.addingTimeInterval(1_800))))
            return
        }
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let end = min(tomorrow, snapshot.expires)
        let changes = Set(snapshot.courses.flatMap { [$0.start, $0.end] })
            .filter { now < $0 && $0 < end }.sorted()
        let entries = [current] + changes.map { ScheduleEntry(date: $0, snapshot: snapshot) }
            + [ScheduleEntry(date: end, snapshot: end < snapshot.expires ? snapshot : nil)]
        completion(Timeline(entries: entries, policy: .after(end)))
    }

    private func entry(at date: Date) -> ScheduleEntry {
        guard let url = DesktopWidgetSnapshot.fileURL,
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(DesktopWidgetSnapshot.self, from: data),
              date < snapshot.expires else { return ScheduleEntry(date: date, snapshot: nil) }
        return ScheduleEntry(date: date, snapshot: snapshot)
    }
}

private struct ScheduleWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ScheduleEntry

    var body: some View {
        let today = entry.snapshot?.today(at: entry.date) ?? []
        let featured = entry.snapshot?.featured(at: entry.date)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("上课提醒", systemImage: "clock")
                    .font(.caption.weight(.semibold))
                    .widgetAccentable()
                Spacer()
                Text(entry.date, format: .dateTime.month(.twoDigits).day(.twoDigits))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if family == .systemMedium && entry.snapshot != nil {
                HStack(alignment: .top, spacing: 12) {
                    summary(featured)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("今日 · \(today.count) 节").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        if today.isEmpty {
                            Text("今天没有课").font(.footnote).foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(visibleCourses(today).enumerated()), id: \.offset) { _, course in
                                courseRow(course)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                summary(featured).frame(maxHeight: .infinity, alignment: .center)
                if entry.snapshot != nil {
                    Text("今日 · \(today.count) 节").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(DesktopWidgetSnapshot.openURL)
    }

    @ViewBuilder
    private func summary(_ course: DesktopWidgetSnapshot.Course?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let course {
                let ongoing = course.start <= entry.date && entry.date < course.end
                let sameDay = Calendar.current.isDate(course.start, inSameDayAs: entry.date)
                Text(ongoing ? "正在上课" : sameDay ? "下一节" : "下一节 · \(course.start.formatted(.dateTime.weekday(.wide)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(course.time)
                    .font(.system(size: family == .systemSmall ? 28 : 26, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .widgetAccentable()
                Text(course.subject).font(.headline).lineLimit(1)
                Text(course.className).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Text(entry.snapshot == nil ? "打开上课提醒" : "近期没有课程")
                    .font(.headline)
                if entry.snapshot == nil {
                    Text("同步个人课表").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func courseRow(_ course: DesktopWidgetSnapshot.Course) -> some View {
        let completed = course.end <= entry.date
        return HStack(spacing: 5) {
            Text(course.time).monospacedDigit()
            Text(course.subject).fontWeight(completed ? .regular : .medium)
            Spacer(minLength: 0)
            Text(course.className).foregroundStyle(.secondary)
            Image(systemName: "checkmark")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .opacity(completed ? 1 : 0)
                .accessibilityHidden(true)
        }
        .font(.caption)
        .lineLimit(1)
        .foregroundStyle(completed ? Color.secondary : Color.primary)
        .accessibilityElement(children: .combine)
        .accessibilityValue(completed ? "已结束" : "")
    }

    private func visibleCourses(_ courses: [DesktopWidgetSnapshot.Course]) -> ArraySlice<DesktopWidgetSnapshot.Course> {
        let firstUnfinished = courses.firstIndex { $0.end > entry.date } ?? courses.endIndex
        let start = min(max(0, firstUnfinished - 1), max(0, courses.count - 4))
        return courses.dropFirst(start).prefix(4)
    }
}

@main
struct ClassReminderWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DesktopWidgetSnapshot.kind, provider: ScheduleProvider()) {
            ScheduleWidgetView(entry: $0)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("上课提醒")
        .description("在桌面查看个人课表、正在上的课和下一节。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

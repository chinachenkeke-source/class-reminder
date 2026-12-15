import Foundation

struct DesktopWidgetSnapshot: Codable {
    static let kind = "com.mac.classreminder.schedule"
    static let openURL = URL(string: "classreminder://schedule")!

    struct Course: Codable, Equatable {
        let start: Date
        let end: Date
        let time: String
        let subject: String
        let className: String
    }

    let expires: Date
    let courses: [Course]

    static var fileURL: URL? {
        // Use the user's actual home, including when WidgetKit supplies a sandboxed home.
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: home), isDirectory: true)
            .appendingPathComponent("Library/Application Support/ClassReminderWidget", isDirectory: true)
            .appendingPathComponent("schedule.json")
    }

    func today(at date: Date, calendar: Calendar = .current) -> [Course] {
        courses.filter { calendar.isDate($0.start, inSameDayAs: date) }
    }

    func featured(at date: Date) -> Course? {
        courses.first { $0.start <= date && date < $0.end }
            ?? courses.first { $0.start > date }
    }
}

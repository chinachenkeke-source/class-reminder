import AppKit
import UniformTypeIdentifiers

final class SchoolWeekText: FlippedView {
    var lines: [(String, NSFont, NSColor)] = []
    var classNamesByLine: [Int: [String]] = [:]

    private func laidOutLines() -> [(String, NSFont, NSColor, NSRect)] {
        let originalSizes = lines.map { ($0.0 as NSString).size(withAttributes: [.font: $0.1]) }
        let naturalHeight = originalSizes.reduce(CGFloat(0)) { $0 + $1.height } + CGFloat(max(0, lines.count - 1)) * 3
        let scale = min(1, (bounds.height - 2) / max(1, naturalHeight), (bounds.width - 2) / max(1, originalSizes.map(\.width).max() ?? 1))
        let fitted = lines.map { ($0.0, NSFont(descriptor: $0.1.fontDescriptor, size: $0.1.pointSize * scale) ?? $0.1, $0.2) }
        let sizes = fitted.map { ($0.0 as NSString).size(withAttributes: [.font: $0.1]) }
        let gap: CGFloat = 3 * scale
        let height = sizes.reduce(CGFloat(0)) { $0 + $1.height } + CGFloat(max(0, lines.count - 1)) * gap
        var y = (bounds.height - height) / 2
        return fitted.enumerated().map { index, line in
            let size = sizes[index]
            let frame = NSRect(x: (bounds.width - size.width) / 2, y: y, width: size.width, height: size.height)
            y += size.height + gap
            return (line.0, line.1, line.2, frame)
        }
    }

    func classTargets() -> [(name: String, frame: NSRect)] {
        laidOutLines().enumerated().flatMap { index, line -> [(String, NSRect)] in
            guard let names = classNamesByLine[index] else { return [] }
            let attributes: [NSAttributedString.Key: Any] = [.font: line.1]
            var prefix = ""
            return names.map { name in
                let start = (prefix as NSString).size(withAttributes: attributes).width
                prefix += name
                let end = (prefix as NSString).size(withAttributes: attributes).width
                prefix += "、"
                return (name, NSRect(x: line.3.minX + start, y: line.3.minY,
                                     width: end - start, height: line.3.height).insetBy(dx: -2, dy: -1))
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        for (value, font, color, frame) in laidOutLines() {
            (value as NSString).draw(in: frame, withAttributes: [.font: font, .foregroundColor: color])
        }
    }
}

final class SchoolTeacherWeekCell: FlippedView {
    static let focusAccent = dyn(NSColor(srgbRed: 0.24, green: 0.36, blue: 0.78, alpha: 1),
                                 NSColor(srgbRed: 0.57, green: 0.67, blue: 1, alpha: 1))
    static let focusFill = dyn(NSColor(srgbRed: 0.76, green: 0.82, blue: 1, alpha: 1),
                               NSColor(srgbRed: 0.24, green: 0.33, blue: 0.57, alpha: 1))
    static let focusInk = dyn(NSColor(srgbRed: 0.12, green: 0.21, blue: 0.47, alpha: 1),
                              NSColor(srgbRed: 0.91, green: 0.94, blue: 1, alpha: 1))
    private var classNames: Set<String> = []
    private var lessonText: SchoolWeekText?
    private let muted = FlippedView()
    private let focused = FlippedView()
    var onSelectClass: ((String) -> Void)?

    func configure(with text: SchoolWeekText, classNames: [String], current: Bool) {
        self.classNames = Set(classNames)
        lessonText = text
        addSubview(text)

        muted.frame = bounds
        muted.wantsLayer = true
        muted.layer?.cornerRadius = 4
        muted.layer?.backgroundColor = dyn(NSColor(white: 0.94, alpha: 1), NSColor(white: 0.20, alpha: 1)).cgColor
        muted.layer?.borderColor = dyn(NSColor(white: 0.83, alpha: 1), NSColor(white: 0.31, alpha: 1)).cgColor
        muted.layer?.borderWidth = 0.8
        let mutedText = SchoolWeekText(frame: text.frame)
        let ink = dyn(NSColor(white: 0.42, alpha: 1), NSColor(white: 0.62, alpha: 1))
        mutedText.lines = text.lines.map { ($0.0, $0.1, ink) }
        muted.addSubview(mutedText)
        muted.alphaValue = 0
        addSubview(muted)

        focused.frame = bounds
        focused.wantsLayer = true
        focused.layer?.cornerRadius = 4
        focused.layer?.masksToBounds = true
        focused.layer?.borderColor = Self.focusAccent.cgColor
        focused.layer?.borderWidth = 1
        let rail = CALayer()
        rail.frame = CGRect(x: 0, y: 0, width: 3, height: bounds.height)
        rail.backgroundColor = Self.focusAccent.cgColor
        focused.layer?.addSublayer(rail)
        if !current {
            focused.layer?.backgroundColor = Self.focusFill.cgColor
            let focusText = SchoolWeekText(frame: text.frame)
            focusText.lines = text.lines.map { ($0.0, $0.1, Self.focusInk) }
            focused.addSubview(focusText)
        }
        focused.alphaValue = 0
        addSubview(focused)
    }

    func showFocus(_ selectedClass: String?, animated: Bool) {
        let selected = selectedClass.map(classNames.contains) ?? false
        let mutedAlpha: CGFloat = selectedClass != nil && !selected ? 1 : 0
        let focusAlpha: CGFloat = selected ? 1 : 0
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.36
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                muted.animator().alphaValue = mutedAlpha
                focused.animator().alphaValue = focusAlpha
            }
        } else {
            muted.alphaValue = mutedAlpha
            focused.alphaValue = focusAlpha
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func resetCursorRects() {
        if classNames.count == 1 {
            addCursorRect(bounds, cursor: .pointingHand)
        } else if let text = lessonText {
            for target in text.classTargets() {
                addCursorRect(convert(target.frame, from: text), cursor: .pointingHand)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if classNames.count == 1, let name = classNames.first {
            onSelectClass?(name)
        } else if let text = lessonText {
            let point = text.convert(event.locationInWindow, from: nil)
            if let target = text.classTargets().first(where: { $0.frame.contains(point) }) {
                onSelectClass?(target.name)
            }
        }
    }
}

private enum TeacherWeekColors {
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> NSColor {
        func rgb(_ value: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                    green: CGFloat((value >> 8) & 255) / 255,
                    blue: CGFloat(value & 255) / 255, alpha: 1)
        }
        return dyn(rgb(light), rgb(dark))
    }

    static func background(for lesson: SchoolLesson, classes: [String]) -> NSColor {
        if lesson.period.contains("晚自习") || lesson.period.contains("晚修") ||
            lesson.subject.contains("晚自习") || lesson.subject.contains("晚修") {
            return adaptive(0xD8DDE8, 0x343E51)
        }
        if lesson.isReadingOrStudy { return adaptive(0xD6EBE0, 0x274239) }
        if lesson.period.contains("培优") || lesson.subject.contains("培优") {
            return adaptive(0xF0DDC8, 0x4B382A)
        }
        if lesson.subject == "科学" { return adaptive(0xBFE4DF, 0x254943) }
        switch SchoolIO.className(lesson.klass) {
        case "七1班": return adaptive(0xD4E9EF, 0x27424A)
        case "八1班": return adaptive(0xE7EACB, 0x3E442C)
        case "八2班": return adaptive(0xE4E0F4, 0x38334D)
        case "九1班": return adaptive(0xCBDFF7, 0x29415C)
        case "九2班": return adaptive(0xDCE7EC, 0x31434B)
        case "九3班": return adaptive(0xEAE3D6, 0x433B32)
        default:
            let index = classes.sorted().firstIndex(of: lesson.klass) ?? 0
            let hue = (CGFloat(index) * 0.618 + 0.12).truncatingRemainder(dividingBy: 1)
            return dyn(NSColor(calibratedHue: hue, saturation: 0.16, brightness: 0.95, alpha: 1),
                       NSColor(calibratedHue: hue, saturation: 0.31, brightness: 0.30, alpha: 1))
        }
    }
}

final class SchoolRegularCorner: FlippedView {
    var selected = false
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let ribbon = NSBezierPath()
        ribbon.move(to: NSPoint(x: 0, y: 8))
        ribbon.line(to: NSPoint(x: 8, y: 0))
        ribbon.line(to: NSPoint(x: 16, y: 0))
        ribbon.line(to: NSPoint(x: 0, y: 16))
        ribbon.close()
        Palette.regular.setFill()
        ribbon.fill()
        if selected {
            NSColor.white.withAlphaComponent(0.85).setStroke()
            ribbon.lineWidth = 0.7
            ribbon.stroke()
        }
    }
}

// 查询数据与个人提醒数据完全独立。
struct SchoolLesson: Codable {
    var klass: String
    var weekday: Int
    var period: String
    var start: String
    var end: String
    var subject: String
    var teacher: String
    var weeks: String?
    var otherTime: Bool?
    var isBreak: Bool { otherTime == true || ["大课间", "午休", "晚餐"].contains(period) }
    var isReadingOrStudy: Bool {
        ["早读", "晚读", "晚自习", "晚修"].contains { period.contains($0) || subject.contains($0) }
    }
    var weekCourseColor: NSColor {
        return isReadingOrStudy ? dyn(NSColor(srgbRed: 0.19, green: 0.43, blue: 0.38, alpha: 1), NSColor(srgbRed: 0.53, green: 0.77, blue: 0.68, alpha: 1)) : Palette.accent
    }
    func weekBackground(occupied: Bool, today: Bool = false, current: Bool = false) -> NSColor {
        func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        if current { return color(1, 0.97, 0.85) }
        if today {
            if isReadingOrStudy {
                return occupied ? dyn(color(0.71, 0.86, 0.79), color(0.20, 0.34, 0.29))
                    : dyn(color(0.88, 0.94, 0.90), color(0.16, 0.25, 0.22))
            }
            return occupied ? dyn(color(0.70, 0.82, 0.97), color(0.20, 0.31, 0.47))
                : dyn(color(0.88, 0.92, 0.98), color(0.16, 0.22, 0.32))
        }
        if isReadingOrStudy {
            return occupied ? dyn(color(0.82, 0.90, 0.86), color(0.17, 0.27, 0.24))
                : dyn(color(0.94, 0.97, 0.95), color(0.13, 0.19, 0.17))
        }
        return occupied ? dyn(color(0.80, 0.87, 0.96), color(0.17, 0.25, 0.37))
            : dyn(color(0.96, 0.97, 0.99), color(0.13, 0.17, 0.23))
    }
}

struct SchoolTimetable: Codable {
    var effectiveFrom: String
    var classes: [String]
    var lessons: [SchoolLesson]
    var weekAnchor: String?
    var semesterWeeks: Int?
    var anchorIsOdd: Bool?
    var teacherName: String?
    var startDate: String?
    var endDate: String?
    var subjectMarks: [String: String]?
    var otherTimes: [SchoolOtherTime]?
}

final class SchoolStore {
    let url = supportDir.appendingPathComponent("school-timetable.json")
    var data: SchoolTimetable?
    var selectedClass = UserDefaults.standard.string(forKey: "schoolSelectedClass") ?? "七1班"

    func load() {
        let source = fm.fileExists(atPath: url.path) ? url : Bundle.main.url(forResource: "school-timetable", withExtension: "json")
        if let source, let bytes = try? Data(contentsOf: source),
           let decoded = try? JSONDecoder().decode(SchoolTimetable.self, from: bytes) {
            data = decoded
            if !decoded.classes.contains(selectedClass) { selectedClass = decoded.classes.first ?? "" }
        }
    }

    static func encode(_ data: SchoolTimetable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(data)
    }

    func save(_ value: SchoolTimetable) throws {
        try fm.createDirectory(at: supportDir, withIntermediateDirectories: true)
        try Self.encode(value).write(to: url, options: .atomic)
        load()
    }
}

enum SchoolIO {
    static func includesClass(_ group: String, _ klass: String) -> Bool {
        let target = className(klass).replacingOccurrences(of: "班", with: "")
        return group.replacingOccurrences(of: "／", with: "/").split(separator: "/").contains {
            className(String($0)).replacingOccurrences(of: "班", with: "") == target
        }
    }
    static let subjects = ["信息技术", "道德与法治", "政治", "道法", "历史", "生物", "地理", "语文", "数学", "英语", "物理", "化学", "体育", "音乐", "美术", "班会", "劳动", "体健"]

    static func className(_ text: String) -> String {
        text.replacingOccurrences(of: "年级", with: "").filter { !$0.isWhitespace }
    }

    static func course(_ text: String) -> (String, String) {
        let clean = text.replacingOccurrences(of: "（单周）", with: "")
            .replacingOccurrences(of: "（双周）", with: "").filter { !$0.isWhitespace }
        // 原表同时有「科目+教师」和「教师+科目」，部分单元格没有换行。
        if let re = try? NSRegularExpression(pattern: "^(?:" + subjects.joined(separator: "|") + ")(?:/(?:" + subjects.joined(separator: "|") + "))*"),
           let match = re.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)) {
            let subject = (clean as NSString).substring(with: match.range)
            return (subject, String(clean.dropFirst(subject.count)))
        }
        if let subject = subjects.first(where: { clean.hasSuffix($0) }) {
            return (subject, String(clean.dropLast(subject.count)))
        }
        return (clean, "")
    }

    static func parse(_ url: URL) throws -> SchoolTimetable {
        let rows = try TimetableIO.xlsxRows(url: url, sheetName: "班级总课表")
        let reading = try TimetableIO.xlsxRows(url: url, sheetName: "早晚读")
        func cell(_ rows: [[String]], _ r: Int, _ c: Int) -> String {
            guard r < rows.count, c < rows[r].count else { return "" }
            return rows[r][c].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard rows.count >= 4 else { throw CSVError(msg: "班级总课表没有课程数据") }
        let title = cell(rows, 0, 0)
        let re = try NSRegularExpression(pattern: "(20[0-9]{2})年.*?([0-9]{1,2})[.月]([0-9]{1,2})")
        guard let m = re.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
              let year = Int((title as NSString).substring(with: m.range(at: 1))),
              let month = Int((title as NSString).substring(with: m.range(at: 2))),
              let day = Int((title as NSString).substring(with: m.range(at: 3))),
              (1...12).contains(month), (1...31).contains(day) else {
            throw CSVError(msg: "总课表标题需要包含生效日期，例如：2026年秋季学期班级总课表11.25")
        }
        var result = SchoolTimetable(effectiveFrom: String(format: "%04d-%02d-%02d", year, month, day), classes: [], lessons: [])
        let timeRE = try NSRegularExpression(pattern: "([0-9]+)\\s+([0-9]{1,2}:[0-9]{2})[-–]([0-9]{1,2}:[0-9]{2})")
        for r in 3..<rows.count {
            let klass = className(cell(rows, r, 0))
            guard klass.hasSuffix("班"), !klass.isEmpty else { continue }
            result.classes.append(klass)
            var weekday = 0
            for c in 1..<max(rows[1].count, rows[2].count) {
                if let d = TimetableIO.weekday(cell(rows, 1, c)) { weekday = d }
                let header = cell(rows, 2, c)
                let text = cell(rows, r, c)
                guard weekday > 0, !text.isEmpty,
                      let t = timeRE.firstMatch(in: header, range: NSRange(header.startIndex..., in: header)) else { continue }
                func part(_ n: Int) -> String { (header as NSString).substring(with: t.range(at: n)) }
                guard let start = TimetableIO.time(part(2)), let end = TimetableIO.time(part(3)), start < end else {
                    throw CSVError(msg: "\(klass)的第\(part(1))节时间无效")
                }
                let (subject, teacher) = course(text)
                result.lessons.append(SchoolLesson(klass: klass, weekday: weekday, period: "第\(part(1))节", start: start, end: end, subject: subject, teacher: teacher, weeks: nil))
            }
        }
        // 早晚读：按标题识别区块；合并单元格里的残留文本不作为另一次课程。
        var kind = ""
        for r in 0..<reading.count {
            let first = cell(reading, r, 0)
            if first.contains("早读安排") { kind = "早读"; continue }
            if first.contains("晚读安排") { kind = "晚读"; continue }
            let klass = className(first)
            guard result.classes.contains(klass), !kind.isEmpty else { continue }
            let evening = kind == "晚读"
            for d in 1...(evening ? 4 : 5) {
                let col = 1 + (d - 1) * 2
                let split = (!evening && d == 5) || (evening && d == 1 && !klass.hasPrefix("八"))
                let columns = split ? [col, evening ? col + 1 : 11] : [col]
                for (index, c) in columns.enumerated() {
                    let text = cell(reading, r, c)
                    guard !text.isEmpty else { throw CSVError(msg: "\(klass)周\(d)的\(kind)安排为空") }
                    let (subject, teacher) = course(text)
                    let start = evening ? "18:40" : (d == 1 ? "08:10" : "07:30")
                    let end = evening ? "19:00" : (d == 1 ? "08:30" : "07:50")
                    result.lessons.append(SchoolLesson(klass: klass, weekday: d, period: kind, start: start, end: end, subject: subject, teacher: teacher, weeks: split ? (index == 0 ? "odd" : "even") : nil))
                }
            }
        }
        guard !result.classes.isEmpty, !result.lessons.isEmpty,
              Set(result.classes).count == result.classes.count else { throw CSVError(msg: "没有识别出有效班级课表，或存在重复班级") }
        for klass in result.classes {
            guard result.lessons.contains(where: { $0.klass == klass && $0.period == "早读" }),
                  result.lessons.contains(where: { $0.klass == klass && $0.period == "晚读" }) else {
                throw CSVError(msg: "\(klass)缺少早读或晚读安排")
            }
        }
        return result
    }
}

extension AppDelegate {
    func mySchoolLessons(on date: Date) -> [Lesson] {
        guard !isSkipped(date) else { return [] }
        if let teacher = schoolStore.data?.teacherName, !teacher.isEmpty {
            return schoolItems(on: date).filter { schoolTeacherTokens($0.teacher).contains(teacher) }.map { item in
                let subject = schoolSubject(item, for: teacher)
                let mark = schoolStore.data?.subjectMarks?[managedSchoolMarkKey(item, subject: subject)]
                return Lesson(weekday: item.weekday, period: TimetableIO.period(item.period) ?? 0, start: item.start,
                              end: item.end, klass: item.klass, subject: subject, weeks: item.weeks,
                              calendarMark: mark ?? (item.isReadingOrStudy ? "blue" : "red"))
            }
        }
        guard inSemester(date) else { return [] }
        return lessons(on: date).filter { SchoolIO.includesClass($0.klass, schoolStore.selectedClass) }
    }
    func schoolDayMarkers(on date: Date) -> (regular: Int, reading: Int) {
        var regular = 0, reading = 0
        for lesson in mySchoolLessons(on: date) {
            if lesson.calendarMark == "none" { continue }
            if lesson.calendarMark == "red" { regular += 1; continue }
            if lesson.calendarMark == "blue" { reading += 1; continue }
            if lesson.period == 0 || lesson.subject.contains("早读") || lesson.subject.contains("晚读") {
                reading += 1
            } else if lesson.period > 0 && !lesson.subject.contains("晚自习") && !lesson.subject.contains("晚修") {
                // 培优按正课标识，不沿用个人日历的课型配色规则。
                regular += 1
            }
        }
        return (regular, reading)
    }
    func isSchoolLessonCurrent(_ lesson: SchoolLesson, on date: Date, now: Date = Date()) -> Bool {
        guard Calendar.current.isDate(date, inSameDayAs: now),
              let start = minutes(lesson.start), let end = minutes(lesson.end) else { return false }
        let clock = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minute = (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
        return minute >= start && minute < end
    }

    func currentSchoolLesson(now: Date = Date()) -> SchoolLesson? {
        schoolItems(on: schoolDate).first { isSchoolLessonCurrent($0, on: schoolDate, now: now) }
    }

    func schoolBreaks(on date: Date) -> [SchoolLesson] {
        let items = schoolItems(on: date)
        guard !items.isEmpty else { return [] }
        if let configured = schoolStore.data?.otherTimes {
            return configured.map { rest in
                SchoolLesson(klass: schoolStore.selectedClass, weekday: weekdayNumber(date), period: rest.name,
                             start: rest.start, end: rest.end, subject: rest.name, teacher: "", weeks: nil, otherTime: true)
            }
        }
        let morningEnd = items.first { $0.start > "10:05" && $0.start < "10:30" }?.start ?? "10:30"
        return [("大课间", "10:05", morningEnd), ("午休", "12:05", "14:30"), ("晚餐", "17:45", "18:40")].map {
            SchoolLesson(klass: schoolStore.selectedClass, weekday: weekdayNumber(date), period: $0.0,
                         start: $0.1, end: $0.2, subject: $0.0, teacher: "", weeks: nil)
        }
    }

    func currentSchoolBreak(now: Date = Date()) -> SchoolLesson? {
        guard currentSchoolLesson(now: now) == nil else { return nil }
        return schoolBreaks(on: schoolDate).first { isSchoolLessonCurrent($0, on: schoolDate, now: now) }
    }

    func schoolTimeline(on date: Date) -> [SchoolLesson] {
        let items = schoolItems(on: date)
        let breaks = schoolBreaks(on: date).filter { rest in
            if rest.otherTime == true { return true }
            let following = rest.period == "大课间" ? "第4节" : (rest.period == "午休" ? "第6节" : "晚读")
            return items.contains { $0.period == following }
        }
        return (items + breaks).sorted { $0.start < $1.start }
    }

    func schoolCurrentKey(now: Date = Date()) -> String {
        let lesson = viewMode == .school
            ? schoolWeekItems(on: now).first { isSchoolLessonCurrent($0, on: now, now: now) }
            : currentSchoolLesson(now: now) ?? currentSchoolBreak(now: now)
        return "\(dateKey(now))#\(lesson?.period ?? "")#\(lesson?.start ?? "")"
    }

    func isMySchoolLesson(_ lesson: SchoolLesson, on date: Date) -> Bool {
        if let teacher = schoolStore.data?.teacherName, !teacher.isEmpty {
            return schoolTeacherTokens(lesson.teacher).contains(teacher)
        }
        guard inSemester(date), !isSkipped(date) else { return false }
        let klass = SchoolIO.className(lesson.klass)
        return lessons(on: date).contains { personal in
            guard SchoolIO.includesClass(personal.klass, klass),
                  personal.start == lesson.start, personal.end == lesson.end else { return false }
            if lesson.subject == "培优", personal.subject.hasSuffix("培优") { return true }
            var subject = personal.subject
            for suffix in ["早读", "晚读", "培优"] where subject.hasSuffix(suffix) {
                subject = String(subject.dropLast(suffix.count))
            }
            return lesson.subject.split(separator: "/").contains {
                let schoolSubject = String($0)
                return (schoolSubject.hasSuffix("培优") ? String(schoolSubject.dropLast(2)) : schoolSubject) == subject
            }
        }
    }

    func inSchoolSemester(_ date: Date) -> Bool {
        let cal = Calendar.current
        let start = schoolStore.data?.weekAnchor.flatMap(parseDate) ?? semesterStart
        let length = schoolStore.data?.semesterWeeks ?? semesterWeeks
        let end = cal.date(byAdding: .day, value: max(1, min(52, length)) * 7, to: start) ?? start
        let day = cal.startOfDay(for: date)
        let first = schoolStore.data?.startDate.flatMap(parseDate) ?? start
        let afterLast = schoolStore.data?.endDate.flatMap(parseDate).flatMap { cal.date(byAdding: .day, value: 1, to: $0) } ?? end
        return day >= first && day < afterLast
    }

    func schoolIsOddWeek(_ date: Date) -> Bool {
        let index = weekIndex(date, anchor: schoolStore.data?.weekAnchor)
        let odd = (index + UserDefaults.standard.integer(forKey: offsetKey)) % 2 == 1
        return (schoolStore.data?.anchorIsOdd ?? table.anchorIsOdd ?? true) ? odd : !odd
    }

    func schoolWeekLabel(_ date: Date) -> String {
        "第\(weekIndex(date, anchor: schoolStore.data?.weekAnchor))周·\(schoolIsOddWeek(date) ? "单周" : "双周")"
    }

    func schoolItems(on date: Date, klass: String? = nil) -> [SchoolLesson] {
        guard let data = schoolStore.data, inSchoolSemester(date) else { return [] }
        let odd = schoolIsOddWeek(date)
        let items = data.lessons.filter {
            $0.klass == (klass ?? schoolStore.selectedClass) && $0.weekday == weekdayNumber(date)
                && ($0.weeks == nil || $0.weeks == "all" || ($0.weeks == "odd") == odd)
        }.map { lesson in
            var resolved = lesson
            // 这两处已由个人课表确认：历史单周、政治双周。
            // 保留原始总表，导入同结构课表后仍按这一已确认安排查询。
            let sharedPeriod = (lesson.klass == "七1班" && lesson.weekday == 4 && lesson.period == "第1节")
                || (lesson.klass == "八2班" && lesson.weekday == 5 && lesson.period == "第2节")
            if sharedPeriod && lesson.subject == "政治/历史" && lesson.teacher == "肖婷、陈可" {
                resolved.subject = odd ? "历史" : "政治"
                resolved.teacher = odd ? "陈可" : "肖婷"
            }
            return resolved
        }
        return items.sorted { $0.start < $1.start }
    }

    func schoolEmptyText() -> String {
        guard schoolStore.data != nil else { return "请先导入各班课表" }
        if !inSchoolSemester(schoolDate) { return "这一天不在已设置的学期内" }
        return "当天未安排课程"
    }

    func schoolShiftDay(_ offset: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: offset, to: schoolDate) {
            schoolDate = date; refreshPopover()
        }
    }

    func schoolToday() {
        schoolDate = Calendar.current.startOfDay(for: Date())
        schoolMonth = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: schoolDate))!
        refreshPopover()
    }

    @objc func selectSchoolClass(_ sender: NSPopUpButton) {
        guard let klass = sender.titleOfSelectedItem else { return }
        schoolStore.selectedClass = klass
        schoolWeeklyTeacher = ""
        UserDefaults.standard.set(klass, forKey: "schoolSelectedClass")
        refreshPopover()
    }

    func schoolTeacherTokens(_ value: String) -> [String] {
        value.components(separatedBy: CharacterSet(charactersIn: "、，,／/;；")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var schoolTeachers: [String] {
        Array(Set((schoolStore.data?.lessons ?? []).flatMap { schoolTeacherTokens($0.teacher) })).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func isMySchoolWeekLesson(_ lesson: SchoolLesson, on date: Date) -> Bool {
        let teacher = schoolStore.data?.teacherName ?? schoolUserTeacher
        if teacher.isEmpty { return isMySchoolLesson(lesson, on: date) }
        return schoolTeacherTokens(lesson.teacher).contains(teacher)
    }

    func schoolWeekItems(on date: Date, all: Bool = false) -> [SchoolLesson] {
        guard all || !schoolWeeklyTeacher.isEmpty else { return schoolItems(on: date) }
        let lessons = (schoolStore.data?.classes ?? []).flatMap { schoolItems(on: date, klass: $0) }
        if all { return lessons }
        var result = lessons.filter { schoolTeacherTokens($0.teacher).contains(schoolWeeklyTeacher) }.map { lesson in
            var result = lesson
            result.subject = schoolSubject(lesson, for: schoolWeeklyTeacher)
            return result
        }
        // 个人课表属于陈可；学校总表未包含个人晚自习值班。
        if schoolWeeklyTeacher == "陈可" {
            for personal in lessonsOn(date: date) where personal.subject.contains("晚自习") || personal.subject.contains("晚修") {
                for klass in schoolStore.data?.classes ?? [] where SchoolIO.includesClass(personal.klass, klass) {
                    if !result.contains(where: { $0.klass == klass && $0.start == personal.start && $0.end == personal.end && $0.subject == personal.subject }) {
                        result.append(SchoolLesson(klass: klass, weekday: weekdayNumber(date), period: "第\(personal.period)节", start: personal.start, end: personal.end, subject: personal.subject, teacher: "陈可", weeks: personal.weeks))
                    }
                }
            }
        }
        return result.sorted { $0.start < $1.start }
    }

    func schoolWeekGroups(_ lessons: [SchoolLesson]) -> [[SchoolLesson]] {
        var groups: [[SchoolLesson]] = []
        for lesson in lessons {
            if let index = groups.firstIndex(where: { $0.first?.subject == lesson.subject && $0.first?.start == lesson.start && $0.first?.end == lesson.end }) {
                if !groups[index].contains(where: { $0.klass == lesson.klass }) { groups[index].append(lesson) }
            } else { groups.append([lesson]) }
        }
        return groups
    }

    @objc func selectSchoolWeeklyTeacher(_ sender: NSPopUpButton) {
        schoolWeeklyTeacher = sender.indexOfSelectedItem == 0 ? "" : sender.titleOfSelectedItem ?? ""
        refreshPopover()
    }

    func importSchool() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "xlsx") ?? .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "选择手机版导出的班级课表，或学校原始总课表"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard var data = try ManagedTimetableIO.read(url, school: true, fallback: table, name: url.lastPathComponent).school else {
                throw CSVError(msg: "文件中没有班级课表。")
            }
            data.teacherName = schoolStore.data?.teacherName
            data.subjectMarks = schoolStore.data?.subjectMarks
            data.otherTimes = schoolStore.data?.otherTimes
            try schoolStore.save(data)
            refreshPopover()
            alertOK("各班课表已更新", "\(data.classes.count) 个班，\(data.effectiveFrom) 起生效。")
        } catch { alertOK("导入失败", error.localizedDescription) }
    }
}

extension ScheduleView {
    static var schoolWeekHeight: CGFloat { min(1000, (NSScreen.main?.visibleFrame.height ?? 1056) - 56) }

    func buildSchool() {
        guard let owner else { return }
        schoolTimeKey = owner.schoolCurrentKey(now: displayNow)
        let calendar = owner.viewMode == .schoolCalendar
        var y: CGFloat = 20
        menuChip("我的课表", symbol: nil, rect: NSRect(x: 20, y: y, width: 176, height: 30)) {
            [weak owner] in owner?.viewMode = .schedule; owner?.refreshPopover()
        }
        menuChip("班级课表", symbol: nil, rect: NSRect(x: 204, y: y, width: 176, height: 30), primary: true) {}
        y += 42
        label(self, "班级", .systemFont(ofSize: 13, weight: .medium), .secondaryLabelColor,
              NSRect(x: calendar ? 20 : 420, y: y + 6, width: calendar ? 60 : 80, height: 20), align: calendar ? .left : .right)
        let chooser = NSPopUpButton(frame: NSRect(x: calendar ? 120 : 510, y: y, width: 160, height: 30))
        chooser.addItems(withTitles: owner.schoolStore.data?.classes ?? [])
        chooser.selectItem(withTitle: owner.schoolStore.selectedClass)
        chooser.target = owner
        chooser.action = #selector(AppDelegate.selectSchoolClass(_:))
        chooser.font = .systemFont(ofSize: 15, weight: .semibold)
        chooser.alignment = .center
        chooser.isBordered = false
        chooser.wantsLayer = true
        chooser.layer?.cornerRadius = 15
        chooser.layer?.backgroundColor = dyn(NSColor.white.withAlphaComponent(0.55), NSColor.white.withAlphaComponent(0.12)).cgColor
        chooser.isEnabled = chooser.numberOfItems > 0
        addSubview(chooser)
        if !calendar {
            menuChip("日历", symbol: nil, rect: NSRect(x: 710, y: y, width: 70, height: 30)) { [weak owner] in
                guard let owner else { return }
                owner.viewMode = .schoolCalendar
                owner.schoolMonth = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: owner.schoolDate))!
                owner.refreshPopover()
            }
            label(self, "教师", .systemFont(ofSize: 13, weight: .medium), .secondaryLabelColor,
                  NSRect(x: 20, y: y + 6, width: 90, height: 20), align: .right)
            let teacher = NSPopUpButton(frame: NSRect(x: 120, y: y, width: 160, height: 30))
            teacher.addItems(withTitles: ["请选择教师"] + owner.schoolTeachers)
            teacher.selectItem(withTitle: owner.schoolWeeklyTeacher.isEmpty ? "请选择教师" : owner.schoolWeeklyTeacher)
            teacher.target = owner; teacher.action = #selector(AppDelegate.selectSchoolWeeklyTeacher(_:))
            teacher.font = .systemFont(ofSize: 15, weight: .semibold); teacher.alignment = .center
            teacher.isBordered = false; teacher.wantsLayer = true; teacher.layer?.cornerRadius = 15
            teacher.layer?.backgroundColor = dyn(NSColor.white.withAlphaComponent(0.55), NSColor.white.withAlphaComponent(0.12)).cgColor
            addSubview(teacher)
        }
        y += 42
        if calendar {
            y = schoolCalendarGrid(y, owner)
            buildSchoolCalendarDetails(y, owner)
            return
        }
        buildSchoolWeek(y, owner)
    }

    private func buildSchoolWeek(_ top: CGFloat, _ owner: AppDelegate) {
        let height = Self.schoolWeekHeight
        let cal = Calendar.current
        let monday = cal.date(byAdding: .day, value: 1 - weekdayNumber(owner.schoolDate), to: cal.startOfDay(for: owner.schoolDate))!
        let dates = (0..<7).map { cal.date(byAdding: .day, value: $0, to: monday)! }
        let teacherMode = !owner.schoolWeeklyTeacher.isEmpty
        let userTeacher = owner.schoolStore.data?.teacherName ?? owner.schoolUserTeacher
        let useTeacherColors = teacherMode && owner.schoolWeeklyTeacher == userTeacher
        let schoolClasses = owner.schoolStore.data?.classes ?? []
        let days = dates.map { owner.schoolWeekItems(on: $0) }
        let rowDays = teacherMode ? dates.map { owner.schoolWeekItems(on: $0, all: true) } : days
        var rows: [SchoolLesson] = []
        for lessons in rowDays {
            for lesson in lessons where !rows.contains(where: { $0.period == lesson.period }) { rows.append(lesson) }
        }
        rows.sort { ($0.period == "早读" ? "00:00" : $0.start) < ($1.period == "早读" ? "00:00" : $1.start) }
        let breaks = owner.schoolBreaks(on: dates.first(where: { !owner.schoolItems(on: $0).isEmpty }) ?? owner.schoolDate)
        rows += breaks
        rows.sort { ($0.period == "早读" ? "00:00" : $0.start) < ($1.period == "早读" ? "00:00" : $1.start) }
        label(self, "\(teacherMode ? owner.schoolWeeklyTeacher : owner.schoolStore.selectedClass) · 一周课表", .systemFont(ofSize: 18, weight: .bold), .labelColor,
              NSRect(x: 410, y: 25, width: 370, height: 26), align: .center)
        menuChip("‹", symbol: nil, rect: NSRect(x: 200, y: top, width: 30, height: 28)) { [weak owner] in owner?.schoolShiftDay(-7) }
        menuChip("›", symbol: nil, rect: NSRect(x: 550, y: top, width: 30, height: 28)) { [weak owner] in owner?.schoolShiftDay(7) }
        label(self, "\(dateKey(monday)) — \(dateKey(dates[6])) · \(owner.schoolWeekLabel(owner.schoolDate))", .systemFont(ofSize: 12.5, weight: .semibold), .labelColor,
              NSRect(x: 236, y: top + 4, width: 308, height: 22), align: .center)
        let today = dates.firstIndex { cal.isDate($0, inSameDayAs: displayNow) }
        menuChip("本周", symbol: nil, rect: NSRect(x: 710, y: top, width: 70, height: 28),
                 returnAtCurrent: today != nil) { [weak owner] in owner?.schoolToday() }
        let headerY = top + 38
        let currentInk = NSColor(srgbRed: 0.59, green: 0.08, blue: 0.09, alpha: 1)
        let timeWidth: CGFloat = 90
        let col: CGFloat = 670 / 7
        label(self, "节次 / 时间", .systemFont(ofSize: 11), .secondaryLabelColor,
              NSRect(x: 20, y: headerY + 12, width: timeWidth - 4, height: 18), align: .center)
        for (i, date) in dates.enumerated() {
            let selected = cal.isDate(date, inSameDayAs: owner.schoolDate)
            let header = Chip(frame: NSRect(x: 110 + CGFloat(i) * col, y: headerY, width: col - 4, height: 42))
            header.wantsLayer = true; header.layer?.cornerRadius = 8
            header.layer?.backgroundColor = (selected ? Palette.accent : Palette.accent.withAlphaComponent(i == today ? 0.20 : 0.07)).cgColor
            label(header, weekdayNames[i + 1] + (i == today ? " · 今天" : ""), .systemFont(ofSize: 12, weight: .semibold), selected ? .white : .labelColor,
                  NSRect(x: 0, y: 4, width: col - 4, height: 18), align: .center)
            label(header, "\(cal.component(.month, from: date))/\(cal.component(.day, from: date))", .systemFont(ofSize: 10), selected ? .white : .secondaryLabelColor,
                  NSRect(x: 0, y: 24, width: col - 4, height: 14), align: .center)
            header.onTap = { [weak owner] in owner?.schoolDate = date; owner?.refreshPopover() }
            addSubview(header)
        }
        let listY = headerY + 48
        let viewport = height - 64 - listY
        let content = FlippedView(frame: NSRect(x: 20, y: listY, width: 760, height: viewport))
        content.identifier = NSUserInterfaceItemIdentifier("school-week-grid")
        let focusBadge = teacherMode ? Chip(frame: NSRect(x: 20, y: top, width: 164, height: 28)) : nil
        var focusCaption: NSTextField?
        if let focusBadge {
            focusBadge.wantsLayer = true
            focusBadge.layer?.cornerRadius = 14
            focusBadge.layer?.backgroundColor = SchoolTeacherWeekCell.focusFill.cgColor
            focusBadge.toolTip = "清除班级高亮"
            focusBadge.setAccessibilityRole(.button)
            focusBadge.setAccessibilityLabel("清除班级高亮")
            let caption = NSTextField(labelWithString: "")
            caption.font = .systemFont(ofSize: 12, weight: .semibold)
            caption.textColor = SchoolTeacherWeekCell.focusInk
            caption.lineBreakMode = .byTruncatingTail
            caption.frame = NSRect(x: 12, y: 5, width: 126, height: 18)
            focusBadge.addSubview(caption)
            focusCaption = caption
            label(focusBadge, "×", .systemFont(ofSize: 15, weight: .medium), SchoolTeacherWeekCell.focusInk,
                  NSRect(x: 138, y: 4, width: 18, height: 20), align: .center)
            addSubview(focusBadge)
        }
        func showFocusBadge(_ name: String?, badge: Chip?, caption: NSTextField?) {
            caption?.stringValue = name.map { "高亮  \($0)" } ?? ""
            badge?.isHidden = name == nil
        }
        showFocusBadge(owner.schoolTeacherFocusedClass, badge: focusBadge, caption: focusCaption)
        let selectClass: (String?) -> Void = { [weak owner, weak content, weak focusBadge, weak focusCaption] name in
            guard let owner, let content else { return }
            let selected = name == owner.schoolTeacherFocusedClass ? nil : name
            owner.schoolTeacherFocusedClass = selected
            showFocusBadge(selected, badge: focusBadge, caption: focusCaption)
            for case let cell as SchoolTeacherWeekCell in content.subviews {
                cell.showFocus(selected, animated: true)
            }
        }
        focusBadge?.onTap = { selectClass(nil) }
        let gap: CGFloat = 3
        let breakHeight: CGFloat = 20
        let weights: [CGFloat] = rows.map { row in
            if row.isBreak { return 0 }
            return teacherMode ? max(1, days.map { lessons in
                owner.schoolWeekGroups(lessons.filter { $0.period == row.period }).reduce(CGFloat(0)) { value, group in
                    value + 1 + CGFloat(max(0, (group.count + 1) / 2 - 1)) * 0.35
                }
            }.max() ?? 1) : 1
        }
        let available = viewport - CGFloat(rows.filter(\.isBreak).count) * breakHeight - CGFloat(max(0, rows.count - 1)) * gap
        let unitHeight = available / max(1, weights.reduce(0, +))
        let rowHeights = rows.enumerated().map { $0.element.isBreak ? breakHeight : unitHeight * weights[$0.offset] }
        var y: CGFloat = 0
        for (rowIndex, row) in rows.enumerated() {
            let rowHeight = unitHeight * weights[rowIndex]
            if row.isBreak {
                let band = cardForSchoolWeek(NSRect(x: 0, y: y, width: 756, height: breakHeight), color: .secondaryLabelColor)
                let breakText = "\(row.period)  \(row.start)–\(row.end)" + (row.period == "大课间" && row.otherTime != true ? "（周五至10:15）" : "")
                label(band, breakText, .systemFont(ofSize: 11), .secondaryLabelColor,
                      NSRect(x: 0, y: 2, width: 756, height: 16), align: .center)
                content.addSubview(band); y += breakHeight + gap; continue
            }
            let time = cardForSchoolWeek(NSRect(x: 0, y: y, width: timeWidth - 4, height: rowHeight), color: row.weekCourseColor)
            time.layer?.backgroundColor = row.weekBackground(occupied: true).cgColor
            let timeText = SchoolWeekText(frame: time.bounds)
            timeText.lines = [(row.period, .systemFont(ofSize: 11, weight: .semibold), .secondaryLabelColor),
                              (row.start, .monospacedDigitSystemFont(ofSize: 9, weight: .regular), .secondaryLabelColor),
                              (row.end, .monospacedDigitSystemFont(ofSize: 9, weight: .regular), .secondaryLabelColor)]
            time.addSubview(timeText)
            content.addSubview(time)
            for (i, date) in dates.enumerated() {
                if days[i].contains(where: { $0.isReadingOrStudy && ($0.subject.contains("晚自习") || $0.subject.contains("晚修")) && $0.start < row.start && $0.end > row.start }) { continue }
                let cellLessons = days[i].filter { $0.period == row.period }
                let lesson = cellLessons.first
                let spanEnd = lesson.flatMap { item in
                    item.subject.contains("晚自习") || item.subject.contains("晚修")
                        ? rows.lastIndex(where: { !$0.isBreak && $0.start >= item.start && $0.start < item.end }) : nil
                } ?? rowIndex
                let cellHeight = spanEnd > rowIndex ? rowHeights[rowIndex...spanEnd].reduce(0, +) + CGFloat(spanEnd - rowIndex) * gap : rowHeight
                let mine = !teacherMode && (lesson.map { owner.isMySchoolWeekLesson($0, on: date) } ?? false)
                let current = lesson.map { owner.isSchoolLessonCurrent($0, on: date, now: displayNow) } ?? false
                let frame = NSRect(x: timeWidth + CGFloat(i) * col, y: y, width: col - 4, height: cellHeight)
                let teacherCell = teacherMode && lesson != nil ? SchoolTeacherWeekCell(frame: frame) : nil
                let band = (teacherCell as FlippedView?) ?? FlippedView(frame: frame)
                band.wantsLayer = true
                band.layer?.cornerRadius = 4
                let background = mine && !current
                    ? dyn(NSColor(srgbRed: 0.90, green: 0.87, blue: 0.97, alpha: 1),
                          NSColor(srgbRed: 0.29, green: 0.24, blue: 0.37, alpha: 1))
                    : (lesson ?? row).weekBackground(occupied: lesson != nil, today: i == today, current: current)
                band.layer?.backgroundColor = background.cgColor
                if useTeacherColors && !current, let lesson {
                    let color = TeacherWeekColors.background(for: lesson, classes: schoolClasses)
                    band.layer?.backgroundColor = color.cgColor
                    let colors = cellLessons.map { TeacherWeekColors.background(for: $0, classes: schoolClasses).cgColor }
                    let distinct = colors.reduce(into: [CGColor]()) { if !$0.contains($1) { $0.append($1) } }
                    if distinct.count > 1 {
                        let bands = CAGradientLayer()
                        bands.frame = band.bounds
                        bands.startPoint = CGPoint(x: 0, y: 0.5)
                        bands.endPoint = CGPoint(x: 1, y: 0.5)
                        bands.colors = distinct.flatMap { [$0, $0] }
                        bands.locations = distinct.indices.flatMap { index in
                            [NSNumber(value: Double(index) / Double(distinct.count)),
                             NSNumber(value: Double(index + 1) / Double(distinct.count))]
                        }
                        band.layer?.masksToBounds = true
                        band.layer?.insertSublayer(bands, at: 0)
                    }
                }
                band.layer?.borderWidth = 0.8
                band.layer?.borderColor = dyn(NSColor(srgbRed: 0.69, green: 0.75, blue: 0.82, alpha: 1), NSColor(srgbRed: 0.30, green: 0.37, blue: 0.44, alpha: 1)).cgColor
                if i == today {
                    band.layer?.borderColor = Palette.accent.withAlphaComponent(0.45).cgColor
                }
                if current {
                    band.layer?.borderWidth = 1.5
                    band.layer?.borderColor = NSColor(srgbRed: 0.84, green: 0.73, blue: 0.45, alpha: 1).cgColor
                }
                if let lesson {
                    let text = SchoolWeekText(frame: band.bounds.insetBy(dx: 4, dy: 2))
                    let groups = teacherMode ? owner.schoolWeekGroups(cellLessons) : [[lesson]]
                    for group in groups {
                        guard let item = group.first else { continue }
                        let reading: NSColor? = item.isReadingOrStudy ? item.weekCourseColor : nil
                        let ink: NSColor = current ? currentInk : mine ? Palette.accent : reading ?? .labelColor
                        let teacherInk: NSColor = current ? currentInk : mine ? Palette.accent.withAlphaComponent(0.72) : .secondaryLabelColor
                        text.lines.append((item.subject, .systemFont(ofSize: 14, weight: .semibold), ink))
                        if teacherMode {
                            for index in stride(from: 0, to: group.count, by: 2) {
                                let names = group[index..<min(index + 2, group.count)].map(\.klass)
                                text.classNamesByLine[text.lines.count] = names
                                text.lines.append((names.joined(separator: "、"), .systemFont(ofSize: 10), teacherInk))
                            }
                        } else if !item.teacher.isEmpty {
                            text.lines.append((item.teacher, .systemFont(ofSize: 10), teacherInk))
                        }
                    }
                    if current || lesson.start != row.start || lesson.end != row.end {
                        text.lines.append((current ? "进行中" : "\(lesson.start)–\(lesson.end)", .systemFont(ofSize: 9, weight: current ? .semibold : .regular), current ? currentInk : Palette.accent))
                    }
                    if let teacherCell {
                        teacherCell.configure(with: text, classNames: cellLessons.map(\.klass), current: current)
                        teacherCell.onSelectClass = { selectClass($0) }
                        teacherCell.showFocus(owner.schoolTeacherFocusedClass, animated: false)
                    } else {
                        band.addSubview(text)
                    }
                    band.toolTip = "\(dateKey(date)) · \(lesson.period) · \(lesson.start)–\(lesson.end) · \(lesson.subject) · \(lesson.teacher)"
                }
                content.addSubview(band)
            }
            y += rowHeight + gap
        }
        if rows.isEmpty {
            label(content, teacherMode ? "这位教师本周没有课程" : "本周没有班级课程", .systemFont(ofSize: 13), .secondaryLabelColor, NSRect(x: 0, y: 30, width: 760, height: 20), align: .center)
        }
        addSubview(content)
        label(self, "一周共\(days.reduce(0) { $0 + $1.count })节", .systemFont(ofSize: 11), .secondaryLabelColor,
              NSRect(x: 480, y: height - 38, width: 300, height: 18), align: .right)
        setFrameSize(NSSize(width: 800, height: height))
    }

    private func cardForSchoolWeek(_ frame: NSRect, color: NSColor, alpha: CGFloat = 0.07) -> FlippedView {
        let view = FlippedView(frame: frame)
        view.wantsLayer = true; view.layer?.cornerRadius = 4
        view.layer?.backgroundColor = color.withAlphaComponent(alpha).cgColor
        return view
    }

    private func buildSchoolCalendarDetails(_ top: CGFloat, _ owner: AppDelegate) {
        let date = owner.schoolDate
        let height = Self.panelHeight
        let divider = NSView(frame: NSRect(x: 400, y: 20, width: 1, height: height - 40))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        addSubview(divider)

        label(self, "\(owner.schoolStore.selectedClass) · 完整课表", .systemFont(ofSize: 18, weight: .bold), .labelColor,
              NSRect(x: 420, y: 20, width: 360, height: 26), align: .center)
        label(self, "\(dateKey(date)) \(weekdayNames[weekdayNumber(date)]) · \(owner.schoolWeekLabel(date))",
              .systemFont(ofSize: 11.5), .secondaryLabelColor, NSRect(x: 420, y: 52, width: 360, height: 18), align: .center)
        let current = owner.currentSchoolLesson(now: displayNow)
        let rest = owner.currentSchoolBreak(now: displayNow)
        let status: String
        if Calendar.current.isDate(date, inSameDayAs: displayNow) {
            status = current.map { "正在上\($0.period) · \($0.end) 下课" }
                ?? rest.map { "\($0.period)中 · \($0.end) 结束" } ?? "当前没有正在进行的课程"
        } else if let data = owner.schoolStore.data, dateKey(date) < data.effectiveFrom, owner.inSchoolSemester(date) {
            status = "按 \(data.effectiveFrom) 版课表参考"
        } else { status = "早读、正课、培优、晚读" }
        label(self, status, .systemFont(ofSize: 11), .secondaryLabelColor,
              NSRect(x: 420, y: 80, width: 360, height: 18), align: .center)
        for (x, width, title) in [(CGFloat(12), CGFloat(100), "节次 / 时间"), (116, 120, "课程"), (242, 104, "教师")] {
            label(self, title, .systemFont(ofSize: 11, weight: .medium), .secondaryLabelColor,
                  NSRect(x: 420 + x, y: 110, width: width, height: 18), align: .center)
        }
        schoolCourseList(owner, timeline: owner.schoolTimeline(on: date),
                         frame: NSRect(x: 420, y: 138, width: 360, height: height - 202))
        label(self, "共\(owner.schoolItems(on: date).count)节 · 蓝色为我的课 · 可上下滚动", .systemFont(ofSize: 11), .secondaryLabelColor,
              NSRect(x: 420, y: height - 43, width: 360, height: 20), align: .center)

        label(self, "\(monthDay(date)) \(weekdayNames[weekdayNumber(date)])", .systemFont(ofSize: 14, weight: .bold), .labelColor,
              NSRect(x: 20, y: top + 4, width: 360, height: 21))
        let mine = owner.mySchoolLessons(on: date)
        label(self, "我在\(owner.schoolStore.selectedClass)的课 · \(mine.count)节", .systemFont(ofSize: 12, weight: .semibold), Palette.accent,
              NSRect(x: 20, y: top + 31, width: 360, height: 19))
        let scrollY = top + 58
        let viewport = height - 64 - scrollY
        let scroll = NSScrollView(frame: NSRect(x: 20, y: scrollY, width: 360, height: viewport))
        scroll.identifier = NSUserInterfaceItemIdentifier("school-personal-summary")
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let content = FlippedView(frame: NSRect(x: 0, y: 0, width: 360, height: max(viewport, CGFloat(mine.count) * 58)))
        if mine.isEmpty {
            label(content, "当天没有我的课", .systemFont(ofSize: 12), .secondaryLabelColor,
                  NSRect(x: 0, y: 18, width: 360, height: 20), align: .center)
        }
        for (i, lesson) in mine.enumerated() {
            let y = CGFloat(i) * 58
            let band = FlippedView(frame: NSRect(x: 0, y: y, width: 360, height: 52))
            band.wantsLayer = true
            band.layer?.cornerRadius = 10
            band.layer?.backgroundColor = dyn(NSColor.white.withAlphaComponent(0.45), NSColor.white.withAlphaComponent(0.06)).cgColor
            label(band, lesson.subject, .systemFont(ofSize: 13, weight: .semibold), Palette.accent,
                  NSRect(x: 14, y: 5, width: 332, height: 19))
            let period = lesson.period > 0 ? " · 第\(lesson.period)节" : ""
            label(band, "\(lesson.start)–\(lesson.end)\(period)", .monospacedDigitSystemFont(ofSize: 11, weight: .regular), Palette.accent,
                  NSRect(x: 14, y: 29, width: 332, height: 17))
            content.addSubview(band)
        }
        scroll.documentView = content
        addSubview(scroll)
        backChip(panelHeight: height) { [weak owner] in
            owner?.viewMode = .school
            owner?.refreshPopover()
        }
        menuChip("更新各班课表", symbol: "square.and.arrow.down", rect: NSRect(x: 120, y: height - 48, width: 150, height: 28)) {
            [weak owner] in owner?.importSchool()
        }
        setFrameSize(NSSize(width: Self.W * 2, height: height))
    }

    private func schoolCourseList(_ owner: AppDelegate, timeline: [SchoolLesson], frame: NSRect) {
        let viewport = frame.height
        let items = timeline.filter { !$0.isBreak }
        let currentBreak = owner.currentSchoolBreak(now: displayNow)
        let scroll = NSScrollView(frame: frame)
        scroll.identifier = NSUserInterfaceItemIdentifier("school-course-list")
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 14
        scroll.layer?.backgroundColor = dyn(NSColor.white.withAlphaComponent(0.6), NSColor.white.withAlphaComponent(0.07)).cgColor
        let listHeight = timeline.reduce(CGFloat(12)) { $0 + ($1.isBreak ? 48 : 60) }
        let content = FlippedView(frame: NSRect(x: 0, y: 0, width: 360, height: max(viewport, listHeight)))
        if items.isEmpty {
            label(content, owner.schoolEmptyText(), .systemFont(ofSize: 12), .secondaryLabelColor, NSRect(x: 12, y: 20, width: 325, height: 24))
        }
        var top: CGFloat = 10
        for (i, lesson) in timeline.enumerated() {
            if lesson.isBreak {
                let active = currentBreak?.period == lesson.period
                let band = FlippedView(frame: NSRect(x: 8, y: top - 2, width: 344, height: 40))
                band.wantsLayer = true
                band.layer?.cornerRadius = 9
                band.layer?.backgroundColor = Palette.todayAccent.withAlphaComponent(active ? 0.19 : 0.07).cgColor
                label(band, active ? "\(lesson.period)中" : lesson.period, .systemFont(ofSize: 12, weight: .semibold),
                      active ? Palette.todayAccent : .secondaryLabelColor, NSRect(x: 0, y: 3, width: 344, height: 17), align: .center)
                label(band, "\(lesson.start)–\(lesson.end)", .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
                      .secondaryLabelColor, NSRect(x: 0, y: 22, width: 344, height: 15), align: .center)
                content.addSubview(band)
                top += 48
                continue
            }
            let mine = owner.isMySchoolLesson(lesson, on: owner.schoolDate)
            let isCurrent = owner.isSchoolLessonCurrent(lesson, on: owner.schoolDate, now: displayNow)
            let readingColor: NSColor? = lesson.period == "早读"
                ? dyn(NSColor(srgbRed: 0.07, green: 0.43, blue: 0.38, alpha: 1),
                      NSColor(srgbRed: 0.40, green: 0.82, blue: 0.69, alpha: 1))
                : lesson.period == "晚读"
                    ? dyn(NSColor(srgbRed: 0.44, green: 0.28, blue: 0.67, alpha: 1),
                          NSColor(srgbRed: 0.75, green: 0.61, blue: 0.94, alpha: 1)) : nil
            let primaryInk = mine ? Palette.accent : (readingColor ?? .labelColor)
            let secondaryInk = mine ? Palette.accent : (readingColor ?? .secondaryLabelColor)
            if isCurrent || readingColor != nil {
                let highlight = NSView(frame: NSRect(x: 8, y: top - 3, width: 344, height: 55))
                highlight.wantsLayer = true
                highlight.layer?.cornerRadius = 8
                highlight.layer?.backgroundColor = (isCurrent ? Palette.accent : readingColor!)
                    .withAlphaComponent(isCurrent ? 0.10 : 0.07).cgColor
                content.addSubview(highlight)
            }
            label(content, lesson.period, .systemFont(ofSize: 12, weight: .semibold), secondaryInk, NSRect(x: 12, y: top + 1, width: 100, height: 18), align: .center)
            label(content, "\(lesson.start)–\(lesson.end)", .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), secondaryInk, NSRect(x: 12, y: top + 24, width: 100, height: 16), align: .center)
            label(content, lesson.subject, .systemFont(ofSize: 14, weight: .semibold), primaryInk, NSRect(x: 116, y: top + (isCurrent ? 1 : 12), width: 120, height: 21), align: .center)
            if isCurrent {
                label(content, "进行中", .systemFont(ofSize: 10.5, weight: .medium), Palette.accent,
                      NSRect(x: 116, y: top + 27, width: 120, height: 16), align: .center)
            }
            label(content, lesson.teacher, .systemFont(ofSize: 11.5), secondaryInk, NSRect(x: 242, y: top + 15, width: 104, height: 17), align: .center)
            if i > 0 {
                let line = NSView(frame: NSRect(x: 16, y: top - 7, width: 328, height: 1))
                line.wantsLayer = true; line.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.18).cgColor
                content.addSubview(line)
            }
            top += 60
        }
        scroll.documentView = content
        addSubview(scroll)
    }

    private func schoolCalendarGrid(_ top: CGFloat, _ owner: AppDelegate) -> CGFloat {
        let cal = Calendar.current
        var y = top
        let parts = cal.dateComponents([.year, .month], from: owner.schoolMonth)
        label(self, "\(parts.year!)年\(parts.month!)月", .systemFont(ofSize: 16, weight: .bold), .labelColor, NSRect(x: 96, y: y + 3, width: 200, height: 22))
        for (x, title, delta) in [(CGFloat(20), "‹", -1), (CGFloat(54), "›", 1)] {
            menuChip(title, symbol: nil, rect: NSRect(x: x, y: y, width: 30, height: 28)) { [weak owner] in
                guard let owner, let next = cal.date(byAdding: .month, value: delta, to: owner.schoolMonth), (1900...2100).contains(cal.component(.year, from: next)) else { return }
                owner.schoolMonth = next; owner.refreshPopover()
            }
        }
        let showsToday = cal.isDate(owner.schoolDate, inSameDayAs: displayNow) && cal.isDate(owner.schoolMonth, equalTo: displayNow, toGranularity: .month)
        menuChip("今天", symbol: nil, rect: NSRect(x: 320, y: y, width: 60, height: 28),
                 returnAtCurrent: showsToday) { [weak owner] in owner?.schoolToday() }
        y += 36
        let width: CGFloat = 360 / 7
        for (i, title) in ["一", "二", "三", "四", "五", "六", "日"].enumerated() {
            label(self, title, .systemFont(ofSize: 11), i >= 5 ? Palette.todayAccent : .secondaryLabelColor, NSRect(x: 20 + CGFloat(i) * width, y: y, width: width, height: 16), align: .center)
        }
        y += 21
        let first = cal.date(from: parts)!
        let lead = weekdayNumber(first) - 1
        let count = cal.range(of: .day, in: .month, for: first)!.count
        let cellCount = ((lead + count + 6) / 7) * 7
        for index in 0..<cellCount {
            let date = cal.date(byAdding: .day, value: index - lead, to: first)!
            let day = cal.component(.day, from: date)
            let inMonth = cal.isDate(date, equalTo: first, toGranularity: .month)
            let selected = cal.isDate(date, inSameDayAs: owner.schoolDate)
            let cell = Chip(frame: NSRect(x: 20 + CGFloat(index % 7) * width, y: y + CGFloat(index / 7) * 38, width: width - 3, height: 35))
            cell.identifier = NSUserInterfaceItemIdentifier("school-calendar-day-\(dateKey(date))")
            cell.wantsLayer = true; cell.layer?.cornerRadius = 8
            cell.layer?.masksToBounds = true
            let lessons = owner.schoolItems(on: date)
            cell.layer?.backgroundColor = !inMonth ? NSColor.clear.cgColor
                : selected ? Palette.accent.cgColor : NSColor.secondaryLabelColor.withAlphaComponent(index % 7 >= 5 ? 0.14 : 0.085).cgColor
            let outsideColor = dyn(NSColor(white: 0.62, alpha: 1), NSColor(white: 0.46, alpha: 1))
            let numberColor: NSColor = !inMonth ? outsideColor : (selected ? .white : .labelColor)
            let dayText = inMonth ? "\(day)" : "\(cal.component(.month, from: date))/\(day)"
            label(cell, dayText, .systemFont(ofSize: inMonth ? 14 : 10.5, weight: !inMonth ? .regular : (selected ? .bold : .medium)), numberColor, NSRect(x: 0, y: 2, width: width - 3, height: 17), align: .center)
            label(cell, !inMonth || lessons.isEmpty ? Lunar.cellText(date) : "\(lessons.count)节", .systemFont(ofSize: 9), !inMonth ? outsideColor : (selected ? .white : .secondaryLabelColor), NSRect(x: 0, y: 20, width: width - 3, height: 12), align: .center)
            let mine = owner.mySchoolLessons(on: date)
            let markers = owner.schoolDayMarkers(on: date)
            cell.toolTip = "\(dateKey(date)) · 班级\(lessons.count)节 · 我有\(mine.count)节课（红丝带\(markers.regular)节，蓝点\(markers.reading)节）"
            if inMonth && markers.regular > 0 {
                let corner = SchoolRegularCorner(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
                corner.identifier = NSUserInterfaceItemIdentifier("school-personal-regular-\(dateKey(date))")
                corner.selected = selected
                cell.addSubview(corner)
            }
            if inMonth && markers.reading > 0 {
                let dot = NSView(frame: NSRect(x: cell.frame.width - 10, y: 4, width: 6, height: 6))
                dot.identifier = NSUserInterfaceItemIdentifier("school-personal-reading-\(dateKey(date))")
                dot.wantsLayer = true
                dot.layer?.cornerRadius = 3
                dot.layer?.backgroundColor = Palette.accent.cgColor
                if selected {
                    dot.layer?.borderWidth = 1.2
                    dot.layer?.borderColor = NSColor.white.cgColor
                }
                cell.addSubview(dot)
            }
            cell.onTap = { [weak owner] in
                guard let owner, (1900...2100).contains(cal.component(.year, from: date)) else { return }
                owner.schoolDate = date
                if !inMonth { owner.schoolMonth = cal.date(from: cal.dateComponents([.year, .month], from: date))! }
                owner.refreshPopover()
            }
            addSubview(cell)
        }
        let bottom = y + CGFloat((lead + count + 6) / 7) * 38
        let corner = SchoolRegularCorner(frame: NSRect(x: 22, y: bottom + 4, width: 16, height: 16))
        addSubview(corner)
        let usesTeacherMarks = !(owner.schoolStore.data?.teacherName ?? "").isEmpty || owner.table.lessons.contains { $0.calendarMark != nil }
        label(self, usesTeacherMarks ? "红丝带标记" : "我的正课 / 培优", .systemFont(ofSize: 10.5), .secondaryLabelColor,
              NSRect(x: 44, y: bottom + 3, width: 140, height: 18))
        let dot = NSView(frame: NSRect(x: 208, y: bottom + 8, width: 6, height: 6))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        dot.layer?.backgroundColor = Palette.accent.cgColor
        addSubview(dot)
        label(self, usesTeacherMarks ? "蓝点标记" : "我的早读 / 晚读", .systemFont(ofSize: 10.5), .secondaryLabelColor,
              NSRect(x: 220, y: bottom + 3, width: 160, height: 18))
        return bottom + 30
    }
}

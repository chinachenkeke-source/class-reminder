import AppKit
import UniformTypeIdentifiers

struct ManagedTimetable: Codable {
    let id: UUID
    var name: String
    var personal: Timetable?
    var school: SchoolTimetable?

    var count: Int { personal?.lessons.count ?? school?.lessons.count ?? 0 }

    func term(fallback: Timetable) -> Timetable {
        if let personal { return personal }
        var term = fallback
        term.weekAnchor = school?.weekAnchor ?? fallback.weekAnchor
        term.semesterWeeks = school?.semesterWeeks ?? fallback.semesterWeeks
        term.anchorIsOdd = school?.anchorIsOdd ?? fallback.anchorIsOdd
        return term
    }
}

struct SchoolOtherTime: Codable {
    let name: String
    let start: String
    let end: String
}

struct TimetableCatalog: Codable {
    var personal: [ManagedTimetable] = []
    var school: [ManagedTimetable] = []
    var defaultPersonal: UUID?
    var defaultSchool: UUID?
}

extension AppDelegate {
    func openTimetableManagement(school: Bool = false) {
        managementSchool = school
        pendingManagedDeletion = nil
        do {
            var catalog = TimetableCatalog()
            if fm.fileExists(atPath: catalogURL.path) {
                catalog = try JSONDecoder().decode(TimetableCatalog.self, from: Data(contentsOf: catalogURL))
            }
            if let index = catalog.personal.firstIndex(where: { $0.id == catalog.defaultPersonal }) {
                catalog.personal[index].personal = table
            } else if !table.lessons.isEmpty {
                let current = ManagedTimetable(id: UUID(), name: "当前个人课表", personal: table)
                catalog.personal.insert(current, at: 0)
                catalog.defaultPersonal = current.id
            }
            if let data = schoolStore.data {
                if let index = catalog.school.firstIndex(where: { $0.id == catalog.defaultSchool }) {
                    catalog.school[index].school = data
                } else if !data.lessons.isEmpty {
                    let current = ManagedTimetable(id: UUID(), name: "当前班级课表", school: data)
                    catalog.school.insert(current, at: 0)
                    catalog.defaultSchool = current.id
                }
            }
            managedCatalog = catalog
            viewMode = .timetables
            refreshPopover()
        } catch {
            alertOK("无法打开课表管理", error.localizedDescription)
        }
    }

    var catalogURL: URL { supportDir.appendingPathComponent("timetable-catalog.json") }
    var managedList: [ManagedTimetable] { managementSchool ? managedCatalog.school : managedCatalog.personal }
    var managedDefault: UUID? { managementSchool ? managedCatalog.defaultSchool : managedCatalog.defaultPersonal }

    private func saveManagedList(_ list: [ManagedTimetable], active: UUID?, apply: Bool = false, refresh: Bool = true) throws {
        var catalog = managedCatalog
        if managementSchool {
            catalog.school = list
            catalog.defaultSchool = active
        } else {
            catalog.personal = list
            catalog.defaultPersonal = active
        }
        let encoder = JSONEncoder()
        let encoded = try encoder.encode(catalog)
        try fm.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let activeURL = managementSchool ? schoolStore.url : tableURL
        let previous = apply && fm.fileExists(atPath: activeURL.path) ? try Data(contentsOf: activeURL) : nil
        if apply {
            let profile = list.first { $0.id == active }
            if managementSchool {
                let school = profile?.school ?? SchoolTimetable(effectiveFrom: dateKey(Date()), classes: [], lessons: [])
                try SchoolStore.encode(school).write(to: activeURL, options: .atomic)
            } else {
                var personal = profile?.personal ?? table
                if profile == nil { personal.lessons = [] }
                try encoder.encode(personal).write(to: activeURL, options: .atomic)
            }
        }
        do {
            try encoded.write(to: catalogURL, options: .atomic)
        } catch {
            if apply {
                if let previous { try previous.write(to: activeURL, options: .atomic) }
                else if fm.fileExists(atPath: activeURL.path) { try fm.removeItem(at: activeURL) }
            }
            throw error
        }
        managedCatalog = catalog
        if apply && managementSchool {
            schoolStore.load()
            schoolWeeklyTeacher = ""
            schoolDate = Calendar.current.startOfDay(for: Date())
            schoolMonth = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: schoolDate)) ?? schoolDate
        } else if apply {
            loadTable()
            calTodayForManagedTable()
        }
        if refresh { refreshPopover() }
    }

    private func calTodayForManagedTable() {
        let cal = Calendar.current
        calSelected = cal.startOfDay(for: Date())
        calMonth = cal.date(from: cal.dateComponents([.year, .month], from: calSelected)) ?? calSelected
        tick()
    }

    func makeManagedDefault(_ id: UUID) {
        do { try saveManagedList(managedList, active: id, apply: true) }
        catch { alertOK("切换失败", error.localizedDescription) }
    }

    func moveManaged(_ id: UUID, by offset: Int) {
        var list = managedList
        guard let index = list.firstIndex(where: { $0.id == id }), list.indices.contains(index + offset) else { return }
        list.swapAt(index, index + offset)
        do { try saveManagedList(list, active: managedDefault) }
        catch { alertOK("排序失败", error.localizedDescription) }
    }

    func askToDeleteManaged(_ id: UUID) {
        guard managedList.contains(where: { $0.id == id }) else { return }
        pendingManagedDeletion = id
        refreshPopover()
    }

    func cancelManagedDeletion() {
        pendingManagedDeletion = nil
        refreshPopover()
    }

    func confirmManagedDeletion() throws {
        guard let id = pendingManagedDeletion, managedList.contains(where: { $0.id == id }) else { return }
        let remaining = managedList.filter { $0.id != id }
        let wasDefault = managedDefault == id
        try saveManagedList(remaining, active: wasDefault ? remaining.first?.id : managedDefault,
                            apply: wasDefault, refresh: false)
        pendingManagedDeletion = nil
        refreshPopover()
    }

    func editManaged(_ profile: ManagedTimetable, copy: Bool = false, isNew: Bool = false, renameOnly: Bool = false) {
        let term = profile.term(fallback: table)
        let source = term.weekAnchor ?? dateKey(semesterStart)
        let lastWeeks = term.semesterWeeks ?? semesterWeeks
        let suggested = parseDate(source).flatMap { Calendar.current.date(byAdding: .day, value: lastWeeks * 7, to: $0) }
        let form = NSStackView()
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 8
        func field(_ label: String, _ value: String) -> NSTextField {
            form.addArrangedSubview(NSTextField(labelWithString: label))
            let box = NSTextField(string: value)
            box.widthAnchor.constraint(equalToConstant: 295).isActive = true
            form.addArrangedSubview(box)
            return box
        }
        let name = field("课表名称", copy ? profile.name + " · 新学期" : profile.name)
        let anchor = renameOnly ? nil : field("学期首周周一（YYYY-MM-DD）", copy ? suggested.map(dateKey) ?? source : source)
        let weeks = renameOnly ? nil : field("学期周数（1–52）", String(lastWeeks))
        let parity = NSPopUpButton()
        if !renameOnly {
            form.addArrangedSubview(NSTextField(labelWithString: "首周类型"))
            parity.addItems(withTitles: ["单周", "双周"])
            parity.selectItem(at: term.anchorIsOdd == false ? 1 : 0)
            form.addArrangedSubview(parity)
        }
        let teacher = NSPopUpButton()
        if !renameOnly, let school = profile.school {
            form.addArrangedSubview(NSTextField(labelWithString: "使用者教师"))
            let names = Set(school.lessons.flatMap { schoolTeacherTokens($0.teacher) })
            teacher.addItems(withTitles: ["按个人课表识别"] + names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
            let stored = school.teacherName ?? (profile.id == managedDefault ? schoolUserTeacher : "")
            if names.contains(stored) { teacher.selectItem(withTitle: stored) }
            form.addArrangedSubview(teacher)
        }
        let alert = NSAlert()
        alert.messageText = copy ? "复制到新学期" : isNew ? "导入新课表" : renameOnly ? "重命名课表" : "学期设置"
        form.frame.size = form.fittingSize
        alert.accessoryView = form
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        while alert.runModal() == .alertFirstButtonReturn {
            do {
                var list = managedList
                let replaceEmpty = isNew && list.count == 1 && list.first?.count == 0
                if replaceEmpty { list.removeAll() }
                let cleaned = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                let id = copy ? UUID() : profile.id
                guard !cleaned.isEmpty, cleaned.count <= 40,
                      !list.contains(where: { $0.id != id && $0.name == cleaned }) else {
                    throw CSVError(msg: "请填写不超过 40 字且未使用的课表名称。")
                }
                var edited = ManagedTimetable(id: id, name: cleaned, personal: profile.personal, school: profile.school)
                if let anchor, let weeks {
                    try applyManagedTerm(to: &edited, anchor: anchor.stringValue, weeks: weeks.stringValue,
                                         odd: parity.indexOfSelectedItem == 0,
                                         teacher: teacher.indexOfSelectedItem > 0 ? teacher.titleOfSelectedItem ?? "" : "",
                                         source: source, copy: copy)
                }
                if let index = list.firstIndex(where: { $0.id == id }) { list[index] = edited }
                else { list.append(edited) }
                let active = replaceEmpty ? id : (managedDefault ?? id)
                try saveManagedList(list, active: active, apply: !renameOnly && active == id)
                return
            } catch { alertOK("保存失败", error.localizedDescription) }
        }
    }

    func importManagedTimetable() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "xlsx")!, .commaSeparatedText, .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let name = String(url.deletingPathExtension().lastPathComponent.prefix(40))
            let profile = try ManagedTimetableIO.read(url, school: managementSchool, fallback: table, name: name)
            editManaged(profile, isNew: true)
        } catch { alertOK("导入失败", error.localizedDescription) }
    }

    func exportManaged(_ profile: ManagedTimetable? = nil) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "xlsx")!]
        panel.nameFieldStringValue = (profile?.name ?? (managementSchool ? "班级课表空白模板" : "个人课表空白模板")).replacingOccurrences(of: "/", with: "-") + ".xlsx"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try ManagedTimetableIO.export(profile, school: managementSchool, to: url) }
        catch { alertOK("导出失败", error.localizedDescription) }
    }

    func showManagedDetails(_ profile: ManagedTimetable) {
        managedDetailID = profile.id
        viewMode = .timetableDetail
        refreshPopover()
    }

    func openManagedTermSettings(_ profile: ManagedTimetable) {
        managedTermReturn = viewMode
        managedDetailID = profile.id
        viewMode = .timetableTermSettings
        refreshPopover()
    }

    func closeManagedTermSettings() {
        viewMode = managedTermReturn
        refreshPopover()
    }

    func applyManagedTerm(to edited: inout ManagedTimetable, anchor: String, weeks: String, odd: Bool,
                          teacher: String, source: String, copy: Bool = false) throws {
        let start = anchor.trimmingCharacters(in: .whitespaces)
        guard let parsed = parseDate(start), dateKey(parsed) == start, weekdayNumber(parsed) == 1,
              let count = Int(weeks.trimmingCharacters(in: .whitespaces)), (1...52).contains(count) else {
            throw CSVError(msg: "首周日期须为周一，周数请填写 1 至 52。")
        }
        if copy && start == source { throw CSVError(msg: "请选择新学期的首周日期。") }
        let cal = Calendar.current
        let offset = parseDate(source).flatMap { cal.dateComponents([.day], from: $0, to: parsed).day } ?? 0
        func shifted(_ value: String?) -> String? {
            guard offset != 0 else { return value }
            return value.flatMap(parseDate).flatMap { cal.date(byAdding: .day, value: offset, to: $0) }.map(dateKey) ?? value
        }
        if var personal = edited.personal {
            personal.startDate = shifted(personal.startDate)
            personal.endDate = shifted(personal.endDate)
            if copy { personal.skipDates = [] }
            personal.weekAnchor = start
            personal.semesterWeeks = count
            personal.anchorIsOdd = odd
            edited.personal = personal
        }
        if var school = edited.school {
            school.startDate = shifted(school.startDate)
            school.endDate = shifted(school.endDate)
            school.weekAnchor = start
            school.semesterWeeks = count
            school.anchorIsOdd = odd
            school.teacherName = teacher
            if copy { school.effectiveFrom = start }
            edited.school = school
        }
    }

    func updateManagedDetails(_ profile: ManagedTimetable, refresh: Bool = true) throws {
        var list = managedList
        guard let index = list.firstIndex(where: { $0.id == profile.id }) else { return }
        list[index] = profile
        try saveManagedList(list, active: managedDefault, apply: managedDefault == profile.id, refresh: refresh)
    }

    func schoolSubject(_ lesson: SchoolLesson, for teacher: String) -> String {
        let teachers = schoolTeacherTokens(lesson.teacher)
        let subjects = lesson.subject.components(separatedBy: CharacterSet(charactersIn: "／/"))
        guard teachers.count > 1, teachers.count == subjects.count,
              let index = teachers.firstIndex(of: teacher) else { return lesson.subject }
        return subjects[index].trimmingCharacters(in: .whitespaces)
    }

    func managedSchoolMarkKey(_ lesson: SchoolLesson, subject: String) -> String {
        let kind: String
        if lesson.period == "早读" || lesson.period == "晚读" { kind = lesson.period }
        else if lesson.isReadingOrStudy { kind = "其他" }
        else if lesson.subject.contains("培优") { kind = "培优" }
        else { kind = TimetableIO.period(lesson.period) == nil ? "其他" : "正课" }
        return "mark:\(kind):\(subject)"
    }

    func editManagedMarks(_ profile: ManagedTimetable) {
        var options: [String: String] = [:]
        if let personal = profile.personal {
            for lesson in personal.lessons {
                let key = personalMarkKey(lesson)
                if options[key] == nil { options[key] = lesson.calendarMark ?? "auto" }
            }
        } else if let school = profile.school {
            let teacher = school.teacherName ?? (profile.id == managedDefault ? schoolUserTeacher : "")
            guard !teacher.isEmpty else {
                alertOK("请选择使用者教师", "在这份课表的「学期设置」中选择教师，即可设置该教师的日历标记。")
                return
            }
            for lesson in school.lessons where schoolTeacherTokens(lesson.teacher).contains(teacher) {
                let key = managedSchoolMarkKey(lesson, subject: schoolSubject(lesson, for: teacher))
                options[key] = school.subjectMarks?[key] ?? "auto"
            }
        }
        guard !options.isEmpty else { alertOK("没有可设置的课程", "请先添加课程。"); return }
        let markValues = ["auto", "red", "blue", "none"]
        let keys = options.keys.sorted()
        let body = FlippedView(frame: NSRect(x: 0, y: 0, width: 325, height: CGFloat(keys.count) * 32))
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 325, height: min(290, body.frame.height)))
        scroll.documentView = body
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        var pickers: [NSPopUpButton] = []
        for (index, key) in keys.enumerated() {
            let y = CGFloat(index) * 32
            let label = NSTextField(labelWithString: key.dropFirst(5).replacingOccurrences(of: ":", with: " · "))
            label.frame = NSRect(x: 4, y: y + 6, width: 200, height: 20)
            body.addSubview(label)
            let picker = NSPopUpButton(frame: NSRect(x: 208, y: y, width: 100, height: 29))
            picker.addItems(withTitles: ["自动", "红色", "蓝色", "关闭"])
            picker.selectItem(at: markValues.firstIndex(of: options[key] ?? "auto") ?? 0)
            pickers.append(picker)
            body.addSubview(picker)
        }
        let alert = NSAlert()
        alert.messageText = "日历标记"
        alert.accessoryView = scroll
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var updated = profile
        let values = Dictionary(uniqueKeysWithValues: zip(keys, pickers).compactMap { key, picker -> (String, String)? in
            let value = markValues[picker.indexOfSelectedItem]
            return value == "auto" ? nil : (key, value)
        })
        if var personal = updated.personal {
            for index in personal.lessons.indices { personal.lessons[index].calendarMark = values[personalMarkKey(personal.lessons[index])] }
            updated.personal = personal
        } else if var school = updated.school {
            var marks = school.subjectMarks ?? [:]
            for key in keys { marks[key] = values[key] }
            school.subjectMarks = marks
            updated.school = school
        }
        do { try updateManagedDetails(updated) }
        catch { alertOK("保存失败", error.localizedDescription) }
    }

    private func personalMarkKey(_ lesson: Lesson) -> String {
        let kind: String
        if lesson.subject.contains("早读") { kind = "早读" }
        else if lesson.subject.contains("晚读") { kind = "晚读" }
        else if lesson.subject.contains("培优") { kind = "培优" }
        else { kind = lesson.period > 0 ? "正课" : "其他" }
        return "mark:\(kind):\(lesson.subject)"
    }

    func editManagedOtherTimes(_ profile: ManagedTimetable) {
        guard var school = profile.school else { return }
        let defaults = [SchoolOtherTime(name: "大课间", start: "10:05", end: "10:30"),
                        SchoolOtherTime(name: "午休", start: "12:05", end: "14:30"),
                        SchoolOtherTime(name: "晚餐", start: "17:45", end: "18:40")]
        let scroll = NSTextView.scrollableTextView()
        scroll.frame.size = NSSize(width: 330, height: 135)
        let editor = scroll.documentView as! NSTextView
        editor.font = .systemFont(ofSize: 13)
        editor.isRichText = false
        editor.string = (school.otherTimes ?? defaults).map { "\($0.name) \($0.start)–\($0.end)" }.joined(separator: "\n")
        let alert = NSAlert()
        alert.messageText = "其他时间"
        alert.informativeText = "每行填写一个时间段，例如「大课间 10:05–10:30」。可直接增删行。"
        alert.accessoryView = scroll
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "恢复默认")
        while true {
            let action = alert.runModal()
            if action == .alertSecondButtonReturn { return }
            do {
                if action == .alertThirdButtonReturn {
                    school.otherTimes = nil
                } else {
                    school.otherTimes = try editor.string.split(whereSeparator: \.isNewline).map { row in
                        let fields = row.split(whereSeparator: \.isWhitespace)
                        guard let time = fields.last, fields.count > 1 else { throw CSVError(msg: "时间段格式不正确。") }
                        let bounds = time.split { "–—-".contains($0) }
                        guard bounds.count == 2, let start = TimetableIO.time(String(bounds[0])),
                              let end = TimetableIO.time(String(bounds[1])), start < end else {
                            throw CSVError(msg: "请填写有效的开始和结束时间。")
                        }
                        return SchoolOtherTime(name: fields.dropLast().joined(separator: " "), start: start, end: end)
                    }
                }
                var updated = profile
                updated.school = school
                try updateManagedDetails(updated)
                return
            } catch { alertOK("保存失败", error.localizedDescription) }
        }
    }

}

final class ManagedCardFront: Chip {
    var onSwipe: ((Bool) -> Void)?
    private var down: NSPoint?
    private var didDrag = false

    override func mouseDown(with event: NSEvent) {
        down = event.locationInWindow
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down else { return }
        let dx = event.locationInWindow.x - down.x
        let dy = event.locationInWindow.y - down.y
        if abs(dx) > 14 && abs(dx) > abs(dy) && !didDrag {
            didDrag = true
            onSwipe?(dx < 0)
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { down = nil }
        if !didDrag, bounds.contains(convert(event.locationInWindow, from: nil)) { onTap?() }
    }
}

final class ManagedTimetableScroll: NSScrollView {
    private var monitor: Any?
    private weak var swipeRow: ManagedSwipeRow?
    private var dx: CGFloat = 0
    private var dy: CGFloat = 0

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopMonitoring()
        if window != nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { [weak self] event in
                self?.routeSwipe(event) == true ? nil : event
            }
        }
    }

    deinit { stopMonitoring() }

    private func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    func routeSwipe(_ event: NSEvent) -> Bool {
        guard let window, let documentView else { return false }
        let pointInWindow: NSPoint
        if let eventWindow = event.window {
            guard eventWindow === window else { return false }
            pointInWindow = event.locationInWindow
        } else {
            let cursor = NSEvent.mouseLocation
            guard window.frame.contains(cursor) else { return false }
            pointInWindow = window.convertPoint(fromScreen: cursor)
        }
        if event.phase == .began || event.phase == .mayBegin || event.phase.isEmpty {
            swipeRow = nil
            dx = 0
            dy = 0
        }
        if event.phase == .ended || event.phase == .cancelled {
            let handled = swipeRow != nil
            swipeRow = nil
            return handled
        }
        if !event.momentumPhase.isEmpty { return abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) && swipeRow != nil }
        let x = event.type == .swipe ? event.deltaX * 24 : event.scrollingDeltaX
        let y = event.type == .swipe ? event.deltaY * 24 : event.scrollingDeltaY
        if swipeRow == nil {
            guard contentView.bounds.contains(contentView.convert(pointInWindow, from: nil)) else { return false }
            dx += x
            dy += y
            guard abs(dx) >= 6, abs(dx) > abs(dy) else { return false }
            let point = documentView.convert(pointInWindow, from: nil)
            swipeRow = documentView.subviews.compactMap { $0 as? ManagedSwipeRow }.first { $0.frame.contains(point) }
            guard swipeRow != nil else { return false }
        } else {
            dx += x
        }
        if abs(dx) >= 12 { swipeRow?.setRevealed(dx < 0) }
        return true
    }
}

final class ManagedSwipeRow: FlippedView {
    let front: ManagedCardFront
    private(set) var isRevealed = false
    private let actionWidth: CGFloat = 174
    var contextActions: [(title: String, action: () -> Void)] = []

    override init(frame: NSRect) {
        front = ManagedCardFront(frame: NSRect(origin: .zero, size: frame.size))
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        front.wantsLayer = true
        front.onSwipe = { [weak self] in self?.setRevealed($0) }
        front.layer?.backgroundColor = dyn(NSColor(srgbRed: 0.97, green: 0.98, blue: 1, alpha: 1),
                                          NSColor(srgbRed: 0.21, green: 0.24, blue: 0.31, alpha: 1)).cgColor
    }

    required init?(coder: NSCoder) { fatalError("ManagedSwipeRow requires a programmatic frame") }

    func setRevealed(_ revealed: Bool) {
        guard isRevealed != revealed else { return }
        if revealed {
            for row in superview?.subviews.compactMap({ $0 as? ManagedSwipeRow }) ?? [] where row !== self {
                row.setRevealed(false)
            }
        }
        isRevealed = revealed
        let x = revealed ? -actionWidth : 0
        let textX = 12 - x
        let textWidth = revealed ? bounds.width - actionWidth - 24 : 245
        let titleFields = front.subviews.filter { $0 is NSTextField && $0.identifier?.rawValue != "managed-default-control" }
        front.subviews.first { $0.identifier?.rawValue == "managed-default-control" }?.isHidden = revealed
        func layout(animated: Bool) {
            (animated ? front.animator() : front).setFrameOrigin(NSPoint(x: x, y: 0))
            for field in titleFields {
                let frame = NSRect(x: textX, y: field.frame.minY, width: textWidth, height: field.frame.height)
                if animated { field.animator().frame = frame }
                else { field.frame = frame }
            }
        }
        if window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.38
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layout(animated: true)
            }
        } else {
            layout(animated: false)
        }
    }

    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        for (index, entry) in contextActions.enumerated() {
            let item = NSMenuItem(title: entry.title, action: #selector(runContextAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
        }
        return menu
    }

    @objc private func runContextAction(_ item: NSMenuItem) {
        guard contextActions.indices.contains(item.tag) else { return }
        contextActions[item.tag].action()
    }
}

extension ScheduleView {
    func buildTimetableManagement() {
        guard let owner else { return }
        let height = Self.panelHeight
        label(self, "课表管理", .systemFont(ofSize: 20, weight: .bold), .labelColor, NSRect(x: 20, y: 15, width: 240, height: 28))
        backChip(panelHeight: height) { [weak owner] in owner?.openSettings() }
        for (index, school) in [false, true].enumerated() {
            menuChip(school ? "班级课表" : "个人课表", symbol: nil,
                     rect: NSRect(x: 20 + CGFloat(index) * 184, y: 54, width: 176, height: 32),
                     primary: owner.managementSchool == school) { [weak owner] in
                owner?.managementSchool = school
                owner?.cancelManagedDeletion()
            }
        }
        menuChip("导入新课表", symbol: "square.and.arrow.down", rect: NSRect(x: 20, y: 100, width: 176, height: 30)) { [weak owner] in owner?.importManagedTimetable() }
        menuChip("下载空白模板", symbol: "arrow.down.to.line", rect: NSRect(x: 204, y: 100, width: 176, height: 30)) { [weak owner] in owner?.exportManaged() }
        let list = owner.managedList
        label(self, "已保存的课表 · \(list.count) 份", .systemFont(ofSize: 12, weight: .medium), .secondaryLabelColor, NSRect(x: 20, y: 148, width: 360, height: 20))
        let deleting = list.first { $0.id == owner.pendingManagedDeletion }
        let confirmationHeight: CGFloat = deleting == nil ? 0 : 68
        let scroll = ManagedTimetableScroll(frame: NSRect(x: 20, y: 178, width: 360, height: height - 238 - confirmationHeight))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        let body = FlippedView(frame: NSRect(x: 0, y: 0, width: 360, height: max(44, CGFloat(list.count) * 68)))
        for (index, profile) in list.enumerated() {
            let row = ManagedSwipeRow(frame: NSRect(x: 0, y: CGFloat(index) * 68, width: 358, height: 60))
            let rename: () -> Void = { [weak owner] in owner?.editManaged(profile, renameOnly: true) }
            let settings: () -> Void = { [weak owner] in owner?.openManagedTermSettings(profile) }
            let delete: () -> Void = { [weak owner] in owner?.askToDeleteManaged(profile.id) }
            row.contextActions = [("改名", rename), ("设置", settings), ("删除", delete)]
            if index > 0 { row.contextActions.append(("上移", { [weak owner] in owner?.moveManaged(profile.id, by: -1) })) }
            if index + 1 < list.count { row.contextActions.append(("下移", { [weak owner] in owner?.moveManaged(profile.id, by: 1) })) }
            row.front.menu = row.makeContextMenu()
            row.front.onTap = { [weak owner, weak row] in
                if row?.isRevealed == true { row?.setRevealed(false) }
                else { owner?.showManagedDetails(profile) }
            }
            let actions: [(String, NSColor, () -> Void)] = [
                ("改名", dyn(NSColor(srgbRed: 0.30, green: 0.41, blue: 0.60, alpha: 1), NSColor(srgbRed: 0.34, green: 0.45, blue: 0.64, alpha: 1)), rename),
                ("设置", Palette.accent, settings),
                ("删除", Palette.regular, delete)
            ]
            for (actionIndex, entry) in actions.enumerated() {
                let button = Chip(frame: NSRect(x: 184 + CGFloat(actionIndex) * 58, y: 0, width: 58, height: 60))
                button.wantsLayer = true
                button.layer?.backgroundColor = entry.1.cgColor
                label(button, entry.0, .systemFont(ofSize: 12, weight: .semibold), .white,
                      NSRect(x: 0, y: 21, width: 58, height: 18), align: .center)
                button.onTap = entry.2
                row.addSubview(button)
            }
            let term = profile.term(fallback: owner.table)
            label(row.front, profile.name, .systemFont(ofSize: 14, weight: .semibold), .labelColor, NSRect(x: 12, y: 10, width: 245, height: 20))
            label(row.front, "\(term.weekAnchor ?? dateKey(owner.semesterStart)) · \(term.semesterWeeks ?? owner.semesterWeeks) 周 · \(profile.count) 条",
                  .systemFont(ofSize: 11), .secondaryLabelColor, NSRect(x: 12, y: 33, width: 245, height: 17))
            let defaultControl: NSView
            if owner.managedDefault == profile.id {
                defaultControl = label(row.front, "默认课表", .systemFont(ofSize: 11, weight: .semibold), Palette.accent,
                                       NSRect(x: 266, y: 19, width: 78, height: 22), align: .center)
            } else {
                defaultControl = profileAction(row.front, "设为默认", x: 266, y: 18, width: 78) { [weak owner] in owner?.makeManagedDefault(profile.id) }
            }
            defaultControl.identifier = NSUserInterfaceItemIdentifier("managed-default-control")
            row.addSubview(row.front)
            body.addSubview(row)
        }
        if list.isEmpty {
            label(body, "暂无已保存课表", .systemFont(ofSize: 13), .secondaryLabelColor, NSRect(x: 0, y: 8, width: 360, height: 25), align: .center)
        }
        scroll.documentView = body
        addSubview(scroll)
        if let deleting {
            let y = height - 114
            let prompt = label(self, "删除「\(deleting.name)」？", .systemFont(ofSize: 13, weight: .semibold), .labelColor,
                               NSRect(x: 20, y: y, width: 360, height: 20))
            let consequence = list.count == 1 ? "删除后，此类课表将为空。"
                : deleting.id == owner.managedDefault ? "删除后将自动切换到另一份课表。" : "删除后无法恢复。"
            let detail = label(self, consequence, .systemFont(ofSize: 11), .secondaryLabelColor,
                               NSRect(x: 20, y: y + 22, width: 210, height: 32))
            menuChip("取消", symbol: nil, rect: NSRect(x: 234, y: y + 22, width: 60, height: 27)) { [weak owner] in
                owner?.cancelManagedDeletion()
            }
            let confirm = Chip(frame: NSRect(x: 302, y: y + 22, width: 78, height: 27))
            confirm.wantsLayer = true
            confirm.layer?.cornerRadius = 13
            confirm.layer?.backgroundColor = Palette.regular.cgColor
            label(confirm, "确认删除", .systemFont(ofSize: 12, weight: .semibold), .white,
                  NSRect(x: 0, y: 5, width: 78, height: 18), align: .center)
            confirm.onTap = { [weak owner, weak prompt, weak detail] in
                do { try owner?.confirmManagedDeletion() }
                catch {
                    prompt?.stringValue = "删除失败"
                    detail?.toolTip = error.localizedDescription
                    detail?.stringValue = error.localizedDescription
                }
            }
            addSubview(confirm)
        }
        frame.size = NSSize(width: Self.W, height: height)
    }

    func buildManagedDetail() {
        guard let owner, let profile = owner.managedList.first(where: { $0.id == owner.managedDetailID }) else {
            buildTimetableManagement()
            return
        }
        backChip(panelHeight: Self.panelHeight) { [weak owner] in
            owner?.viewMode = .timetables
            owner?.refreshPopover()
        }
        label(self, "课表详情", .systemFont(ofSize: 20, weight: .bold), .labelColor, NSRect(x: 20, y: 16, width: 240, height: 28))
        label(self, profile.name, .systemFont(ofSize: 17, weight: .semibold), .labelColor, NSRect(x: 20, y: 62, width: 360, height: 26))
        let term = profile.term(fallback: owner.table)
        let status = profile.id == owner.managedDefault ? " · 默认课表" : ""
        label(self, "\(term.weekAnchor ?? dateKey(owner.semesterStart)) 起 · \(term.semesterWeeks ?? owner.semesterWeeks) 周 · \(profile.count) 条\(status)",
              .systemFont(ofSize: 12), .secondaryLabelColor, NSRect(x: 20, y: 92, width: 360, height: 22))
        var y: CGFloat = 131
        func action(_ title: String, icon: String, _ perform: @escaping () -> Void) {
            menuChip(title, symbol: icon, rect: NSRect(x: 20, y: y, width: 360, height: 34), action: perform)
            y += 43
        }
        action("导出课表", icon: "square.and.arrow.up") { [weak owner] in owner?.exportManaged(profile) }
        action("复制到新学期", icon: "plus.square.on.square") { [weak owner] in owner?.editManaged(profile, copy: true) }
        action("学期设置", icon: "calendar") { [weak owner] in owner?.openManagedTermSettings(profile) }
        action("日历标记", icon: "tag") { [weak owner] in owner?.editManagedMarks(profile) }
        if profile.school != nil {
            action("其他时间", icon: "clock") { [weak owner] in owner?.editManagedOtherTimes(profile) }
        }
        frame.size = NSSize(width: Self.W, height: Self.panelHeight)
    }

    func buildManagedTermSettings() {
        guard let owner, let profile = owner.managedList.first(where: { $0.id == owner.managedDetailID }) else {
            buildTimetableManagement()
            return
        }
        let term = profile.term(fallback: owner.table)
        let source = term.weekAnchor ?? dateKey(owner.semesterStart)
        label(self, "学期设置", .systemFont(ofSize: 20, weight: .bold), .labelColor, NSRect(x: 20, y: 16, width: 240, height: 28))
        let height = Self.panelHeight
        backChip(panelHeight: height) { [weak owner] in owner?.closeManagedTermSettings() }
        label(self, profile.name, .systemFont(ofSize: 16, weight: .semibold), .labelColor, NSRect(x: 20, y: 61, width: 360, height: 22))
        func row(_ name: String, at y: CGFloat) {
            label(self, name, .systemFont(ofSize: 13, weight: .medium), .labelColor, NSRect(x: 20, y: y + 5, width: 173, height: 20))
        }
        func field(_ name: String, _ value: String, at y: CGFloat) -> NSTextField {
            row(name, at: y)
            let input = NSTextField(string: value)
            input.frame = NSRect(x: 208, y: y, width: 172, height: 27)
            input.setAccessibilityLabel(name)
            addSubview(input)
            return input
        }
        let anchor = field("学期首周周一", source, at: 104)
        let weeks = field("学期周数", String(term.semesterWeeks ?? owner.semesterWeeks), at: 146)
        row("首周类型", at: 188)
        let parity = NSPopUpButton(frame: NSRect(x: 208, y: 188, width: 172, height: 28))
        parity.addItems(withTitles: ["单周", "双周"])
        parity.selectItem(at: term.anchorIsOdd == false ? 1 : 0)
        addSubview(parity)
        let teacher = NSPopUpButton(frame: NSRect(x: 208, y: 230, width: 172, height: 28))
        var bottom: CGFloat = 243
        if let school = profile.school {
            row("使用者教师", at: 230)
            teacher.addItems(withTitles: ["按个人课表识别"] + Array(Set(school.lessons.flatMap { owner.schoolTeacherTokens($0.teacher) })).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
            teacher.selectItem(withTitle: school.teacherName ?? (profile.id == owner.managedDefault ? owner.schoolUserTeacher : ""))
            addSubview(teacher)
            bottom += 42
        }
        let errorLabel = label(self, "", .systemFont(ofSize: 11), Palette.regular, NSRect(x: 20, y: bottom, width: 360, height: 20))
        menuChip("保存", symbol: nil, rect: NSRect(x: 292, y: height - 48, width: 88, height: 28), primary: true) { [weak owner, weak anchor, weak weeks, weak parity, weak errorLabel] in
            guard let owner, let anchor, let weeks, let parity else { return }
            do {
                var edited = profile
                try owner.applyManagedTerm(to: &edited, anchor: anchor.stringValue, weeks: weeks.stringValue,
                                           odd: parity.indexOfSelectedItem == 0,
                                           teacher: teacher.indexOfSelectedItem > 0 ? teacher.titleOfSelectedItem ?? "" : "",
                                           source: source)
                try owner.updateManagedDetails(edited, refresh: false)
                owner.closeManagedTermSettings()
            } catch {
                errorLabel?.stringValue = error.localizedDescription
            }
        }
        frame.size = NSSize(width: Self.W, height: height)
    }

    @discardableResult
    private func profileAction(_ parent: NSView, _ title: String, x: CGFloat, y: CGFloat, width: CGFloat,
                               action: @escaping () -> Void) -> Chip {
        let chip = Chip(frame: NSRect(x: x, y: y, width: width, height: 23))
        chip.wantsLayer = true
        chip.layer?.cornerRadius = 6
        chip.layer?.backgroundColor = Palette.accent.withAlphaComponent(0.08).cgColor
        label(chip, title, .systemFont(ofSize: 11), Palette.accent, NSRect(x: 0, y: 3, width: width, height: 17), align: .center)
        chip.onTap = action
        parent.addSubview(chip)
        return chip
    }
}

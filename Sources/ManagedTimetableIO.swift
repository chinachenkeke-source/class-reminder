import Foundation

enum ManagedTimetableIO {
    private static let schoolHeader = ["班级", "星期", "节次", "开始时间", "结束时间", "科目", "任课老师", "周次"]

    static func read(_ url: URL, school: Bool, fallback: Timetable, name: String) throws -> ManagedTimetable {
        let bytes = try Data(contentsOf: url)
        if url.pathExtension.lowercased() == "json" {
            if school {
                let timetable = try JSONDecoder().decode(SchoolTimetable.self, from: bytes)
                guard !timetable.lessons.isEmpty, !timetable.classes.isEmpty,
                      timetable.lessons.allSatisfy({ valid($0.weekday, $0.start, $0.end, $0.klass, $0.subject) && timetable.classes.contains($0.klass) }) else {
                    throw CSVError(msg: "班级课表内容无效。")
                }
                return ManagedTimetable(id: UUID(), name: name, school: timetable)
            }
            let timetable = try JSONDecoder().decode(Timetable.self, from: bytes)
            guard !timetable.lessons.isEmpty,
                  timetable.lessons.allSatisfy({ valid($0.weekday, $0.start, $0.end, $0.klass, $0.subject) }) else {
                throw CSVError(msg: "个人课表内容无效。")
            }
            return ManagedTimetable(id: UUID(), name: name, personal: timetable)
        }
        let xlsx = url.pathExtension.lowercased() == "xlsx"
        let rows: [[String]]
        if xlsx && school {
            rows = try TimetableIO.withWorkbook(url) { root in
                let sheets = try TimetableIO.workbookSheets(in: root)
                let visible = sheets.filter { !$0.hidden && !["使用说明", "选项"].contains($0.name) }
                if let legacy = visible.first(where: { $0.name == "班级总课表" }) {
                    return try TimetableIO.workbookRows(root: root, sheets: [legacy]).first?.rows ?? []
                }
                let pages = try TimetableIO.workbookRows(root: root, sheets: visible)
                if let flat = pages.first(where: { $0.rows.first?.contains("班级") == true }) { return flat.rows }
                var combined = [schoolHeader]
                for page in pages {
                    guard let header = page.rows.first, schoolHeader.dropFirst().allSatisfy(header.contains) else {
                        if page.rows.allSatisfy({ $0.allSatisfy(\.isEmpty) }) { continue }
                        throw CSVError(msg: "工作表「\(page.name)」缺少课表表头。")
                    }
                    let columns = schoolHeader.dropFirst().compactMap { header.firstIndex(of: $0) }
                    for row in page.rows.dropFirst() where !row.allSatisfy(\.isEmpty) {
                        combined.append([page.name] + columns.map { row.indices.contains($0) ? row[$0] : "" })
                    }
                }
                return combined
            }
        } else if xlsx {
            rows = try TimetableIO.xlsxRows(url: url)
        } else {
            let text = bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF])
                ? String(data: bytes, encoding: .utf16) : TimetableIO.decode(bytes)
            guard let text else { throw CSVError(msg: "无法读取课表文字，请另存为 UTF-8 CSV。") }
            rows = TimetableIO.splitRows(text)
        }
        if school, xlsx, rows.first?.first?.contains("年") == true {
            return ManagedTimetable(id: UUID(), name: name, school: try SchoolIO.parse(url))
        }
        let header = rows.first ?? []
        guard !header.isEmpty else { throw CSVError(msg: "文件内没有课表。") }
        let first = rows.dropFirst().first ?? []
        func metadata(_ key: String) -> String? {
            guard let i = header.firstIndex(of: key), first.indices.contains(i), !first[i].isEmpty else { return nil }
            return first[i]
        }
        let anchor = metadata("学期首周周一") ?? fallback.weekAnchor ?? "2026-08-31"
        let count = metadata("学期周数").flatMap(Int.init) ?? fallback.semesterWeeks
        let odd = metadata("首周类型").map { $0 != "双周" } ?? fallback.anchorIsOdd
        if !school {
            var personal = fallback
            personal.lessons = try TimetableIO.parseRows(rows)
            guard !personal.lessons.contains(where: { $0.klass == "示例班级" || $0.subject == "示例科目" }) else {
                throw CSVError(msg: "请先把模板里的示例替换为实际课程。")
            }
            personal.skipDates = metadata("停课日期")?.components(separatedBy: CharacterSet(charactersIn: "、,，;； "))
            personal.startDate = metadata("开始日期")
            personal.endDate = metadata("结束日期")
            personal.weekAnchor = anchor
            personal.semesterWeeks = count
            personal.anchorIsOdd = odd
            return ManagedTimetable(id: UUID(), name: name, personal: personal)
        }
        let expected = schoolHeader
        guard expected.allSatisfy({ header.contains($0) }) else {
            throw CSVError(msg: "缺少班级课表表头，请使用班级模板。")
        }
        var classes: [String] = []
        let lessons = try rows.dropFirst().enumerated().compactMap { index, row -> SchoolLesson? in
            if row.allSatisfy(\.isEmpty) { return nil }
            func field(_ key: String) -> String {
                guard let i = header.firstIndex(of: key), row.indices.contains(i) else { return "" }
                return row[i].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let klass = SchoolIO.className(field("班级"))
            let subject = field("科目")
            let rawPeriod = field("节次")
            let period = Int(rawPeriod).map { "第\($0)节" } ?? rawPeriod
            guard let day = TimetableIO.weekday(field("星期")),
                  let start = TimetableIO.time(field("开始时间")), let end = TimetableIO.time(field("结束时间")),
                  valid(day, start, end, klass, subject), !period.isEmpty,
                  field("班级") != "示例班级", subject != "示例科目" else {
                throw CSVError(msg: "第 \(index + 2) 行课程信息不完整。")
            }
            let week = field("周次")
            guard ["", "每周", "all", "单周", "odd", "双周", "even"].contains(week) else {
                throw CSVError(msg: "第 \(index + 2) 行的周次应填每周、单周或双周。")
            }
            if !classes.contains(klass) { classes.append(klass) }
            return SchoolLesson(klass: klass, weekday: day, period: period, start: start, end: end,
                                subject: subject, teacher: field("任课老师"), weeks: TimetableIO.weeks(week).first ?? nil)
        }
        guard !lessons.isEmpty else { throw CSVError(msg: "文件内没有课程。") }
        let school = SchoolTimetable(effectiveFrom: metadata("开始日期") ?? anchor, classes: classes, lessons: lessons,
                                     weekAnchor: anchor, semesterWeeks: count, anchorIsOdd: odd,
                                     startDate: metadata("开始日期"), endDate: metadata("结束日期"))
        return ManagedTimetable(id: UUID(), name: name, school: school)
    }

    private static func valid(_ day: Int, _ start: String, _ end: String, _ klass: String, _ subject: String) -> Bool {
        (1...7).contains(day) && TimetableIO.time(start) == start && TimetableIO.time(end) == end &&
            start < end && !klass.isEmpty && !subject.isEmpty
    }

    static func export(_ profile: ManagedTimetable?, school: Bool, to url: URL, template: URL? = nil) throws {
        let templateName = school ? "班级课表空白模板" : "个人课表空白模板"
        guard let source = template ?? Bundle.main.url(forResource: templateName, withExtension: "xlsx") else {
            throw CSVError(msg: "应用中缺少「\(templateName)」。")
        }
        guard let profile else {
            try Data(contentsOf: source).write(to: url, options: .atomic)
            return
        }
        func week(_ value: String?) -> String { value == "odd" ? "单周" : value == "even" ? "双周" : "每周" }
        let sheets: [(name: String, rows: [[String]])]
        if let table = profile.school {
            sheets = table.classes.map { klass in
                let rows = table.lessons.filter { $0.klass == klass }.map { lesson in
                    [weekdayNames[lesson.weekday], lesson.period, lesson.start, lesson.end, lesson.subject,
                     lesson.teacher, week(lesson.weeks)]
                }
                return (klass, rows)
            }
        } else if let table = profile.personal {
            let rows = table.lessons.map { lesson in
                let period = lesson.period == 0 ? (lesson.start >= "17:00" ? "晚读" : "早读") : "第\(lesson.period)节"
                return [weekdayNames[lesson.weekday], period, lesson.start, lesson.end, lesson.klass,
                        lesson.subject, week(lesson.weeks)]
            }
            sheets = [("个人课表", rows)]
        } else {
            throw CSVError(msg: "此课表没有可导出的数据。")
        }
        try writeWorkbook(sheets, template: source, to: url)
    }

    // Fill the mobile template's course sheets while retaining its guide, styles and validation lists.
    private static func writeWorkbook(_ sheets: [(name: String, rows: [[String]])], template: URL, to url: URL) throws {
        guard let first = sheets.first else { throw CSVError(msg: "没有可导出的课程。") }
        let stage = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stage) }
        try TimetableIO.withWorkbook(template) { root in
            func read(_ name: String) throws -> String {
                try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            }
            func write(_ name: String, _ value: String) throws {
                try value.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
            func escape(_ value: String) -> String {
                value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            }
            let columns = Array("ABCDEFG")
            func sheetXML(_ base: String, rows: [[String]]) throws -> String {
                guard let headerEnd = base.range(of: "</row>"),
                      let dataEnd = base.range(of: "</sheetData>", range: headerEnd.upperBound..<base.endIndex) else {
                    throw CSVError(msg: "手机版模板的课程页结构无效。")
                }
                let contents = rows.enumerated().map { index, row in
                    let rowNumber = index + 2
                    let cells = row.enumerated().map { col, value in
                        #"<c r="\#(columns[col])\#(rowNumber)" t="inlineStr"><is><t xml:space="preserve">\#(escape(value))</t></is></c>"#
                    }.joined()
                    return #"<row r="\#(rowNumber)">\#(cells)</row>"#
                }.joined()
                var xml = base
                xml.replaceSubrange(headerEnd.upperBound..<dataEnd.lowerBound, with: contents)
                if rows.count + 1 > 501 { xml = xml.replacingOccurrences(of: "501\"", with: "\(rows.count + 1)\"") }
                return xml
            }
            let sheetPath = "xl/worksheets/sheet2.xml"
            let courseSheet = try read(sheetPath)
            try write(sheetPath, sheetXML(courseSheet, rows: first.rows))
            let workbookPath = "xl/workbook.xml"
            let relsPath = "xl/_rels/workbook.xml.rels"
            var workbook = try read(workbookPath)
            var rels = try read(relsPath)
            var types = try read("[Content_Types].xml")
            workbook = workbook.replacingOccurrences(of: #"name="示例班级""#, with: #"name="\#(escape(first.name))""#)
            for (index, sheet) in sheets.dropFirst().enumerated() {
                let number = index + 4
                let id = "rIdClass\(number)"
                let path = "xl/worksheets/sheet\(number).xml"
                try write(path, sheetXML(courseSheet, rows: sheet.rows))
                let element = #"<x:sheet name="\#(escape(sheet.name))" sheetId="\#(number)" r:id="\#(id)" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"/>"#
                guard let options = workbook.range(of: #"<x:sheet name="选项""#) else {
                    throw CSVError(msg: "手机版模板缺少选项页。")
                }
                workbook.insert(contentsOf: element, at: options.lowerBound)
                rels = rels.replacingOccurrences(of: "</Relationships>", with: #"<Relationship Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="/\#(path)" Id="\#(id)"/></Relationships>"#)
                types = types.replacingOccurrences(of: "</Types>", with: #"<Override PartName="/\#(path)" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>"#)
            }
            try write(workbookPath, workbook)
            try write(relsPath, rels)
            try write("[Content_Types].xml", types)
            let archive = stage.appendingPathComponent("table.xlsx")
            let zip = Process()
            zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            zip.currentDirectoryURL = root
            zip.arguments = ["-q", "-r", archive.path, "[Content_Types].xml", "_rels", "xl"]
            try zip.run()
            zip.waitUntilExit()
            guard zip.terminationStatus == 0 else { throw CSVError(msg: "无法生成 Excel 文件。") }
            try Data(contentsOf: archive).write(to: url, options: .atomic)
        }
    }
}

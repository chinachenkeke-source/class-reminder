import AppKit
import UserNotifications
import UniformTypeIdentifiers
import WidgetKit

// MARK: - 数据模型

struct Lesson: Codable {
    var weekday: Int          // 1=周一 ... 7=周日
    var period: Int           // 0=早读/晚读，1..13=第N节
    var start: String         // "16:15"
    var end: String
    var klass: String
    var subject: String
    var weeks: String?        // "odd" 单周 / "even" 双周 / nil 每周
    var calendarMark: String?
}

struct Timetable: Codable {
    var startDate: String?
    var endDate: String?
    var note: String?
    var leadMinutes: Int?
    var skipDates: [String]?
    var weekAnchor: String?
    var anchorIsOdd: Bool?
    var semesterWeeks: Int?     // 一学期几周（默认 22）
    var lessons: [Lesson]
}

final class CalendarCountBadge: NSView {
    let number: Int
    let fill: NSColor
    let ink: NSColor

    init(frame: NSRect, number: Int, fill: NSColor, ink: NSColor) {
        self.number = number
        self.fill = fill
        self.ink = ink
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError("CalendarCountBadge does not support decoding") }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        fill.setFill()
        NSBezierPath(ovalIn: bounds).fill()
        let text = "\(number)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold),
            .foregroundColor: ink
        ]
        let size = text.size(withAttributes: attributes)
        let rect = NSRect(x: (bounds.width - size.width) / 2,
                          y: (bounds.height - size.height) / 2,
                          width: size.width, height: size.height)
        text.draw(in: rect, withAttributes: attributes)
    }
}

// MARK: - 工具

let fm = FileManager.default
let supportDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("ClassReminder", isDirectory: true)
let tableURL = supportDir.appendingPathComponent("timetable.json")
let logURL = fm.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/ClassReminder.log")

// MARK: 在线神经网络语音（edge-tts）；断网或缺失时回退系统 say
let ttsVoiceName = "zh-CN-XiaoxiaoNeural"   // 晓晓：温暖女声
let ttsRate = "-5%"                          // 略放慢，听感更自然
let ttsPythonURL = supportDir.appendingPathComponent("tts-venv/bin/python")

func log(_ s: String) {
    let df = DateFormatter()
    df.dateFormat = "MM-dd HH:mm:ss"
    let line = "[\(df.string(from: Date()))] \(s)\n"
    if let d = line.data(using: .utf8) {
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write(d); try? h.close()
        } else {
            try? d.write(to: logURL)
        }
    }
}

func minutes(_ hm: String) -> Int? {
    let p = hm.split(separator: ":")
    guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return nil }
    return h * 60 + m
}

func twoDigits(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }

func weekdayNumber(_ d: Date) -> Int {
    let wd = Calendar.current.component(.weekday, from: d)
    return wd == 1 ? 7 : wd - 1
}

func dateKey(_ d: Date) -> String {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
    return "\(c.year!)-\(twoDigits(c.month!))-\(twoDigits(c.day!))"
}

func parseDate(_ s: String) -> Date? {
    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd"
    df.timeZone = .current
    return df.date(from: s)
}

func spoken(_ s: String) -> String {
    let map: [Character: String] = ["1": "一", "2": "二", "3": "三", "4": "四",
                                    "5": "五", "6": "六", "7": "七", "8": "八",
                                    "9": "九", "0": "零"]
    var out = ""
    for ch in s { out += map[ch] ?? String(ch) }
    return out
}

/// "11:25" → "11点25分"
func spokenTime(_ hm: String) -> String {
    let p = hm.split(separator: ":")
    guard p.count == 2 else { return hm }
    let h = Int(p[0]) ?? 0
    let m = Int(p[1]) ?? 0
    return m == 0 ? "\(h)点" : "\(h)点\(m)分"
}

func monthDay(_ d: Date) -> String {
    let c = Calendar.current.dateComponents([.month, .day], from: d)
    return "\(c.month!)月\(c.day!)日"
}

let weekdayNames = ["", "周一", "周二", "周三", "周四", "周五", "周六", "周日"]

// 配色
func dyn(_ light: NSColor, _ dark: NSColor) -> NSColor {
    NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark ? dark : light
    }
}

enum Palette {
    static let accent = NSColor(srgbRed: 0.31, green: 0.42, blue: 0.86, alpha: 1)
    static let accent2 = NSColor(srgbRed: 0.43, green: 0.60, blue: 0.94, alpha: 1)
    static let amber = NSColor(srgbRed: 0.20, green: 0.57, blue: 0.61, alpha: 1)
    static let amber2 = NSColor(srgbRed: 0.38, green: 0.72, blue: 0.72, alpha: 1)
    static let todayAccent = NSColor(srgbRed: 0.76, green: 0.42, blue: 0.22, alpha: 1)
    static let regular = NSColor(srgbRed: 0.90, green: 0.28, blue: 0.30, alpha: 1)   // 正课（历史/科学）

    static let todayCard = dyn(NSColor(srgbRed: 1.00, green: 0.86, blue: 0.72, alpha: 0.83),
                               NSColor(srgbRed: 0.38, green: 0.25, blue: 0.19, alpha: 0.82))
    static let tomorrowCard = dyn(NSColor(srgbRed: 0.77, green: 0.96, blue: 0.91, alpha: 0.72),
                                  NSColor(srgbRed: 0.13, green: 0.33, blue: 0.32, alpha: 0.82))
    static let todayBorder = dyn(NSColor(srgbRed: 1.00, green: 0.95, blue: 0.85, alpha: 0.95),
                                 NSColor(srgbRed: 0.90, green: 0.60, blue: 0.40, alpha: 0.38))
    static let tomorrowBorder = dyn(NSColor(srgbRed: 0.94, green: 1.00, blue: 0.98, alpha: 0.9),
                                    NSColor(srgbRed: 0.47, green: 0.83, blue: 0.77, alpha: 0.38))
}


// MARK: - 农历 / 节气（万年历用）

enum Lunar {
    static let cal = Calendar(identifier: .chinese)
    static let monthNames = ["正", "二", "三", "四", "五", "六", "七", "八", "九", "十", "冬", "腊"]
    static let digits = ["", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]

    /// 农历日：初一…三十
    static func dayName(_ d: Int) -> String {
        switch d {
        case 1...10: return "初" + digits[d]
        case 11...19: return "十" + digits[d - 10]
        case 20: return "二十"
        case 21...29: return "廿" + digits[d - 20]
        case 30: return "三十"
        default: return ""
        }
    }

    /// 格子里的第二行：节气 > 月初（月份）> 农历日
    static func cellText(_ date: Date) -> String {
        if let term = SolarTerm.name(on: date) { return term }
        let c = cal.dateComponents([.month, .day], from: date)
        guard let m = c.month, let d = c.day, (1...12).contains(m) else { return "" }
        if d == 1 { return monthNames[m - 1] + "月" }
        return dayName(d)
    }
}

enum SolarTerm {
    // 小寒、大寒、立春、雨水、惊蛰、春分、清明、谷雨、立夏、小满、芒种、夏至、
    // 小暑、大暑、立秋、处暑、白露、秋分、寒露、霜降、立冬、小雪、大雪、冬至
    static let names = ["小寒", "大寒", "立春", "雨水", "惊蛰", "春分", "清明", "谷雨",
                        "立夏", "小满", "芒种", "夏至", "小暑", "大暑", "立秋", "处暑",
                        "白露", "秋分", "寒露", "霜降", "立冬", "小雪", "大雪", "冬至"]
    static let info: [Int] = [0, 21208, 42467, 63836, 85337, 107014, 128867, 150921,
                              173149, 195551, 218072, 240693, 263343, 285989, 308563,
                              331033, 353350, 375494, 397447, 419210, 440795, 462224,
                              483532, 504758]

    /// 某个节气在当年的日期（经典 1900 基准算法，1900–2100 可用）
    static func date(year: Int, index: Int) -> Date? {
        let base = DateComponents(calendar: Calendar(identifier: .gregorian),
                                  year: 1900, month: 1, day: 6, hour: 2, minute: 5).date!
        let ms = 31556925974.7 * Double(year - 1900) + Double(info[index]) * 60000
        return base.addingTimeInterval(ms / 1000)
    }

    /// 这一天是不是节气（覆盖前一年到后一年，避免时区/边界问题）
    static func name(on day: Date) -> String? {
        let cal = Calendar(identifier: .gregorian)
        let y = cal.component(.year, from: day)
        let md = (cal.component(.month, from: day), cal.component(.day, from: day))
        for yy in [y] {
            for (i, _) in names.enumerated() {
                guard let d = date(year: yy, index: i) else { continue }
                let m2 = (cal.component(.month, from: d), cal.component(.day, from: d))
                if m2 == md { return names[i] }
            }
        }
        return nil
    }
}

// MARK: - 课表视图

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// Path from the mobile app's today_return.svg, tinted to indicate whether a return is available.
final class TodayReturnIcon: FlippedView {
    var tint: NSColor = .white
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: 18.5, y: 6.5))
        arrow.line(to: NSPoint(x: 11.3, y: 6.5))
        arrow.curve(to: NSPoint(x: 3.4, y: 13.5), controlPoint1: NSPoint(x: 6.4, y: 6.5), controlPoint2: NSPoint(x: 3.4, y: 9.2))
        arrow.curve(to: NSPoint(x: 10.4, y: 20.3), controlPoint1: NSPoint(x: 3.4, y: 17.7), controlPoint2: NSPoint(x: 6.1, y: 20.3))
        arrow.line(to: NSPoint(x: 12.4, y: 20.3))
        arrow.move(to: NSPoint(x: 15.3, y: 3.4))
        arrow.line(to: NSPoint(x: 19.1, y: 6.5))
        arrow.line(to: NSPoint(x: 15.3, y: 9.7))
        arrow.lineWidth = 2.4
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        let transform = AffineTransform(scaleByX: bounds.width / 24, byY: bounds.height / 24)
        tint.setStroke()
        arrow.transform(using: transform)
        arrow.stroke()
    }
}

class Chip: FlippedView {
    var onTap: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onTap?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

final class ScheduleView: FlippedView {

    static let W: CGFloat = 400
    static var panelHeight: CGFloat { min(700, (NSScreen.main?.visibleFrame.height ?? 800) - 56) }
    let pad: CGFloat = 20
    weak var owner: AppDelegate?
    let displayNow: Date
    let navigationMode: AppDelegate.ViewMode
    let navigationSchoolTab: Bool
    var schoolTimeKey = ""
    private var scheduleBodyStart: CGFloat = 0

    init(owner: AppDelegate, now: Date = Date()) {
        self.owner = owner
        self.displayNow = now
        self.navigationMode = owner.viewMode
        self.navigationSchoolTab = owner.managementSchool
        super.init(frame: NSRect(x: 0, y: 0, width: ScheduleView.W, height: 600))
        wantsLayer = true
        let background = CAGradientLayer()
        background.colors = [
            dyn(NSColor(srgbRed: 0.94, green: 0.94, blue: 0.99, alpha: 1),
                NSColor(srgbRed: 0.11, green: 0.13, blue: 0.20, alpha: 1)).cgColor,
            dyn(NSColor(srgbRed: 0.90, green: 0.95, blue: 0.98, alpha: 1),
                NSColor(srgbRed: 0.10, green: 0.18, blue: 0.23, alpha: 1)).cgColor
        ]
        background.startPoint = CGPoint(x: 0, y: 0)
        background.endPoint = CGPoint(x: 1, y: 1)
        background.frame = bounds
        background.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(background)

        let blur = NSVisualEffectView(frame: bounds)
        blur.material = .popover
        blur.blendingMode = .withinWindow
        blur.state = .active
        blur.alphaValue = 0.12
        blur.autoresizingMask = [.width, .height]
        addSubview(blur)
        build()
        if owner.viewMode == .schedule { fitPersonalSchedule() }
        // 柔和的色光透过半透明卡片，形成玻璃层次。
        for (frame, color) in [
            (NSRect(x: -110, y: bounds.height - 365, width: 350, height: 350),
             NSColor(srgbRed: 0.61, green: 0.59, blue: 0.99, alpha: 0.30)),
            (NSRect(x: 175, y: 120, width: 340, height: 340),
             NSColor(srgbRed: 0.46, green: 0.83, blue: 0.84, alpha: 0.28))
        ] {
            let glow = CAGradientLayer()
            glow.type = .radial
            glow.colors = [color.cgColor, color.withAlphaComponent(0).cgColor]
            glow.startPoint = CGPoint(x: 0.5, y: 0.5)
            glow.endPoint = CGPoint(x: 1, y: 1)
            glow.frame = frame
            layer?.insertSublayer(glow, above: background)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: 小工具

    // 主页面共用固定外框；课量变化只影响列表内部滚动。
    private func fitPersonalSchedule() {
        let height = Self.panelHeight
        let body = FlippedView(frame: NSRect(x: 0, y: 0, width: Self.W, height: frame.height - scheduleBodyStart))
        for view in subviews where view.frame.minY >= scheduleBodyStart {
            let origin = view.frame.origin
            view.removeFromSuperview()
            view.setFrameOrigin(NSPoint(x: origin.x, y: origin.y - scheduleBodyStart))
            body.addSubview(view)
        }
        let scroll = NSScrollView(frame: NSRect(x: 0, y: scheduleBodyStart, width: Self.W,
                                                height: height - scheduleBodyStart - pad))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = body
        addSubview(scroll)
        setFrameSize(NSSize(width: Self.W, height: height))
    }

    @discardableResult
    func label(_ parent: NSView, _ s: String, _ font: NSFont, _ color: NSColor,
                       _ rect: NSRect, align: NSTextAlignment = .left) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        t.font = font
        t.textColor = color
        t.frame = rect
        t.alignment = align
        t.lineBreakMode = .byTruncatingTail
        t.isBezeled = false
        t.drawsBackground = false
        parent.addSubview(t)
        return t
    }

    private func card(_ rect: NSRect, _ color: NSColor, radius: CGFloat = 12,
                      border: NSColor? = nil) -> FlippedView {
        let v = FlippedView(frame: rect)
        v.wantsLayer = true
        v.layer?.backgroundColor = color.cgColor
        v.layer?.cornerRadius = radius
        v.layer?.cornerCurve = .continuous
        v.layer?.shadowColor = NSColor.black.cgColor
        v.layer?.shadowOpacity = 0.08
        v.layer?.shadowRadius = 16
        v.layer?.shadowOffset = CGSize(width: 0, height: -5)
        if let b = border {
            v.layer?.borderWidth = 1
            v.layer?.borderColor = b.cgColor
        }
        let sheen = CAGradientLayer()
        sheen.colors = [NSColor.white.withAlphaComponent(0.26).cgColor,
                        NSColor.white.withAlphaComponent(0).cgColor]
        sheen.startPoint = CGPoint(x: 0, y: 0)
        sheen.endPoint = CGPoint(x: 1, y: 1)
        sheen.frame = v.bounds
        sheen.cornerRadius = radius
        v.layer?.insertSublayer(sheen, at: 0)
        let glass = NSVisualEffectView(frame: v.bounds)
        glass.material = .popover
        glass.blendingMode = .withinWindow
        glass.state = .active
        glass.alphaValue = 0.16
        glass.autoresizingMask = [.width, .height]
        v.addSubview(glass)
        addSubview(v)
        return v
    }

    private func pill(_ parent: NSView, _ s: String, _ bg: NSColor, _ fg: NSColor,
                      rect: NSRect, fontSize: CGFloat = 11) -> NSView {
        let f = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let w = (s as NSString).size(withAttributes: [.font: f]).width.rounded(.up) + 16
        let v = FlippedView(frame: NSRect(x: rect.minX, y: rect.minY, width: w, height: rect.height))
        v.wantsLayer = true
        v.layer?.backgroundColor = bg.cgColor
        v.layer?.cornerRadius = rect.height / 2
        parent.addSubview(v)
        label(v, s, f, fg, NSRect(x: 0, y: (rect.height - 14) / 2, width: w, height: 14), align: .center)
        return v
    }

    @discardableResult
    func menuChip(_ title: String, symbol: String?, rect: NSRect,
                          primary: Bool = false, returnAtCurrent: Bool? = nil, action: @escaping () -> Void) -> Chip {
        let b = Chip(frame: rect)
        b.wantsLayer = true
        b.layer?.cornerRadius = rect.height / 2
        b.layer?.cornerCurve = .continuous
        b.layer?.backgroundColor = primary ? Palette.accent.cgColor
            : dyn(NSColor.white.withAlphaComponent(0.52),
                  NSColor.white.withAlphaComponent(0.12)).cgColor
        b.layer?.borderWidth = 1
        b.layer?.borderColor = dyn(NSColor.white.withAlphaComponent(0.76),
                                   NSColor.white.withAlphaComponent(0.18)).cgColor
        b.layer?.shadowColor = NSColor.black.cgColor
        b.layer?.shadowOpacity = 0.06
        b.layer?.shadowRadius = 8
        b.layer?.shadowOffset = CGSize(width: 0, height: -3)
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            let icon = NSImageView(frame: NSRect(x: 12, y: (rect.height - 15) / 2, width: 15, height: 15))
            icon.image = image
            icon.contentTintColor = primary ? .white : .secondaryLabelColor
            b.addSubview(icon)
        }
        let font = NSFont.systemFont(ofSize: 12.5, weight: primary ? .semibold : .medium)
        if let returnAtCurrent {
            // Match the mobile button colors and only show the arrow when there is a date to return from.
            let blue = NSColor(srgbRed: 66.0 / 255, green: 104.0 / 255, blue: 201.0 / 255, alpha: 1)
            let lightBlue = NSColor(srgbRed: 232.0 / 255, green: 237.0 / 255, blue: 247.0 / 255, alpha: 1)
            b.layer?.backgroundColor = (returnAtCurrent ? lightBlue : blue).cgColor
            b.layer?.borderWidth = 0
            let caption = NSTextField(labelWithString: title)
            caption.font = font
            caption.textColor = returnAtCurrent ? blue : .white
            caption.lineBreakMode = .byClipping
            caption.usesSingleLineMode = true
            caption.sizeToFit()
            let iconSize: CGFloat = 15
            let gap: CGFloat = 4
            let iconSpace = returnAtCurrent ? 0 : iconSize + gap
            let x = (rect.width - iconSpace - caption.frame.width) / 2
            if !returnAtCurrent {
                let icon = TodayReturnIcon(frame: NSRect(x: x, y: (rect.height - iconSize) / 2, width: iconSize, height: iconSize))
                b.addSubview(icon)
            }
            caption.setFrameOrigin(NSPoint(x: x + iconSpace, y: (rect.height - caption.frame.height) / 2))
            b.addSubview(caption)
        } else {
            let offset: CGFloat = symbol == nil ? 0 : 32
            label(b, title, font, primary ? .white : .labelColor,
                  NSRect(x: offset, y: (rect.height - 17) / 2, width: rect.width - offset, height: 17),
                  align: symbol == nil ? .center : .left)
        }
        b.onTap = action
        addSubview(b)
        return b
    }

    func backChip(panelHeight: CGFloat, action: @escaping () -> Void) {
        let buttonFrame = NSRect(x: pad, y: panelHeight - pad - 28, width: 88, height: 28)
        menuChip("‹ 返回", symbol: nil, rect: buttonFrame, action: action)
        subviews.last?.identifier = NSUserInterfaceItemIdentifier("panel-back")
    }

    // MARK: 构建

    private func build() {
        switch owner?.viewMode ?? .schedule {
        case .school, .schoolCalendar: buildSchool()
        case .calendar: buildCalendar()
        case .settings: buildSettings()
        case .timetables: buildTimetableManagement()
        case .timetableDetail: buildManagedDetail()
        case .timetableTermSettings: buildManagedTermSettings()
        case .schedule: buildSchedule()
        }
    }

    private func buildPersonalHeader(_ owner: AppDelegate, now: Date, showsCalendar: Bool) -> CGFloat {
        var y: CGFloat = pad

        menuChip("我的课表", symbol: nil, rect: NSRect(x: pad, y: y, width: 176, height: 30), primary: true) { [weak owner] in
            if showsCalendar { owner?.closeCalendar() }
        }
        menuChip("班级课表", symbol: nil, rect: NSRect(x: 204, y: y, width: 176, height: 30)) {
            [weak owner] in owner?.viewMode = .school; owner?.refreshPopover()
        }
        y += 42

        // 顶栏：日期、周次和两个明确的导航入口
        label(self, "课表", .systemFont(ofSize: 20, weight: .bold), .labelColor,
              NSRect(x: pad, y: y, width: 100, height: 26))
        let termLabel = owner.personalTermStatus(on: now)
            ?? "第\(owner.weekIndex(now))周 \(owner.isOddWeek(now) ? "单周" : "双周")"
        label(self, "\(monthDay(now)) · \(weekdayNames[weekdayNumber(now)])  ·  \(termLabel)",
              .systemFont(ofSize: 11.5), .secondaryLabelColor,
              NSRect(x: pad, y: y + 28, width: 266, height: 16))
        menuChip("日历", symbol: nil, rect: NSRect(x: 275, y: y + 5, width: 54, height: 28), primary: showsCalendar) { [weak owner] in
            if showsCalendar { owner?.closeCalendar() }
            else { owner?.openCalendar() }
        }
        menuChip("设置", symbol: nil, rect: NSRect(x: 333, y: y + 5, width: 47, height: 28)) {
            [weak owner] in owner?.openSettings()
        }
        return y + 58
    }

    private func buildSchedule() {
        guard let owner else { return }
        let now = displayNow
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now)!
        var y = buildPersonalHeader(owner, now: now, showsCalendar: false)

        // ── 下一节大卡
        let cardH: CGFloat = 120
        let nextCard = card(NSRect(x: pad, y: y, width: ScheduleView.W - pad * 2, height: cardH),
                            NSColor(srgbRed: 0.22, green: 0.31, blue: 0.63, alpha: 0.94),
                            radius: 18, border: NSColor.white.withAlphaComponent(0.35))
        let heroGradient = CAGradientLayer()
        heroGradient.frame = nextCard.bounds
        heroGradient.colors = [
            NSColor(srgbRed: 0.18, green: 0.25, blue: 0.55, alpha: 1).cgColor,
            NSColor(srgbRed: 0.32, green: 0.44, blue: 0.77, alpha: 1).cgColor
        ]
        heroGradient.startPoint = CGPoint(x: 0, y: 1)
        heroGradient.endPoint = CGPoint(x: 1, y: 0)
        heroGradient.cornerRadius = 18
        heroGradient.cornerCurve = .continuous
        nextCard.layer?.insertSublayer(heroGradient, at: 0)

        if let (l, date) = owner.nextLesson(after: now) {
            let sameDay = cal.isDate(date, inSameDayAs: now)
            let isTmr = cal.isDate(date, inSameDayAs: tomorrow)
            let lead = owner.leadMinutes
            let where_ = sameDay ? "今天" : (isTmr ? "明天" : weekdayNames[weekdayNumber(date)])

            label(nextCard, "下一节 · \(where_)", .systemFont(ofSize: 11.5, weight: .semibold),
                  NSColor.white.withAlphaComponent(0.76), NSRect(x: 22, y: 17, width: 200, height: 15))
            label(nextCard, l.start, .monospacedDigitSystemFont(ofSize: 37, weight: .semibold), .white,
                  NSRect(x: 21, y: 39, width: 170, height: 46))
            label(nextCard, "\(l.klass) · \(l.subject)", .systemFont(ofSize: 14.5, weight: .medium),
                  .white, NSRect(x: 23, y: 91, width: 205, height: 19))

            let m = minutes(l.start) ?? 0
            let start = cal.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: date) ?? date
            let minsLeft = Int(start.timeIntervalSince(now) / 60)
            let cd: String
            if minsLeft < 0 { cd = "进行中" }
            else if minsLeft >= 1440 { cd = "还有 \(minsLeft / 1440) 天" }
            else if minsLeft >= 60 {
                cd = minsLeft % 60 == 0 ? "还有 \(minsLeft / 60) 小时"
                                        : "还有 \(minsLeft / 60) 小时 \(minsLeft % 60) 分"
            } else { cd = "还有 \(minsLeft) 分钟" }

            let countdown = pill(nextCard, cd, NSColor.white.withAlphaComponent(0.19), .white,
                                 rect: NSRect(x: 0, y: 15, width: 0, height: 25), fontSize: 11.5)
            countdown.frame.origin.x = nextCard.frame.width - countdown.frame.width - 18
            let remindAt = max(0, m - lead)
            label(nextCard, "\(twoDigits(remindAt / 60)):\(twoDigits(remindAt % 60)) 提醒",
                  .systemFont(ofSize: 12, weight: .semibold),
                  NSColor.white.withAlphaComponent(0.85),
                  NSRect(x: nextCard.frame.width - 175, y: 54, width: 153, height: 15), align: .right)
            let detail = l.period > 0 ? "\(l.start)–\(l.end) · 第\(l.period)节"
                                      : "\(l.start)–\(l.end)"
            label(nextCard, detail, .systemFont(ofSize: 11.5),
                  NSColor.white.withAlphaComponent(0.73),
                  NSRect(x: nextCard.frame.width - 175, y: 94, width: 153, height: 15), align: .right)
        } else {
            let status = owner.personalTermStatus(on: now)
            label(nextCard, status ?? "近期没有课程", .systemFont(ofSize: 17, weight: .semibold), .white,
                  NSRect(x: 18, y: 42, width: 280, height: 24))
            if cal.startOfDay(for: now) < owner.personalTermStart {
                label(nextCard, "\(dateKey(owner.personalTermStart)) 开始", .systemFont(ofSize: 12),
                      .white.withAlphaComponent(0.8), NSRect(x: 18, y: 72, width: 280, height: 18))
            }
        }
        y += cardH + 18

        // ── 今天
        scheduleBodyStart = y
        y = section(self, title: "今天", sub: "\(weekdayNames[weekdayNumber(now)]) · \(monthDay(now))",
                    lessons: owner.lessonsOn(date: now), isToday: true,
                    cardColor: Palette.todayCard, border: Palette.todayBorder,
                    tint: Palette.todayAccent, empty: owner.personalTermStatus(on: now) ?? "今天已经没课了", y: y, now: now)

        y += 14

        // ── 明天
        y = section(self, title: "明天", sub: "\(weekdayNames[weekdayNumber(tomorrow)]) · \(monthDay(tomorrow))",
                    lessons: owner.lessonsOn(date: tomorrow), isToday: false,
                    cardColor: Palette.tomorrowCard, border: Palette.tomorrowBorder,
                    tint: Palette.amber, empty: owner.personalTermStatus(on: tomorrow) ?? "明天没课", y: y, now: now)

        y += 16

        setFrameSize(NSSize(width: ScheduleView.W, height: y))
    }

    // MARK: 设置

    private func buildSettings() {
        guard let owner = owner else { return }
        var y: CGFloat = 14

        label(self, "设置", .systemFont(ofSize: 20, weight: .bold), .labelColor,
              NSRect(x: pad, y: y - 4, width: 120, height: 26))
        y += 34

        label(self, "课前提醒", .systemFont(ofSize: 13, weight: .semibold), .labelColor,
              NSRect(x: pad, y: y + 8, width: 90, height: 18))
        let leadChip = Chip(frame: NSRect(x: 283, y: y + 1, width: 97, height: 30))
        leadChip.wantsLayer = true
        leadChip.layer?.cornerRadius = 15
        leadChip.layer?.cornerCurve = .continuous
        leadChip.layer?.backgroundColor = dyn(NSColor.white.withAlphaComponent(0.55),
                                              NSColor.white.withAlphaComponent(0.12)).cgColor
        leadChip.layer?.borderWidth = 1
        leadChip.layer?.borderColor = dyn(NSColor.white.withAlphaComponent(0.78),
                                          NSColor.white.withAlphaComponent(0.18)).cgColor
        label(leadChip, "\(owner.leadMinutes) 分钟", .systemFont(ofSize: 12, weight: .medium), .labelColor,
              NSRect(x: 7, y: 6, width: 66, height: 18), align: .center)
        let chevron = NSImageView(frame: NSRect(x: 74, y: 10, width: 10, height: 10))
        chevron.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .medium))
        chevron.contentTintColor = .secondaryLabelColor
        leadChip.addSubview(chevron)
        leadChip.setAccessibilityLabel("课前提醒，提前 \(owner.leadMinutes) 分钟")
        leadChip.onTap = { [weak owner, weak leadChip] in
            guard let owner, let leadChip else { return }
            owner.showLeadMenu(from: leadChip)
        }
        addSubview(leadChip)
        y += 43

        menuChip("测试提醒", symbol: "bell", rect: NSRect(x: pad, y: y, width: 174, height: 30)) { [weak owner] in
            owner?.testAlert()
        }
        menuChip("切换单双周", symbol: "arrow.left.arrow.right", rect: NSRect(x: pad + 186, y: y, width: 174, height: 30)) { [weak owner] in
            owner?.toggleWeek()
        }
        y += 44

        func rowLabel(_ text: String, _ sub: String, _ y: CGFloat) {
            label(self, text, .systemFont(ofSize: 13, weight: .semibold), .labelColor,
                  NSRect(x: pad, y: y, width: 90, height: 18))
            label(self, sub, .systemFont(ofSize: 10.5), .tertiaryLabelColor,
                  NSRect(x: pad, y: y + 17, width: 150, height: 14))
        }

        func stepper(_ y: CGFloat, _ value: String, _ minus: @escaping () -> Void,
                     _ plus: @escaping () -> Void, canMinus: Bool = true, canPlus: Bool = true,
                     width: CGFloat = 168) {
            let x = ScheduleView.W - pad - width
            let h: CGFloat = 28
            for (i, item) in [("‹", minus, canMinus, 0), (value, {}, true, 1), ("›", plus, canPlus, 2)].enumerated() {
                let w: CGFloat = i == 1 ? width - 60 : 28
                let cx = x + (i == 0 ? 0 : (i == 1 ? 30 : width - 28))
                let chip = Chip(frame: NSRect(x: cx, y: y, width: w, height: h))
                chip.wantsLayer = true
                chip.layer?.cornerRadius = 8
                chip.layer?.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(i == 1 ? 0.08 : 0.14).cgColor
                let enabled = i == 0 ? canMinus : (i == 2 ? canPlus : false)
                let color: NSColor = i == 1 ? .labelColor
                    : (enabled ? .labelColor : NSColor.tertiaryLabelColor)
                label(chip, item.0, .systemFont(ofSize: i == 1 ? 13 : 15,
                                                weight: i == 1 ? .semibold : .medium),
                      color,
                      NSRect(x: 0, y: 5, width: w, height: 18), align: .center)
                if enabled { chip.onTap = item.1 }
                addSubview(chip)
            }
        }

        // 学期开始
        rowLabel("学期开始", "第 1 周的周一", y)
        stepper(y, dateKey(owner.semesterStart), { [weak owner] in owner?.setSemesterStart(shiftWeeks: -1) },
                { [weak owner] in owner?.setSemesterStart(shiftWeeks: 1) })
        y += 44

        // 学期周数
        let weeks = owner.semesterWeeks
        rowLabel("学期周数", "日历只显示这段", y)
        stepper(y, "\(weeks) 周", { [weak owner] in owner?.setSemesterWeeks(weeks - 1) },
                { [weak owner] in owner?.setSemesterWeeks(weeks + 1) },
                canMinus: weeks > 1, canPlus: weeks < 30)
        y += 44

        // 第 1 周是单周还是双周
        rowLabel("第 1 周", "单双周从这周起算", y)
        let segX = ScheduleView.W - pad - 168
        for (i, item) in [("单周", true), ("双周", false)].enumerated() {
            let isOn = (owner.table.anchorIsOdd ?? true) == item.1
            let w: CGFloat = 80
            let chip = Chip(frame: NSRect(x: segX + (i == 0 ? 0 : 84), y: y, width: w, height: 28))
            chip.wantsLayer = true
            chip.layer?.cornerRadius = 8
            chip.layer?.backgroundColor = isOn ? Palette.accent.cgColor
                : NSColor.secondaryLabelColor.withAlphaComponent(0.1).cgColor
            label(chip, item.0, .systemFont(ofSize: 13, weight: isOn ? .bold : .medium),
                  isOn ? .white : .secondaryLabelColor,
                  NSRect(x: 0, y: 5, width: w, height: 18), align: .center)
            if !isOn { chip.onTap = { [weak owner] in owner?.setAnchorOdd(item.1) } }
            addSubview(chip)
        }
        y += 46

        menuChip("课表管理", symbol: "folder", rect: NSRect(x: pad, y: y, width: ScheduleView.W - pad * 2, height: 34)) { [weak owner] in
            owner?.openTimetableManagement()
        }
        y += 46

        // 说明
        let note = card(NSRect(x: pad, y: y, width: ScheduleView.W - pad * 2, height: 76),
                        Palette.todayCard, radius: 12, border: Palette.todayBorder)
        label(note, "学期范围：", .systemFont(ofSize: 11.5, weight: .semibold), .secondaryLabelColor,
              NSRect(x: 14, y: 12, width: 80, height: 16))
        label(note, "\(dateKey(owner.semesterStart))  起 \(weeks) 周", .systemFont(ofSize: 12),
              .labelColor, NSRect(x: 90, y: 12, width: 240, height: 16))
        label(note, "到 \(dateKey(owner.semesterEnd)) 结束", .systemFont(ofSize: 11.5),
              .secondaryLabelColor, NSRect(x: 14, y: 32, width: 300, height: 16))
        label(note, "日历只用这段，改完立刻生效", .systemFont(ofSize: 11),
              .tertiaryLabelColor, NSRect(x: 14, y: 50, width: 300, height: 14))
        y += 76 + 14

        y += 28 + pad
        backChip(panelHeight: y) { [weak owner] in owner?.closeSettings() }

        setFrameSize(NSSize(width: ScheduleView.W, height: y))
    }

    // MARK: 日历

    private func monthTitle(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: d)
        return "\(c.year!)年\(c.month!)月"
    }

    private func buildCalendar() {
        guard let owner = owner else { return }
        let cal = Calendar.current
        let now = displayNow
        let contentStart = buildPersonalHeader(owner, now: now, showsCalendar: true)
        var y = contentStart

        func navChip(_ rect: NSRect, _ text: String, _ font: NSFont,
                     enabled: Bool = true, fill: NSColor? = nil, fg: NSColor = .secondaryLabelColor,
                     _ action: @escaping () -> Void) {
            let chip = Chip(frame: rect)
            chip.wantsLayer = true
            chip.layer?.cornerRadius = 8
            chip.layer?.backgroundColor = (fill ?? NSColor.secondaryLabelColor.withAlphaComponent(0.12)).cgColor
            label(chip, text, font, enabled ? fg : NSColor.tertiaryLabelColor,
                  NSRect(x: 0, y: (rect.height - 16) / 2, width: rect.width, height: 16), align: .center)
            if enabled { chip.onTap = action }
            addSubview(chip)
        }

        // ── 顶部：‹ 2026年11月 ›     今天
        let calYear = cal.component(.year, from: owner.calMonth)
        let canPrev = calYear > 1900
        let canNext = calYear < 2100
        navChip(NSRect(x: pad, y: y, width: 30, height: 26), "‹",
                .systemFont(ofSize: 15, weight: .semibold), enabled: canPrev) { [weak owner] in owner?.calShift(-1) }
        navChip(NSRect(x: pad + 34, y: y, width: 30, height: 26), "›",
                .systemFont(ofSize: 15, weight: .semibold), enabled: canNext) { [weak owner] in owner?.calShift(1) }

        label(self, monthTitle(owner.calMonth), .systemFont(ofSize: 17, weight: .bold), .labelColor,
              NSRect(x: pad + 74, y: y + 2, width: 170, height: 22))
        let showsToday = cal.isDate(owner.calSelected, inSameDayAs: now) && cal.isDate(owner.calMonth, equalTo: now, toGranularity: .month)
        menuChip("今天", symbol: nil, rect: NSRect(x: ScheduleView.W - pad - 60, y: y, width: 60, height: 26),
                 returnAtCurrent: showsToday) { [weak owner] in owner?.calToday() }
        y += 36

        // ── 星期表头
        let gridW = ScheduleView.W - pad * 2
        let colW = gridW / 7
        let names = ["一", "二", "三", "四", "五", "六", "日"]
        for (i, n) in names.enumerated() {
            let weekend = i >= 5   // 六、日
            label(self, n, .systemFont(ofSize: 11.5, weight: weekend ? .semibold : .medium),
                  weekend ? Palette.amber : .tertiaryLabelColor,
                  NSRect(x: pad + CGFloat(i) * colW, y: y, width: colW, height: 16), align: .center)
        }
        y += 22

        // ── 日期网格
        let firstOfMonth = cal.date(from: cal.dateComponents([.year, .month], from: owner.calMonth))!
        let daysInMonth = cal.range(of: .day, in: .month, for: firstOfMonth)!.count
        let lead = weekdayNumber(firstOfMonth) - 1
        let cellH: CGFloat = 58
        let rowCount = (lead + daysInMonth + 6) / 7
        let today = cal.startOfDay(for: now)
        let sel = cal.startOfDay(for: owner.calSelected)
        let gridTop = y

        for idx in 0..<(rowCount * 7) {
            let dayNum = idx - lead + 1
            let r = idx / 7, c = idx % 7
            let frame = NSRect(x: pad + CGFloat(c) * colW, y: gridTop + CGFloat(r) * cellH,
                               width: colW - 2, height: cellH - 4)
            guard dayNum >= 1, dayNum <= daysInMonth else { continue }
            guard let date = cal.date(byAdding: .day, value: dayNum - 1, to: firstOfMonth) else { continue }
            let day = cal.startOfDay(for: date)
            let inTerm = owner.inSemester(day)
            let isSel = day == sel
            let isToday = day == today
            let items = owner.lessonsOn(date: day)

            let cell = Chip(frame: frame)
            cell.wantsLayer = true
            cell.layer?.cornerRadius = 9
            if isSel {
                cell.layer?.backgroundColor = Palette.accent.cgColor
            } else if isToday {
                cell.layer?.backgroundColor = Palette.accent.withAlphaComponent(0.08).cgColor
                cell.layer?.borderWidth = 1.5
                cell.layer?.borderColor = Palette.accent.withAlphaComponent(0.5).cgColor
            } else if inTerm {
                let weekend = c >= 5
                cell.layer?.backgroundColor = weekend
                    ? Palette.amber.withAlphaComponent(0.10).cgColor
                    : NSColor.secondaryLabelColor.withAlphaComponent(0.05).cgColor
            } else if c >= 5 {
                // 学期外的周末：也给一点淡淡的暖色，保持规律
                cell.layer?.backgroundColor = Palette.amber.withAlphaComponent(0.05).cgColor
            }
            let numColor: NSColor = isSel ? .white
                : (isToday ? Palette.accent : (inTerm ? .labelColor : .secondaryLabelColor))
            label(cell, "\(dayNum)", .systemFont(ofSize: 15, weight: isSel || isToday ? .bold : .medium),
                  numColor, NSRect(x: 0, y: 5, width: frame.width, height: 18), align: .center)

            let marked = inTerm ? items.filter { $0.calendarMark != "none" } : []
            let redCount = marked.filter(owner.isRedCalendarLesson).count
            let blueCount = marked.count - redCount
            if redCount + blueCount > 0 {
                // 与手机版一致：按颜色汇总节数，不再逐节堆放圆点。
                let size: CGFloat = 16
                let gap: CGFloat = 4
                let badgeCount = (redCount > 0 ? 1 : 0) + (blueCount > 0 ? 1 : 0)
                let startX = (frame.width - CGFloat(badgeCount) * size - CGFloat(badgeCount - 1) * gap) / 2
                var badgeIndex = 0
                for (kind, count, base) in [("red", redCount, Palette.regular), ("blue", blueCount, Palette.accent)] where count > 0 {
                    let ink = isSel && kind == "blue" ? Palette.accent : NSColor.white
                    let badge = CalendarCountBadge(frame: NSRect(x: startX + CGFloat(badgeIndex) * (size + gap), y: 29, width: size, height: size),
                                                   number: count, fill: isSel && kind == "blue" ? .white : base, ink: ink)
                    badge.identifier = NSUserInterfaceItemIdentifier("personal-calendar-\(kind)-\(dateKey(day))")
                    cell.addSubview(badge)
                    badgeIndex += 1
                }
            } else {
                // 无课日期继续显示节气 / 农历。
                let sub = Lunar.cellText(day)
                if !sub.isEmpty {
                    let subColor: NSColor = isSel ? NSColor.white.withAlphaComponent(0.85)
                        : (inTerm ? .tertiaryLabelColor : NSColor.tertiaryLabelColor.withAlphaComponent(0.55))
                    label(cell, sub, .systemFont(ofSize: 9.5, weight: .regular),
                          subColor, NSRect(x: 0, y: 28, width: frame.width, height: 13), align: .center)
                }
            }
            cell.toolTip = "\(dateKey(day)) · 红色\(redCount)节 · 蓝色\(blueCount)节"

            cell.onTap = { [weak owner] in owner?.calSelect(day) }
            addSubview(cell)
        }
        y = gridTop + CGFloat(rowCount) * cellH + 4

        // ── 图例
        func legend(_ x: CGFloat, _ color: NSColor, _ text: String) {
            let dot = NSView(frame: NSRect(x: x, y: y + 4, width: 5, height: 5))
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 2.5
            dot.layer?.backgroundColor = color.cgColor
            addSubview(dot)
            let w = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10)]).width
            label(self, text, .systemFont(ofSize: 10), .tertiaryLabelColor,
                  NSRect(x: x + 9, y: y, width: w + 6, height: 14))
            _ = w
        }
        let customMarks = owner.table.lessons.contains { $0.calendarMark != nil }
        legend(pad, Palette.regular, customMarks ? "红色课程" : "正课 / 培优")
        legend(pad + 92, Palette.accent, customMarks ? "蓝色课程" : "早读 / 晚读 / 晚自习")
        y += 14
        label(self, "圆圈数字表示当天对应颜色的课程节数", .systemFont(ofSize: 10), .tertiaryLabelColor,
              NSRect(x: pad, y: y, width: gridW, height: 14))
        y += 14

        // ── 选中那天
        let hair = NSView(frame: NSRect(x: pad, y: y, width: ScheduleView.W - pad * 2, height: 1))
        hair.wantsLayer = true
        hair.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        addSubview(hair)
        y += 10

        let inTerm = owner.inSemester(sel)
        let head = "\(monthDay(sel)) \(weekdayNames[weekdayNumber(sel)])"
        let sub = inTerm ? owner.weekLabel(sel) : "不在本学期"
        label(self, head, .systemFont(ofSize: 15, weight: .bold), .labelColor,
              NSRect(x: pad, y: y, width: 170, height: 20))
        label(self, sub, .systemFont(ofSize: 11.5, weight: .medium),
              inTerm ? .tertiaryLabelColor : .tertiaryLabelColor,
              NSRect(x: pad + 118, y: y + 3, width: 130, height: 16))
        y += 26

        let items = owner.lessonsOn(date: sel)
        if !inTerm {
            let c = card(NSRect(x: pad, y: y, width: ScheduleView.W - pad * 2, height: 48),
                         Palette.todayCard, radius: 12, border: Palette.todayBorder)
            label(c, "这一天不在当前学期内", .systemFont(ofSize: 12),
                  .secondaryLabelColor, NSRect(x: 14, y: 15, width: c.frame.width - 28, height: 18))
            y += 48
        } else if items.isEmpty {
            let c = card(NSRect(x: pad, y: y, width: ScheduleView.W - pad * 2, height: 48),
                         Palette.todayCard, radius: 12, border: Palette.todayBorder)
            label(c, "这天没课 🎉", .systemFont(ofSize: 13, weight: .medium),
                  .secondaryLabelColor, NSRect(x: 14, y: 14, width: c.frame.width - 28, height: 18))
            y += 48
        } else {
            let rowH: CGFloat = 34
            let h = CGFloat(items.count) * rowH + 10
            let c = card(NSRect(x: pad, y: y, width: ScheduleView.W - pad * 2, height: h),
                         Palette.todayCard, radius: 12, border: Palette.todayBorder)
            let bar = NSView(frame: NSRect(x: 0, y: 0, width: 4, height: h))
            bar.wantsLayer = true
            bar.layer?.backgroundColor = Palette.accent.withAlphaComponent(0.85).cgColor
            c.addSubview(bar)

            for (i, l) in items.enumerated() {
                let ry = 5 + CGFloat(i) * rowH
                if i > 0 {
                    let sep = NSView(frame: NSRect(x: 18, y: ry - 2, width: c.frame.width - 36, height: 1))
                    sep.wantsLayer = true
                    sep.layer?.backgroundColor = Palette.todayBorder.withAlphaComponent(0.5).cgColor
                    c.addSubview(sep)
                }
                let marker = NSView(frame: NSRect(x: 14, y: ry + 13, width: 6, height: 6))
                marker.wantsLayer = true
                marker.layer?.cornerRadius = 3
                marker.layer?.backgroundColor = (owner.isRedCalendarLesson(l) ? Palette.regular : Palette.accent).cgColor
                if l.calendarMark != "none" { c.addSubview(marker) }

                label(c, "\(l.start)–\(l.end)",
                      .monospacedDigitSystemFont(ofSize: 12, weight: .medium), .labelColor,
                      NSRect(x: 26, y: ry + 9, width: 90, height: 17))
                label(c, l.klass, .systemFont(ofSize: 12.5, weight: .semibold),
                      l.calendarMark == "none" ? .labelColor : (owner.isRedCalendarLesson(l) ? Palette.regular : Palette.accent),
                      NSRect(x: 120, y: ry + 9, width: 76, height: 17))
                label(c, l.subject, .systemFont(ofSize: 11), .secondaryLabelColor,
                      NSRect(x: 198, y: ry + 10, width: 70, height: 17))
                if l.period > 0 {
                    label(c, "第\(l.period)节", .systemFont(ofSize: 10.5), .tertiaryLabelColor,
                          NSRect(x: c.frame.width - 66, y: ry + 10, width: 52, height: 16), align: .right)
                }
            }
            y += h
        }

        let bottomSpace = pad + 28 + 12
        let height = min(y + bottomSpace, Self.panelHeight)
        if y + bottomSpace > height {
            let body = FlippedView(frame: NSRect(x: 0, y: 0, width: Self.W, height: y - contentStart))
            for view in subviews where view.frame.minY >= contentStart {
                let origin = view.frame.origin
                view.removeFromSuperview()
                view.setFrameOrigin(NSPoint(x: origin.x, y: origin.y - contentStart))
                body.addSubview(view)
            }
            let scroll = NSScrollView(frame: NSRect(x: 0, y: contentStart, width: Self.W, height: height - bottomSpace - contentStart))
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.scrollerStyle = .overlay
            scroll.autohidesScrollers = true
            scroll.documentView = body
            addSubview(scroll)
        }
        backChip(panelHeight: height) { [weak owner] in owner?.closeCalendar() }
        setFrameSize(NSSize(width: Self.W, height: height))
    }

    // MARK: 一天的区块

    private func section(_ host: NSView, title: String, sub: String, lessons: [Lesson],
                         isToday: Bool, cardColor: NSColor, border: NSColor, tint: NSColor,
                         empty: String, y: CGFloat, now: Date) -> CGFloat {
        var top = y

        let dot = FlippedView(frame: NSRect(x: pad, y: top + 6, width: 8, height: 8))
        dot.wantsLayer = true
        dot.layer?.backgroundColor = tint.cgColor
        dot.layer?.cornerRadius = 2
        host.addSubview(dot)

        label(host, title, .systemFont(ofSize: 15, weight: .heavy), .labelColor,
              NSRect(x: pad + 14, y: top, width: 60, height: 20))
        label(host, sub, .systemFont(ofSize: 12, weight: .medium), .secondaryLabelColor,
              NSRect(x: pad + 62, y: top + 2, width: 130, height: 17))
        if !lessons.isEmpty {
            label(host, "\(lessons.count) 节", .systemFont(ofSize: 11.5, weight: .medium),
                  .tertiaryLabelColor,
                  NSRect(x: ScheduleView.W - pad - 60, y: top + 2, width: 60, height: 16), align: .right)
        }
        top += 28

        let rowH: CGFloat = 36
        let h = lessons.isEmpty ? 48 : CGFloat(lessons.count) * rowH + 12
        let c = card(NSRect(x: pad, y: top, width: ScheduleView.W - pad * 2, height: h),
                     cardColor, radius: 12, border: border)
        host.addSubview(c)
        guard !lessons.isEmpty else {
            label(c, empty, .systemFont(ofSize: 13, weight: .medium), .secondaryLabelColor,
                  NSRect(x: 16, y: 15, width: c.frame.width - 32, height: 18))
            return top + h
        }

        let nowMin = Calendar.current.component(.hour, from: now) * 60
            + Calendar.current.component(.minute, from: now)

        for (i, l) in lessons.enumerated() {
            let ry = 6 + CGFloat(i) * rowH
            let s = minutes(l.start) ?? 0
            let e = minutes(l.end) ?? 0
            let isPast = isToday && e <= nowMin
            let isNow = isToday && s <= nowMin && nowMin < e
            let alpha: CGFloat = isPast ? 0.42 : 1.0

            if isNow {
                let hl = FlippedView(frame: NSRect(x: 8, y: ry - 2, width: c.frame.width - 16, height: rowH - 2))
                hl.wantsLayer = true
                hl.layer?.backgroundColor = tint.withAlphaComponent(0.13).cgColor
                hl.layer?.cornerRadius = 8
                c.addSubview(hl)
            }

            if i > 0 {
                let sep = NSView(frame: NSRect(x: 20, y: ry - 2, width: c.frame.width - 40, height: 1))
                sep.wantsLayer = true
                sep.layer?.backgroundColor = border.withAlphaComponent(0.7).cgColor
                c.addSubview(sep)
            }

            let t = label(c, "\(l.start)–\(l.end)",
                          .monospacedDigitSystemFont(ofSize: 13, weight: isNow ? .bold : .medium),
                          .labelColor.withAlphaComponent(alpha),
                          NSRect(x: 20, y: ry + 11, width: 100, height: 18))
            t.lineBreakMode = .byClipping

            label(c, l.klass, .systemFont(ofSize: 14, weight: isNow ? .bold : .semibold),
                  .labelColor.withAlphaComponent(alpha), NSRect(x: 122, y: ry + 11, width: 80, height: 18))
            label(c, l.subject, .systemFont(ofSize: 11.5), .secondaryLabelColor.withAlphaComponent(alpha),
                  NSRect(x: 204, y: ry + 12, width: 76, height: 17))

            if isNow {
                label(c, "进行中", .systemFont(ofSize: 10.5, weight: .bold), tint,
                      NSRect(x: c.frame.width - 74, y: ry + 12, width: 58, height: 16), align: .right)
            } else if isPast {
                label(c, "✓", .systemFont(ofSize: 12, weight: .semibold), .tertiaryLabelColor,
                      NSRect(x: c.frame.width - 74, y: ry + 11, width: 58, height: 16), align: .right)
            } else if l.period > 0 {
                label(c, "第\(l.period)节", .systemFont(ofSize: 10.5, weight: .medium),
                      .tertiaryLabelColor,
                      NSRect(x: c.frame.width - 74, y: ry + 12, width: 58, height: 16), align: .right)
            }
        }
        return top + h
    }
}


// MARK: - 课表导入 / 模板

struct CSVError: LocalizedError {
    let msg: String
    var errorDescription: String? { msg }
}

/// 读 xlsx 里的共享字符串表
final class SharedStringsParser: NSObject, XMLParserDelegate {
    var strings: [String] = []
    private var cur: String?
    private var inT = false
    private var buf = ""

    func parse(_ data: Data) -> [String] {
        let p = XMLParser(data: data)
        p.shouldProcessNamespaces = true
        p.delegate = self
        p.parse()
        return strings
    }

    func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        if name == "si" { cur = "" }
        if name == "t" { inT = true; buf = "" }
    }

    func parser(_ p: XMLParser, foundCharacters s: String) { if inT { buf += s } }

    func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?,
                qualifiedName: String?) {
        if name == "t" { inT = false; cur = (cur ?? "") + buf }
        if name == "si" { strings.append(cur ?? ""); cur = nil }
    }
}

/// 读一张工作表：把单元格按列号填成 [[String]]
final class SheetParser: NSObject, XMLParserDelegate {
    var rows: [[String]] = []
    private var row: [String] = []
    private var rowMaxCol = 0
    private var cellCol = 0
    private var cellType = ""
    private var buf = ""
    private var inValue = false
    let shared: [String]

    init(shared: [String]) { self.shared = shared }

    func parse(_ data: Data) -> [[String]] {
        let p = XMLParser(data: data)
        p.shouldProcessNamespaces = true
        p.delegate = self
        p.parse()
        return rows
    }

    private func columnIndex(_ ref: String) -> Int {
        var n = 0
        for ch in ref.uppercased() {
            guard let v = ch.unicodeScalars.first?.value, v >= 65, v <= 90 else { break }
            n = n * 26 + Int(v - 64)
        }
        return max(0, n - 1)
    }

    func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        switch name {
        case "row":
            row = []; rowMaxCol = 0
        case "c":
            cellCol = columnIndex(attributes["r"] ?? "A1")
            cellType = attributes["t"] ?? ""
            buf = ""; inValue = false
        case "v", "t":
            inValue = true; buf = ""
        default:
            break
        }
    }

    func parser(_ p: XMLParser, foundCharacters s: String) { if inValue { buf += s } }

    func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?,
                qualifiedName: String?) {
        switch name {
        case "v", "t":
            inValue = false
        case "c":
            var value = buf
            if cellType == "s", let i = Int(value), shared.indices.contains(i) { value = shared[i] }
            while row.count <= cellCol { row.append("") }
            row[cellCol] = value
            rowMaxCol = max(rowMaxCol, cellCol)
        case "row":
            while row.count <= rowMaxCol { row.append("") }
            rows.append(row)
        default:
            break
        }
    }
}

enum TimetableIO {

    /// 从 App 包里把 xlsx 模板复制出去
    static func writeTemplate(to url: URL) throws {
        try ManagedTimetableIO.export(nil, school: false, to: url)
    }

    static func decode(_ data: Data) -> String? {
        if var s = String(data: data, encoding: .utf8) {
            if s.hasPrefix("\u{FEFF}") { s.removeFirst() }
            return s
        }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        return String(data: data, encoding: gb)
    }

    static func splitRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var field = ""
        var row: [String] = []
        var inQuotes = false
        var i = text.startIndex
        while i < text.endIndex {
            let ch = text[i]
            if inQuotes {
                if ch == "\"" {
                    let next = text.index(after: i)
                    if next < text.endIndex, text[next] == "\"" {
                        field.append("\""); i = next
                    } else { inQuotes = false }
                } else { field.append(ch) }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == "," {
                    row.append(field); field = ""
                } else if ch.isNewline {
                    row.append(field); field = ""; rows.append(row); row = []
                } else {
                    field.append(ch)
                }
            }
            i = text.index(after: i)
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows.filter { r in r.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
    }

    // MARK: xlsx

    static func withWorkbook<T>(_ url: URL, read: (URL) throws -> T) throws -> T {
        let tmp = fm.temporaryDirectory.appendingPathComponent("cr-xlsx-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-o", "-q", url.path, "-d", tmp.path]
        unzip.standardError = FileHandle.nullDevice
        unzip.standardOutput = FileHandle.nullDevice
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else { throw CSVError(msg: "这个文件不是有效的 xlsx") }
        return try read(tmp)
    }

    struct WorkbookSheet {
        let name: String
        let path: String
        let hidden: Bool
    }

    static func workbookSheets(in root: URL) throws -> [WorkbookSheet] {
        let workbook = try XMLDocument(contentsOf: root.appendingPathComponent("xl/workbook.xml"))
        let rels = try XMLDocument(contentsOf: root.appendingPathComponent("xl/_rels/workbook.xml.rels"))
        let relationships = try rels.nodes(forXPath: "//*[local-name()='Relationship']").compactMap { $0 as? XMLElement }
        let sheets = try workbook.nodes(forXPath: "//*[local-name()='sheet']").compactMap { $0 as? XMLElement }
        return sheets.compactMap { sheet in
            guard let name = sheet.attribute(forName: "name")?.stringValue,
                  let id = sheet.attribute(forName: "r:id")?.stringValue,
                  let target = relationships.first(where: { $0.attribute(forName: "Id")?.stringValue == id })?.attribute(forName: "Target")?.stringValue else { return nil }
            let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
            guard path.hasPrefix("xl/"), !path.split(separator: "/").contains("..") else { return nil }
            return WorkbookSheet(name: name, path: path, hidden: (sheet.attribute(forName: "state")?.stringValue ?? "visible") != "visible")
        }
    }

    static func xlsxRows(url: URL, sheetName: String? = nil) throws -> [[String]] {
        try withWorkbook(url) { root in
            let sheets = try workbookSheets(in: root)
            let selected = sheetName.flatMap { name in sheets.first { $0.name == name } }
                ?? (sheetName == nil ? sheets.first { !$0.hidden && $0.name.contains("课表") }
                    ?? sheets.first { !$0.hidden } : nil)
            guard let selected else { throw CSVError(msg: "缺少工作表：\(sheetName ?? "课表")") }
            return try workbookRows(root: root, sheets: [selected]).first?.rows ?? []
        }
    }

    static func workbookRows(root: URL, sheets: [WorkbookSheet]) throws -> [(name: String, rows: [[String]])] {
        let shared = (try? Data(contentsOf: root.appendingPathComponent("xl/sharedStrings.xml")))
            .map { SharedStringsParser().parse($0) } ?? []
        return try sheets.map { sheet in
            let data = try Data(contentsOf: root.appendingPathComponent(sheet.path))
            return (sheet.name, SheetParser(shared: shared).parse(data))
        }
    }

    // MARK: 字段解析

    static func columnKey(_ h: String) -> String? {
        let t = h.trimmingCharacters(in: .whitespaces).lowercased()
        if t.contains("星期") || t.contains("weekday") { return "weekday" }
        if t.contains("节次") || t.contains("period") { return "period" }
        if t.contains("开始") || t.contains("start") { return "start" }
        if t.contains("结束") || t.contains("end") { return "end" }
        if t.contains("班级") || t.contains("class") { return "klass" }
        if t.contains("科目") || t.contains("课程") || t.contains("subject") { return "subject" }
        if t.contains("周次") || t.contains("week") { return "weeks" }
        if t == "日历标记" { return "calendarMark" }
        return nil
    }

    static func weekday(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if let n = Int(t), (1...7).contains(n) { return n }
        let cn: [String: Int] = ["一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "日": 7, "天": 7]
        if let last = t.last, let v = cn[String(last)] { return v }
        let en = ["mon": 1, "tue": 2, "wed": 3, "thu": 4, "fri": 5, "sat": 6, "sun": 7]
        let low = t.lowercased()
        for (k, v) in en where low.hasPrefix(k) { return v }
        return nil
    }

    static func period(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.contains("早读") || t.contains("晚读") || t.contains("早自习") { return 0 }
        if t.contains("晚自习") || t.contains("晚修") { return 11 }
        let digits = t.filter { $0.isNumber }
        if let n = Int(digits), (0...20).contains(n) { return n }
        return nil
    }

    static func time(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "：", with: ":")
            .replacingOccurrences(of: "点", with: ":")
            .replacingOccurrences(of: "分", with: "")
        var h = 0, m = 0
        if t.contains(":") {
            let p = t.split(separator: ":")
            guard p.count >= 2, let hh = Int(p[0]), let mm = Int(p[1]),
                  (0...23).contains(hh), (0...59).contains(mm) else { return nil }
            h = hh; m = mm
        } else if let v = Double(t), v >= 0, v < 1 {        // Excel 把时间存成 0~1 的小数
            let total = Int((v * 24 * 60).rounded())
            h = total / 60; m = total % 60
        } else {
            let d = t.filter { $0.isNumber }
            if d.count == 3 { h = Int(d.prefix(1))!; m = Int(d.suffix(2))! }
            else if d.count == 4 { h = Int(d.prefix(2))!; m = Int(d.suffix(2))! }
            else { return nil }
            if h > 23 || m > 59 { return nil }
        }
        return String(format: "%02d:%02d", h, m)
    }

    static func weeks(_ s: String) -> [String?] {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.contains("单双") || t.lowercased().contains("both") { return ["odd", "even"] }
        if t.contains("单") || t.lowercased() == "odd" { return ["odd"] }
        if t.contains("双") || t.lowercased() == "even" { return ["even"] }
        return [nil]
    }

    // MARK: 统一解析

    static func parse(url: URL) throws -> [Lesson] {
        let rows: [[String]]
        if url.pathExtension.lowercased() == "xlsx" {
            rows = try xlsxRows(url: url)
        } else {
            guard let data = try? Data(contentsOf: url) else {
                throw CSVError(msg: "读不到这个文件：\(url.lastPathComponent)")
            }
            guard let raw = decode(data) else {
                throw CSVError(msg: "文件编码看不懂，请另存为 UTF-8 的 CSV，或者用模板 xlsx")
            }
            rows = splitRows(raw)
        }
        return try parseRows(rows)
    }

    static func parseRows(_ rows: [[String]]) throws -> [Lesson] {
        guard !rows.isEmpty else { throw CSVError(msg: "文件是空的") }

        var idx: [String: Int] = [:]
        var start = 0
        if rows[0].contains(where: { columnKey($0) != nil }) {
            for (i, h) in rows[0].enumerated() {
                if let k = columnKey(h) { idx[k] = i }
            }
            start = 1
        } else {
            idx = ["weekday": 0, "period": 1, "start": 2, "end": 3, "klass": 4, "subject": 5, "weeks": 6]
        }
        guard idx["weekday"] != nil, idx["klass"] != nil else {
            throw CSVError(msg: "缺少必需列。表头是：星期, 节次, 开始时间, 结束时间, 班级, 科目, 周次")
        }

        var lessons: [Lesson] = []
        var problems: [String] = []

        for (n, row) in rows.enumerated() where n >= start {
            let line = n + 1
            func cell(_ k: String) -> String {
                guard let i = idx[k], i < row.count else { return "" }
                return row[i].trimmingCharacters(in: .whitespaces)
            }
            if cell("weekday").isEmpty && cell("klass").isEmpty { continue }

            guard let wd = weekday(cell("weekday")) else {
                problems.append("第 \(line) 行：星期「\(cell("weekday"))」看不懂（写周一~周日，或 1~7）")
                continue
            }
            guard let pd = period(cell("period")) else {
                problems.append("第 \(line) 行：节次「\(cell("period"))」看不懂（写第5节 / 5 / 早读 / 晚读）")
                continue
            }
            guard let st = time(cell("start")), let et = time(cell("end")) else {
                problems.append("第 \(line) 行：时间「\(cell("start"))–\(cell("end"))」看不懂（写成 07:50）")
                continue
            }
            if (minutes(st) ?? 0) >= (minutes(et) ?? 0) {
                problems.append("第 \(line) 行：开始时间比结束时间晚")
                continue
            }
            let klass = cell("klass")
            let subject = cell("subject").isEmpty ? "课" : cell("subject")
            if klass == "示例班级" || subject == "示例科目" {
                problems.append("第 \(line) 行：请把模板示例换成实际课程")
                continue
            }
            if klass.isEmpty {
                problems.append("第 \(line) 行：班级是空的")
                continue
            }
            let marks = ["红丝带": "red", "红色": "red", "red": "red", "蓝点": "blue", "蓝色": "blue", "blue": "blue", "关闭": "none", "none": "none"]
            for w in weeks(cell("weeks")) {
                lessons.append(Lesson(weekday: wd, period: pd, start: st, end: et,
                                      klass: klass, subject: subject, weeks: w, calendarMark: marks[cell("calendarMark")]))
            }
        }

        guard problems.isEmpty else {
            let head = problems.prefix(6).joined(separator: "\n")
            let more = problems.count > 6 ? "\n……还有 \(problems.count - 6) 处" : ""
            throw CSVError(msg: head + more)
        }
        guard !lessons.isEmpty else { throw CSVError(msg: "一行有效的课都没读到") }
        return lessons
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {

    var statusItem: NSStatusItem!
    var popover: NSPopover?
    var timer: Timer?
    var table = Timetable(note: nil, leadMinutes: 10, skipDates: [],
                          weekAnchor: nil, anchorIsOdd: true, lessons: [])
    var alertPanel: NSPanel?
    var notificationsAllowed = false
    var lastTitleLogged = ""
    var lastTableMTime: Date?
    private var widgetSnapshotDay: Date?
    private var shouldOpenFromWidget = false
    let ttsQueue = DispatchQueue(label: "com.mac.classreminder.tts")
    var ttsCacheText = ""
    var ttsCacheFile: String?

    enum ViewMode { case schedule, calendar, settings, school, schoolCalendar, timetables, timetableDetail, timetableTermSettings }

    let schoolStore = SchoolStore()
    var managedCatalog = TimetableCatalog()
    var managementSchool = false
    var managedDetailID: UUID?
    var pendingManagedDeletion: UUID?
    var managedTermReturn: ViewMode = .timetables
    var settingsReturn: ViewMode = .schedule
    var schoolWeeklyTeacher = "" {
        didSet { if oldValue != schoolWeeklyTeacher { schoolTeacherFocusedClass = nil } }
    }
    var schoolTeacherFocusedClass: String?
    let schoolUserTeacher = UserDefaults.standard.string(forKey: "schoolUserTeacher") ?? ""
    var schoolDate = Calendar.current.startOfDay(for: Date())
    var schoolMonth = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date()))!

    var viewMode: ViewMode = .schedule
    var calMonth: Date = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date()))!
    var calSelected: Date = Calendar.current.startOfDay(for: Date())

    let firedKey = "firedReminders"
    let offsetKey = "weekOffset"
    let leadKey = "leadMinutes"

    /// 提前多少分钟提醒：界面里调的优先，其次课表 JSON，最后 10
    var leadMinutes: Int {
        let u = UserDefaults.standard.integer(forKey: leadKey)
        if u > 0 { return u }
        return table.leadMinutes ?? 10
    }

    func setLead(_ m: Int) {
        UserDefaults.standard.set(m, forKey: leadKey)
        UserDefaults.standard.removeObject(forKey: firedKey)
        log("提前提醒改为 \(m) 分钟")
        tick()
        refreshPopover()
    }

    // MARK: 启动

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.accessory)
        try? fm.createDirectory(at: supportDir, withIntermediateDirectories: true)
        seedIfNeeded()
        loadTable()
        schoolStore.load()

        if let i = CommandLine.arguments.firstIndex(of: "--convert-school"), i + 2 < CommandLine.arguments.count {
            do {
                let data = try SchoolIO.parse(URL(fileURLWithPath: CommandLine.arguments[i + 1]))
                try SchoolStore.encode(data).write(to: URL(fileURLWithPath: CommandLine.arguments[i + 2]), options: .atomic)
                print("班级课表：\(data.classes.count) 个班，\(data.lessons.count) 条安排")
            } catch { print(error.localizedDescription); exit(1) }
            exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--shotschool"), i + 1 < CommandLine.arguments.count {
            viewMode = CommandLine.arguments.contains("--calendar") ? .schoolCalendar : .school
            if let j = CommandLine.arguments.firstIndex(of: "--date"), j + 1 < CommandLine.arguments.count,
               let date = parseDate(CommandLine.arguments[j + 1]) {
                schoolDate = date
                schoolMonth = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: date))!
            }
            dumpView(ScheduleView(owner: self), to: CommandLine.arguments[i + 1])
            exit(0)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--dumprows"),
           i + 1 < CommandLine.arguments.count {
            let url = URL(fileURLWithPath: CommandLine.arguments[i + 1])
            let rows: [[String]]
            if url.pathExtension.lowercased() == "xlsx" {
                rows = (try? TimetableIO.xlsxRows(url: url)) ?? []
            } else {
                let d = (try? Data(contentsOf: url)) ?? Data()
                rows = TimetableIO.splitRows(TimetableIO.decode(d) ?? "")
            }
            print("rows=\(rows.count)")
            for (n, r) in rows.prefix(8).enumerated() {
                print(n, r)
            }
            exit(0)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--parse"),
           i + 1 < CommandLine.arguments.count {
            do {
                let ls = try TimetableIO.parse(url: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
                print("OK \(ls.count) 节课")
                for l in ls {
                    let w = l.weeks == "odd" ? "单周" : (l.weeks == "even" ? "双周" : "每周")
                    print("  周\(l.weekday) 第\(l.period)节 \(l.start)-(\(l.end)) \(l.klass) \(l.subject) [\(w)]")
                }
            } catch {
                print("ERR \(error.localizedDescription)")
            }
            exit(0)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--import"),
           i + 1 < CommandLine.arguments.count {
            do {
                let ls = try TimetableIO.parse(url: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
                applyLessons(ls)
                print("导入成功：\(ls.count) 条，已写入 \(tableURL.path)")
            } catch {
                print("导入失败：\(error.localizedDescription)")
            }
            exit(0)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--template"),
           i + 1 < CommandLine.arguments.count {
            do {
                try TimetableIO.writeTemplate(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
                print("模板已写到 \(CommandLine.arguments[i + 1])")
            } catch { print("ERR \(error.localizedDescription)") }
            exit(0)
        }

        if CommandLine.arguments.contains("--dump") {
            let cal = Calendar.current
            for i in 0...7 {
                let d = cal.date(byAdding: .day, value: i, to: Date())!
                let parts = lessons(on: d).map { "\($0.start)-\($0.end) \($0.klass) \($0.subject)" }
                print("\(dateKey(d)) \(weekdayNames[weekdayNumber(d)]) \(weekLabel(d)) | " +
                      (parts.isEmpty ? "—" : parts.joined(separator: " ; ")))
            }
            fflush(stdout)
            exit(0)
        }

        if CommandLine.arguments.contains("--voice") {
            let hasTTS = fm.fileExists(atPath: ttsPythonURL.path)
            print("在线神经语音 = \(ttsVoiceName)（edge-tts，环境\(hasTTS ? "已就绪" : "缺失，将回退")）")
            print("回退系统语音 = \(zhVoice ?? "nil")")
            let probe = Process()
            probe.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            var a: [String] = []
            if let v = zhVoice { a += ["-v", v] }
            a += ["-o", "/tmp/voice_probe.aiff", "九三班历史课，还有15分钟"]
            probe.arguments = a
            try? probe.run()
            probe.waitUntilExit()
            exit(0)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--shotbar"),
           i + 1 < CommandLine.arguments.count {
            renderStatusBar(to: CommandLine.arguments[i + 1])
            exit(0)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--shotstart"),
           i + 1 < CommandLine.arguments.count {
            let root = alertRoot(size: NSSize(width: 620, height: 254),
                                 headline: "九3班 · 历史",
                                 startTime: "11:25",
                                 sub: "12:05 下课",
                                 detail: "第5节", tone: .start)
            dumpView(root, to: CommandLine.arguments[i + 1])
            exit(0)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--day"),
           i + 1 < CommandLine.arguments.count,
           let d = parseDate(CommandLine.arguments[i + 1]) {
            print("\(dateKey(d)) \(weekdayNames[weekdayNumber(d)]) \(weekLabel(d))")
            for l in lessonsOn(date: d) {
                print("  \(l.start)-\(l.end) \(l.klass) \(l.subject) weeks=\(l.weeks ?? "all")")
            }
            exit(0)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--semester"),
           i + 1 < CommandLine.arguments.count {
            // 用法：--semester 2026-08-31,22,odd
            let parts = CommandLine.arguments[i + 1].split(separator: ",")
            if parts.count >= 1, let d = parseDate(String(parts[0])) {
                table.weekAnchor = dateKey(d)
            }
            if parts.count >= 2, let w = Int(parts[1]) { table.semesterWeeks = w }
            if parts.count >= 3 { table.anchorIsOdd = (parts[2] == "odd") }
            saveTimetable()
            print("学期：\(dateKey(semesterStart)) 起 \(semesterWeeks) 周，到 \(dateKey(semesterEnd))，第1周=\(table.anchorIsOdd == true ? "单周" : "双周")")
            exit(0)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--shotsettings"),
           i + 1 < CommandLine.arguments.count {
            viewMode = .settings
            let v = ScheduleView(owner: self)
            dumpView(v, to: CommandLine.arguments[i + 1])
            exit(0)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--shotcal"),
           i + 1 < CommandLine.arguments.count {
            viewMode = .calendar
            if CommandLine.arguments.count > i + 2 {
                let arg = CommandLine.arguments[i + 2]      // 2026-11 或 2026-11-17
                let parts = arg.split(separator: "-")
                if parts.count >= 2, let y = Int(parts[0]), let m = Int(parts[1]) {
                    calMonth = Calendar.current.date(from: DateComponents(year: y, month: m))!
                    calSelected = calMonth
                    if parts.count == 3, let d = Int(parts[2]) {
                        calSelected = Calendar.current.date(from: DateComponents(year: y, month: m, day: d))!
                    }
                }
            }
            let v = ScheduleView(owner: self)
            dumpView(v, to: CommandLine.arguments[i + 1])
            exit(0)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--shotalert"),
           i + 1 < CommandLine.arguments.count {
            let root = alertRoot(size: NSSize(width: 620, height: 254),
                                 headline: "九3班 · 历史",
                                 startTime: "11:25",
                                 sub: "还有 15 分钟",
                                 detail: "第5节")
            dumpView(root, to: CommandLine.arguments[i + 1])
            exit(0)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--shot"),
           i + 1 < CommandLine.arguments.count {
            renderShot(to: CommandLine.arguments[i + 1])
            exit(0)
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = statusItem.button {
            b.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            b.image = NSImage(systemSymbolName: "clock.fill", accessibilityDescription: "上课提醒")
            b.image?.isTemplate = true
            b.imagePosition = .imageLeading
            b.imageScaling = .scaleProportionallyDown
            b.target = self
            b.action = #selector(togglePopover)
        }

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        popover = pop

        requestNotificationAuth()
        refreshDesktopWidget(reloadUnchanged: true)
        if shouldOpenFromWidget {
            DispatchQueue.main.async { [weak self] in self?.openFromDesktopWidget() }
        }

        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.poll()
        }
        RunLoop.main.add(timer!, forMode: .common)

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.tick() }

        tick()
        log("启动完成：\(table.lessons.count) 条课程 · 今天是\(weekLabel(Date()))")

        if CommandLine.arguments.contains("--pop") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.togglePopover() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) { NSApp.terminate(nil) }
        }

        if CommandLine.arguments.contains("--teststart") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if let (l, _) = self.nextLesson() {
                    self.push(headline: "\(l.klass) · \(l.subject)", startTime: l.start,
                              sub: "\(l.end) 下课",
                              detail: l.period > 0 ? "第\(l.period)节" : "",
                              speech: nil, chimes: 3, tone: .start)
                }
                log("测试：到点提醒")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { NSApp.terminate(nil) }
        }

        if CommandLine.arguments.contains("--test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                self.testAlert()
                log("已发送测试提醒")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { NSApp.terminate(nil) }
        }
    }

    func dumpView(_ v: NSView, to path: String, scale: CGFloat = 2) {
        let size = v.frame.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(size.width * scale),
                                         pixelsHigh: Int(size.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = size
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                           styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = v
        v.layoutSubtreeIfNeeded()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            v.cacheDisplay(in: v.bounds, to: rep)
            NSGraphicsContext.restoreGraphicsState()
        }
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            print("shot -> \(path) \(size)")
        }
    }

    func renderShot(to path: String) {
        let v = ScheduleView(owner: self)
        let size = v.frame.size
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(size.width * scale),
                                         pixelsHigh: Int(size.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = size
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                           styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = v
        v.layoutSubtreeIfNeeded()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            v.cacheDisplay(in: v.bounds, to: rep)
            NSGraphicsContext.restoreGraphicsState()
        }
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            print("shot -> \(path) \(size)")
        }
    }

    func seedIfNeeded() {
        guard !fm.fileExists(atPath: tableURL.path) else { return }
        if let src = Bundle.main.url(forResource: "timetable", withExtension: "json"),
           let data = try? Data(contentsOf: src) {
            try? data.write(to: tableURL)
            log("已写入默认课表")
        }
    }

    func loadTable() {
        guard let data = try? Data(contentsOf: tableURL),
              let t = try? JSONDecoder().decode(Timetable.self, from: data) else {
            log("课表读取失败：\(tableURL.path)")
            return
        }
        table = t
        lastTableMTime = (try? fm.attributesOfItem(atPath: tableURL.path))?[.modificationDate] as? Date
        updateStatusTitle()
        if statusItem != nil { refreshDesktopWidget() }
    }

    func desktopWidgetSnapshot(on today: Date, calendar: Calendar = .current) -> DesktopWidgetSnapshot? {
        let days = (0...14).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        guard let expires = calendar.date(byAdding: .day, value: 15, to: today) else { return nil }
        let courses = days.flatMap { day in
            lessonsOn(date: day).compactMap { lesson -> DesktopWidgetSnapshot.Course? in
                guard let start = minutes(lesson.start), let end = minutes(lesson.end),
                      let startDate = calendar.date(bySettingHour: start / 60, minute: start % 60, second: 0, of: day),
                      let endDate = calendar.date(bySettingHour: end / 60, minute: end % 60, second: 0, of: day),
                      startDate < endDate else { return nil }
                return .init(start: startDate, end: endDate, time: lesson.start,
                             subject: lesson.subject, className: lesson.klass)
            }
        }
        return DesktopWidgetSnapshot(expires: expires, courses: courses)
    }

    private func refreshDesktopWidget(reloadUnchanged: Bool = false) {
        let today = Calendar.current.startOfDay(for: Date())
        widgetSnapshotDay = today
        guard #available(macOS 14, *), let url = DesktopWidgetSnapshot.fileURL,
              let snapshot = desktopWidgetSnapshot(on: today) else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let data = try encoder.encode(snapshot)
            let changed = (try? Data(contentsOf: url)) != data
            if changed {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                       attributes: [.posixPermissions: 0o700])
                try data.write(to: url, options: .atomic)
            }
            if changed || reloadUnchanged {
                WidgetCenter.shared.reloadTimelines(ofKind: DesktopWidgetSnapshot.kind)
            }
        } catch {
            log("桌面小组件课表写入失败：\(error.localizedDescription)")
        }
    }

    func poll() {
        if let m = (try? fm.attributesOfItem(atPath: tableURL.path))?[.modificationDate] as? Date,
           m != lastTableMTime {
            loadTable()
            log("课表文件有改动，已重新载入")
        }
        if widgetSnapshotDay != Calendar.current.startOfDay(for: Date()) {
            refreshDesktopWidget()
        }
        tick()
        if (viewMode == .school || viewMode == .schoolCalendar),
           let view = popover?.contentViewController?.view as? ScheduleView,
           view.schoolTimeKey != schoolCurrentKey() {
            refreshPopover(preserveSchoolScroll: true)
        }
    }

    // MARK: 通知

    func requestNotificationAuth() {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] ok, err in
            self?.notificationsAllowed = ok
            log("通知授权=\(ok) err=\(err?.localizedDescription ?? "nil")")
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler:
                                @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    // MARK: 提醒：大卡片 + 连响 + 语音

    var alertSeq = 0

    /// 挑一个中文女声：Tingting 最稳，其次 Flo / Sandy / Shelley / Grandma / Meijia / Sinji
    lazy var zhVoice: String? = {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        p.arguments = ["-v", "?"]
        let pipe = Pipe()
        p.standardOutput = pipe
        try? p.run()
        p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(),
                         encoding: .utf8) ?? ""

        var voices: [(name: String, locale: String)] = []
        for line in out.split(separator: "\n") {
            guard let r = line.range(of: "zh_") else { continue }
            let name = line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            let rest = line[r.lowerBound...]
            let locale = rest.split(separator: " ").first.map(String.init) ?? "zh_CN"
            if !name.isEmpty { voices.append((name, locale)) }
        }

        let female = ["Tingting", "Flo", "Sandy", "Shelley", "Grandma", "Meijia", "Sinji"]
        for want in female {
            for loc in ["zh_CN", "zh_TW", "zh_HK"] {
                if let v = voices.first(where: {
                    $0.name.lowercased().hasPrefix(want.lowercased()) && $0.locale == loc
                }) { return v.name }
            }
        }
        return voices.first?.name
    }()

    func playChime(loud: Bool = true) {
        for name in ["Sosumi", "Hero", "Glass", "Ping"] {
            if let snd = NSSound(named: name) {
                snd.volume = 1.0
                snd.play()
                if loud { NSSound.beep() }
                return
            }
        }
        NSSound.beep()
    }

    /// 播报：优先在线神经网络女声（edge-tts）；离线、缺环境或合成失败时自动回退系统 say
    func speak(_ text: String) {
        ttsQueue.async { [weak self] in
            guard let self = self else { return }
            if let mp3 = self.neuralMp3(for: text) {
                self.playMp3(mp3)
            } else {
                self.speakSystem(text)
            }
        }
    }

    /// 生成（或复用本次缓存的）神经网络语音 mp3；不可用时返回 nil
    func neuralMp3(for text: String) -> String? {
        if ttsCacheText == text, let f = ttsCacheFile, fm.fileExists(atPath: f) { return f }
        guard fm.fileExists(atPath: ttsPythonURL.path) else {
            log("TTS：未找到 \(ttsPythonURL.path)，回退系统语音")
            return nil
        }
        let out = "/tmp/classreminder_tts_\(abs(text.hashValue)).mp3"
        let p = Process()
        p.executableURL = ttsPythonURL
        p.arguments = ["-m", "edge_tts", "--voice", ttsVoiceName,
                        "--rate=\(ttsRate)",
                        "--text", text, "--write-media", out]
        let err = Pipe()
        p.standardError = err
        do { try p.run(); p.waitUntilExit() } catch {
            log("TTS：启动失败 \(error.localizedDescription)")
            return nil
        }
        let errText = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let size = (try? fm.attributesOfItem(atPath: out))?[.size] as? Int ?? 0
        guard p.terminationStatus == 0, size > 3000 else {
            log("TTS：合成失败 status=\(p.terminationStatus) size=\(size) \(errText.prefix(200))")
            return nil
        }
        log("TTS：已合成 \(size) 字节 → \(out)")
        ttsCacheText = text
        ttsCacheFile = out
        return out
    }

    func playMp3(_ path: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        p.arguments = [path]
        try? p.run()
    }

    /// 回退方案：系统自带 say 中文语音
    func speakSystem(_ text: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        var args: [String] = []
        if let v = zhVoice { args += ["-v", v] }
        args += ["-r", "175", text]
        p.arguments = args
        try? p.run()
    }

    enum Tone { case lead, start }

    func push(headline: String, startTime: String, sub: String, detail: String,
              speech: String? = nil, chimes: Int = 3, tone: Tone = .lead) {
        showPanel(headline: headline, startTime: startTime, sub: sub, detail: detail,
                  speech: speech, chimes: chimes, tone: tone)

        guard notificationsAllowed else { return }
        let content = UNMutableNotificationContent()
        content.title = speech ?? headline
        content.body = "\(sub) · \(detail)"
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString,
                                        content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { err in
            if let err = err { log("通知失败：\(err.localizedDescription)") }
        }
    }

    func alertRoot(size: NSSize, headline: String, startTime: String,
                   sub: String, detail: String, tone: Tone = .lead) -> FlippedView {
        let w = size.width, h = size.height
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        root.wantsLayer = true
        root.layer?.cornerRadius = 24
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true
        let c1 = tone == .lead ? Palette.accent : Palette.amber
        let c2 = tone == .lead ? Palette.accent2 : Palette.amber2
        root.layer?.backgroundColor = c1.cgColor
        if let g = CAGradientLayer() as CAGradientLayer? {
            g.frame = root.bounds
            g.colors = [c1.cgColor, c2.cgColor]
            g.startPoint = CGPoint(x: 0, y: 0)
            g.endPoint = CGPoint(x: 1, y: 1)
            root.layer?.insertSublayer(g, at: 0)
        }
        func label(_ text: String, _ font: NSFont, _ color: NSColor, _ rect: NSRect,
                   align: NSTextAlignment = .left) {
            let t = NSTextField(labelWithString: text)
            t.font = font
            t.textColor = color
            t.frame = rect
            t.alignment = align
            t.isBezeled = false
            t.drawsBackground = false
            root.addSubview(t)
        }
        let kicker = tone == .lead ? "即将上课" : "现在上课"
        let topText = detail.isEmpty ? kicker : "\(kicker) · \(detail)"
        label(topText, .systemFont(ofSize: 16, weight: .bold),
              NSColor(white: 1, alpha: 0.75), NSRect(x: 40, y: 24, width: 400, height: 22))
        label(headline, .systemFont(ofSize: 42, weight: .heavy), .white,
              NSRect(x: 36, y: 40, width: w - 72, height: 54))

        // 上课时间：最大号
        let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 54, weight: .heavy)
        let unitFont = NSFont.systemFont(ofSize: 20, weight: .semibold)
        let timeAttr = NSMutableAttributedString(string: startTime, attributes: [
            .font: timeFont, .foregroundColor: NSColor.white
        ])
        timeAttr.append(NSAttributedString(string: " 上课", attributes: [
            .font: unitFont,
            .foregroundColor: NSColor(white: 1, alpha: 0.82),
            .baselineOffset: 9
        ]))
        let timeLabel = NSTextField(labelWithAttributedString: timeAttr)
        timeLabel.frame = NSRect(x: 36, y: 96, width: 300, height: 66)
        timeLabel.isBezeled = false
        timeLabel.drawsBackground = false
        root.addSubview(timeLabel)

        label(sub, .systemFont(ofSize: 22, weight: .bold),
              NSColor(white: 1, alpha: 0.98),
              NSRect(x: w - 258, y: 118, width: 220, height: 30), align: .right)

        let btn = NSButton(frame: NSRect(x: w - 176, y: h - 72, width: 140, height: 46))
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.backgroundColor = NSColor.white.cgColor
        btn.layer?.cornerRadius = 14
        btn.layer?.cornerCurve = .continuous
        btn.attributedTitle = NSAttributedString(
            string: "知道了",
            attributes: [.foregroundColor: Palette.accent,
                         .font: NSFont.systemFont(ofSize: 16, weight: .bold)])
        btn.target = self
        btn.action = #selector(dismissAlert)
        root.addSubview(btn)
        return root
    }

    func showPanel(headline: String, startTime: String, sub: String, detail: String,
                   speech: String?, chimes: Int = 3, tone: Tone = .lead) {
        alertPanel?.close()
        alertSeq += 1
        let seq = alertSeq

        let w: CGFloat = 620, h: CGFloat = 254
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let root = alertRoot(size: NSSize(width: w, height: h), headline: headline,
                             startTime: startTime, sub: sub, detail: detail, tone: tone)
        panel.contentView = root
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.maxX - w - 40, y: f.maxY - h - 40))
        }
        panel.orderFrontRegardless()
        alertPanel = panel

        // 连响三遍 + 语音播报
        NSSound.beep()
        for i in 0..<chimes {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15 + Double(i) * 2.2) { [weak self] in
                guard let self = self, self.alertSeq == seq else { return }
                self.playChime()
            }
        }
        if let sp = speech {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self = self, self.alertSeq == seq else { return }
                self.speak(sp)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.5) { [weak self] in
                guard let self = self, self.alertSeq == seq else { return }
                self.speak(sp)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self, weak panel] in
            guard let self = self, self.alertSeq == seq else { return }
            panel?.close()
            _ = self
        }
    }

    @objc func dismissAlert() {
        alertSeq += 1
        alertPanel?.close()
        alertPanel = nil
    }

    // MARK: 单双周

    // MARK: 学期范围

    var semesterWeeks: Int { table.semesterWeeks ?? 22 }

    var semesterStart: Date {
        let cal = Calendar.current
        let d = parseDate(table.weekAnchor ?? "2026-08-31") ?? Date()
        return cal.startOfDay(for: d)
    }

    var semesterEnd: Date {
        Calendar.current.date(byAdding: .day, value: semesterWeeks * 7 - 1, to: semesterStart) ?? semesterStart
    }

    var personalTermStart: Date { table.startDate.flatMap(parseDate) ?? semesterStart }
    var personalTermEnd: Date { table.endDate.flatMap(parseDate) ?? semesterEnd }

    func inSemester(_ date: Date) -> Bool {
        personalTermStatus(on: date) == nil
    }

    func personalTermStatus(on date: Date) -> String? {
        let day = Calendar.current.startOfDay(for: date)
        if day < personalTermStart { return "学期尚未开始" }
        if day > personalTermEnd { return "学期已结束" }
        return nil
    }

    /// 正课（历史、科学这种）：红点；早读/晚读/晚自习/培优算蓝色
    func isRegular(_ l: Lesson) -> Bool {
        if l.period == 0 { return false }
        if l.subject.contains("培优") || l.subject.contains("晚自习") { return false }
        if l.subject.contains("早读") || l.subject.contains("晚读") { return false }
        return true
    }

    /// 个人日历与当天课程共用配色，培优计入红色。
    func isRedCalendarLesson(_ lesson: Lesson) -> Bool {
        if let mark = lesson.calendarMark { return mark == "red" }
        return lesson.period > 0 && !lesson.subject.contains("早读") && !lesson.subject.contains("晚读") &&
            !lesson.subject.contains("晚自习") && !lesson.subject.contains("晚修")
    }

    /// 某天要上的课（放假返回空）
    func lessonsOn(date d: Date) -> [Lesson] {
        isSkipped(d) ? [] : lessons(on: d)
    }

    // MARK: 日历操作

    func openCalendar() {
        viewMode = .calendar
        calMonth = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: calSelected))!
        refreshPopover()
    }

    func closeCalendar() {
        viewMode = .schedule
        refreshPopover()
    }

    func calShift(_ months: Int) {
        let cal = Calendar.current
        guard let m = cal.date(byAdding: .month, value: months, to: calMonth) else { return }
        // 万年历：1900–2100 随便翻
        let y = cal.component(.year, from: m)
        if y < 1900 || y > 2100 { return }
        calMonth = m
        refreshPopover()
    }

    func calSelect(_ d: Date) {
        calSelected = Calendar.current.startOfDay(for: d)
        refreshPopover()
    }

    // MARK: 设置（学期）

    @objc func openSettings() {
        if viewMode == .schedule || viewMode == .calendar { settingsReturn = viewMode }
        viewMode = .settings
        refreshPopover()
    }

    func closeSettings() {
        viewMode = settingsReturn
        refreshPopover()
    }

    /// 保存课表配置（只改学期相关字段，不动 lessons）
    func saveTimetable() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? enc.encode(table) { try? data.write(to: tableURL) }
        loadTable()
        tick()
        refreshPopover()
    }

    func setSemesterStart(shiftWeeks: Int) {
        let cal = Calendar.current
        guard let d = cal.date(byAdding: .day, value: shiftWeeks * 7, to: semesterStart) else { return }
        table.weekAnchor = dateKey(d)
        saveTimetable()
        log("学期开始改为 \(dateKey(d))")
    }

    func setSemesterWeeks(_ n: Int) {
        table.semesterWeeks = max(1, min(30, n))
        saveTimetable()
        log("学期周数改为 \(table.semesterWeeks ?? 22)")
    }

    func setAnchorOdd(_ odd: Bool) {
        table.anchorIsOdd = odd
        saveTimetable()
        log("第 1 周改为 \(odd ? "单周" : "双周")")
    }

    func calToday() {
        let today = Calendar.current.startOfDay(for: Date())
        if inSemester(today) {
            calSelected = today
            calMonth = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: today))!
        }
        refreshPopover()
    }

    func weekIndex(_ d: Date, anchor: String? = nil) -> Int {
        let cal = Calendar.current
        guard let anchorRaw = parseDate(anchor ?? table.weekAnchor ?? "2026-08-31") else { return 1 }
        let anchor = cal.startOfDay(for: anchorRaw)
        let anchorMonday = cal.date(byAdding: .day,
                                    value: -(weekdayNumber(anchor) - 1), to: anchor)!
        let day = cal.startOfDay(for: d)
        let monday = cal.date(byAdding: .day, value: -(weekdayNumber(day) - 1), to: day)!
        let days = cal.dateComponents([.day], from: anchorMonday, to: monday).day ?? 0
        return Int(floor(Double(days) / 7.0)) + 1
    }

    func isOddWeek(_ d: Date) -> Bool {
        let offset = UserDefaults.standard.integer(forKey: offsetKey)
        let base = (weekIndex(d) + offset) % 2 == 1
        return (table.anchorIsOdd ?? true) ? base : !base
    }

    func weekLabel(_ d: Date) -> String {
        "第\(weekIndex(d))周·\(isOddWeek(d) ? "单周" : "双周")"
    }

    func matches(_ l: Lesson, _ d: Date) -> Bool {
        guard let w = l.weeks, w != "all" else { return true }
        return (w == "odd") == isOddWeek(d)
    }

    func lessons(on d: Date) -> [Lesson] {
        guard inSemester(d) else { return [] }
        let wd = weekdayNumber(d)
        return table.lessons
            .filter { $0.weekday == wd && matches($0, d) }
            .sorted { ($0.start) < ($1.start) }
    }

    func isSkipped(_ d: Date) -> Bool {
        (table.skipDates ?? []).contains(dateKey(d))
    }

    func nextLesson(after now: Date = Date()) -> (Lesson, Date)? {
        for offset in 0...7 {
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: now) else { continue }
            if isSkipped(day) { continue }
            for l in lessons(on: day) {
                guard let m = minutes(l.start) else { continue }
                guard let start = Calendar.current.date(bySettingHour: m / 60, minute: m % 60,
                                                        second: 0, of: day) else { continue }
                if start > now.addingTimeInterval(30) { return (l, start) }
            }
        }
        return nil
    }

    func tick() {
        let now = Date()
        let cal = Calendar.current
        let nowMin = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        let key = dateKey(now)
        let lead = leadMinutes

        var fired = UserDefaults.standard.stringArray(forKey: firedKey) ?? []

        if !isSkipped(now) {
            for l in lessons(on: now) {
                guard let startMin = minutes(l.start) else { continue }
                let head = "\(l.klass) · \(l.subject)"
                let detail = l.period > 0 ? "第\(l.period)节" : ""
                let leadAt = startMin - lead

                // ① 提前 N 分钟：大卡片 + 三连响 + 语音
                let leadId = "\(key)#\(l.period)#\(l.klass)#lead"
                if nowMin >= leadAt && nowMin < startMin && !fired.contains(leadId) {
                    let remain = startMin - nowMin
                    let sub = remain >= 2 ? "还有 \(remain) 分钟" : "马上就该上课了"
                    let speech = "\(spoken(l.klass))\(l.subject)课，\(spokenTime(l.start))上课，还有\(remain)分钟"
                    push(headline: head, startTime: l.start, sub: sub, detail: detail,
                         speech: speech, chimes: 3, tone: .lead)
                    log("提前提醒：\(head) · \(sub)")
                    fired.append(leadId)
                }

                // ② 到点：再提醒一次，不语音，响三声
                let startId = "\(key)#\(l.period)#\(l.klass)#start"
                if nowMin >= startMin && nowMin < startMin + 2 && !fired.contains(startId) {
                    push(headline: head, startTime: l.start, sub: "\(l.end) 下课", detail: detail,
                         speech: nil, chimes: 3, tone: .start)
                    log("到点提醒：\(head) · 第\(l.period)节")
                    fired.append(startId)
                }
            }
        }

        UserDefaults.standard.set(fired.filter { $0.hasPrefix(key) }, forKey: firedKey)
        updateStatusTitle()
    }

    func statusBarTitle() -> String {
        guard let (l, date) = nextLesson() else { return " 无课" }
        let tag = Calendar.current.isDateInToday(date) ? "" : "\(weekdayNames[weekdayNumber(date)]) "
        return " \(tag)\(l.start) \(l.klass)"
    }

    func updateStatusTitle() {
        guard let button = statusItem?.button else { return }
        button.title = statusBarTitle()
        if let (l, _) = nextLesson() {
            button.toolTip = "下一节：\(l.klass) \(l.subject) \(l.start)–\(l.end)"
        } else {
            button.toolTip = personalTermStatus(on: Date()) ?? "近期没有课程"
        }
        if lastTitleLogged != button.title {
            lastTitleLogged = button.title
            log("菜单栏显示：\(button.title)")
        }
    }

    /// 画一张菜单栏示意图（真截图需要屏幕录制权限）
    func renderStatusBar(to path: String) {
        let w: CGFloat = 252, h: CGFloat = 44
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        root.wantsLayer = true
        let barColor = dyn(NSColor(srgbRed: 0.965, green: 0.965, blue: 0.973, alpha: 1),
                           NSColor(srgbRed: 0.145, green: 0.145, blue: 0.157, alpha: 1))
        root.layer?.backgroundColor = barColor.cgColor

        let icon = NSImageView(frame: NSRect(x: w - 168, y: 13, width: 17, height: 17))
        icon.image = NSImage(systemSymbolName: "clock.fill", accessibilityDescription: nil)
        icon.contentTintColor = .labelColor
        icon.imageScaling = .scaleProportionallyDown
        root.addSubview(icon)

        let t = NSTextField(labelWithString: statusBarTitle().trimmingCharacters(in: .whitespaces))
        t.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
        t.textColor = .labelColor
        t.frame = NSRect(x: w - 146, y: 12, width: 140, height: 18)
        root.addSubview(t)

        let sep = NSView(frame: NSRect(x: w - 6, y: 8, width: 1, height: h - 16))
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor.separatorColor.cgColor
        root.addSubview(sep)

        dumpView(root, to: path)
    }

    // MARK: 弹窗

    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(DesktopWidgetSnapshot.openURL) else { return }
        if statusItem == nil {
            shouldOpenFromWidget = true
        } else {
            openFromDesktopWidget()
        }
    }

    private func openFromDesktopWidget() {
        viewMode = .schedule
        if popover?.isShown == true {
            refreshPopover()
        } else {
            togglePopover()
        }
    }

    @objc func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover?.isShown == true {
            popover?.performClose(nil)
            return
        }
        let v = ScheduleView(owner: self)
        let vc = NSViewController()
        vc.view = v
        popover?.contentViewController = vc
        popover?.contentSize = v.frame.size
        NSApp.activate(ignoringOtherApps: true)
        popover?.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover?.contentViewController?.view.window?.makeKey()
    }

    @objc func toggleWeek() {
        let cur = UserDefaults.standard.integer(forKey: offsetKey)
        UserDefaults.standard.set(cur == 0 ? 1 : 0, forKey: offsetKey)
        UserDefaults.standard.removeObject(forKey: firedKey)
        refreshDesktopWidget()
        log("手动切换周次 → \(isOddWeek(Date()) ? "单周" : "双周")")
        tick()
        refreshPopover()
    }

    func showLeadMenu(from view: NSView) {
        let menu = NSMenu(title: "课前提醒")
        for value in [5, 10, 15, 20, 30] {
            let item = NSMenuItem(title: "提前 \(value) 分钟", action: #selector(selectLeadFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.tag = value
            item.state = value == leadMinutes ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 2), in: view)
    }

    @objc private func selectLeadFromMenu(_ sender: NSMenuItem) {
        setLead(sender.tag)
    }

    func refreshPopover(preserveSchoolScroll: Bool = false) {
        guard popover?.isShown == true else { return }
        var previousScroll: [String: NSPoint] = [:]
        if preserveSchoolScroll {
            for scroll in popover?.contentViewController?.view.subviews.compactMap({ $0 as? NSScrollView }) ?? [] {
                if let id = scroll.identifier?.rawValue { previousScroll[id] = scroll.contentView.bounds.origin }
            }
        }
        let previous = popover?.contentViewController?.view as? ScheduleView
        let v = ScheduleView(owner: self)
        popover?.contentViewController?.view = v
        popover?.contentSize = v.frame.size
        if let previous { animateSettingsNavigation(from: previous, to: v) }
        for scroll in v.subviews.compactMap({ $0 as? NSScrollView }) {
            guard let id = scroll.identifier?.rawValue, let origin = previousScroll[id] else { continue }
            let maxY = max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentSize.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: min(origin.y, maxY)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    private func animateSettingsNavigation(from previous: ScheduleView, to next: ScheduleView) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        func depth(_ mode: ViewMode) -> Int {
            switch mode {
            case .settings: return 1
            case .timetables: return 2
            case .timetableDetail: return 3
            case .timetableTermSettings: return 4
            default: return 0
            }
        }
        let old = depth(previous.navigationMode)
        let new = depth(next.navigationMode)
        let switchedTab = old == 2 && new == 2 && previous.navigationSchoolTab != next.navigationSchoolTab
        guard old != new || switchedTab else { return }
        let forward = switchedTab ? next.navigationSchoolTab : new > old
        for view in next.subviews where !(view is NSVisualEffectView) {
            view.wantsLayer = true
            let offset = CABasicAnimation(keyPath: "transform.translation.x")
            offset.fromValue = forward ? 20 : -20
            offset.toValue = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.25
            fade.toValue = 1
            let motion = CAAnimationGroup()
            motion.animations = [offset, fade]
            motion.duration = 0.26
            motion.timingFunction = CAMediaTimingFunction(name: .easeOut)
            view.layer?.add(motion, forKey: "settings-navigation")
        }
    }

    // MARK: 导入 / 模板

    func alertOK(_ title: String, _ info: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = info
        a.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    func applyLessons(_ lessons: [Lesson]) {
        var t = table
        t.lessons = lessons
        applyTimetable(t)
    }

    func applyTimetable(_ t: Timetable) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? enc.encode(t) { try? data.write(to: tableURL) }
        loadTable()
        tick()
        refreshPopover()
        log("导入课表：\(t.lessons.count) 条")
    }

    @objc func reloadTable() {
        loadTable(); tick(); log("手动重新载入课表"); refreshPopover()
    }

    @objc func testAlert() {
        // 连续演示两次：先「提前」，15 秒后「到点」
        let l = nextLesson()?.0 ?? Lesson(weekday: 4, period: 5, start: "11:25", end: "12:05",
                                          klass: "九3班", subject: "历史", weeks: nil)
        let detail = l.period > 0 ? "第\(l.period)节" : ""

        push(headline: "\(l.klass) · \(l.subject)", startTime: l.start,
             sub: "还有 \(leadMinutes) 分钟（测试）", detail: detail,
             speech: "\(spoken(l.klass))\(l.subject)课，\(spokenTime(l.start))上课，还有\(leadMinutes)分钟",
             chimes: 3, tone: .lead)

        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            self?.push(headline: "\(l.klass) · \(l.subject)", startTime: l.start,
                       sub: "\(l.end) 下课", detail: detail,
                       speech: nil, chimes: 3, tone: .start)
            log("测试：到点提醒")
        }
    }

}

// MARK: - 开机自启

enum LoginItem {
    static let label = "com.mac.classreminder"
    static var plistURL: URL {
        fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }
    static var plistExists: Bool { fm.fileExists(atPath: plistURL.path) }

    @discardableResult
    static func shell(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardError = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }
}

// MARK: - 入口

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()

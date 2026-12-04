import AppKit
import Foundation

// MARK: - Calendar Event Model & Store
struct CalendarEvent: Codable {
    var id: UUID
    var dateKey: String // "YYYY-MM-DD"
    var title: String
    var createdAt: Date

    init(id: UUID = UUID(), dateKey: String, title: String, createdAt: Date = Date()) {
        self.id = id
        self.dateKey = dateKey
        self.title = title
        self.createdAt = createdAt
    }
}

final class CalendarEventStore {
    static let shared = CalendarEventStore()
    private let url = AppPaths.file("calendar_events.json")
    private(set) var events: [CalendarEvent] = []
    private var eventDateKeys: Set<String> = []

    private init() { load() }

    private func rebuildIndex() {
        eventDateKeys = Set(events.map(\.dateKey))
    }

    func load() {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([CalendarEvent].self, from: data) else { return }
        events = decoded
        rebuildIndex()
    }

    func save() {
        if let data = try? JSONEncoder().encode(events) {
            AppPaths.writeAtomically(data, to: url)
        }
    }

    func events(for dateKey: String) -> [CalendarEvent] { events.filter { $0.dateKey == dateKey } }
    func hasEvents(for dateKey: String) -> Bool { eventDateKeys.contains(dateKey) }
    func add(_ ev: CalendarEvent) {
        events.append(ev)
        eventDateKeys.insert(ev.dateKey)
        save()
    }

    func updateTitle(id: UUID, title: String) {
        if let idx = events.firstIndex(where: { $0.id == id }) {
            events[idx].title = title
            save()
        }
    }

    func delete(id: UUID) {
        let before = events.count
        events.removeAll { $0.id == id }
        if events.count != before {
            rebuildIndex()
            save()
        }
    }
}

// MARK: - Optional Weekly Recurring Day Highlights
// To highlight recurring weekdays (e.g. gym, chores, study days), either:
//   1. Create `~/Library/Application Support/CustomER/calendar_config.json`, OR
//   2. Edit `CalendarConfig.defaultConfig` below and recompile.
struct CalendarConfig: Codable, Equatable {
    struct DayTag: Codable, Equatable {
        var weekdays: [Int]   // 0=Sun, 1=Mon, 2=Tue, 3=Wed, 4=Thu, 5=Fri, 6=Sat
        var hexColor: String
    }

    var legend: String
    var tags: [DayTag]

    static let defaultConfig = CalendarConfig(
        legend: "DOUBLE-CLICK ANY DATE TO ADD EVENTS",
        tags: []
        // Example hardcoded tags:
        // legend: "MON/THU: GYM  •  WED/SAT: REVIEW",
        // tags: [
        //     DayTag(weekdays: [1, 4], hexColor: "#F59E0B"),
        //     DayTag(weekdays: [3, 6], hexColor: "#10B981")
        // ]
    )

    static func load() -> CalendarConfig {
        let url = AppPaths.file("calendar_config.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(CalendarConfig.self, from: data) {
            return decoded
        }
        return defaultConfig
    }
}

// MARK: - Single-Layer Calendar Grid Renderer (Eliminates 90+ Subviews & CALayers)
private final class CalendarGridView: NSView {
    struct RenderState: Equatable {
        var year: Int
        var month: Int
        var firstWeekday: Int
        var numDays: Int
        var rowCount: Int
        var todayDay: Int?
        var eventDays: Set<Int>
    }

    private static let headers = ["S", "M", "T", "W", "T", "F", "S"]
    private static let eventPurple = NSColor(hex: "#8B5CF6")
    private static let eventLightPurple = NSColor(hex: "#C4B5FD")
    private static let eventDarkPurple = NSColor(hex: "#6D28D9")

    var state: RenderState?
    var weekdayTagColors: [Int: NSColor] = [:]

    override var isFlipped: Bool { true }

    private let headerH: CGFloat = 18.0
    private let insetX: CGFloat = 2.0
    private let insetY: CGFloat = 2.0

    func dayNumber(at point: NSPoint) -> Int? {
        guard let state = state, bounds.width > 0, bounds.height > headerH else { return nil }
        guard point.x >= 0, point.x < bounds.width, point.y >= headerH, point.y < bounds.height else { return nil }
        let colW = bounds.width / 7.0
        let rowsCount = max(5, state.rowCount)
        let daysAreaH = max(40, bounds.height - headerH)
        let rowH = daysAreaH / CGFloat(rowsCount)
        let c = Int(point.x / colW)
        let r = Int((point.y - headerH) / rowH)
        guard c >= 0, c < 7, r >= 0, r < rowsCount else { return nil }
        let dNum = r * 7 + c - state.firstWeekday + 1
        guard dNum >= 1 && dNum <= state.numDays else { return nil }
        return dNum
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let state = state, bounds.width > 0, bounds.height > headerH else { return }

        let colW = bounds.width / 7.0
        let rowsCount = max(5, state.rowCount)
        let daysAreaH = max(40, bounds.height - headerH)
        let rowH = daysAreaH / CGFloat(rowsCount)

        let preset = ThemeManager.shared.currentPreset
        let headerFont = dynamicFont(size: 10, weight: .bold)
        let dayBoldFont = dynamicFont(size: 11, weight: .bold)
        let daySemiboldFont = dynamicFont(size: 11, weight: .semibold)
        let dayMediumFont = dynamicFont(size: 11, weight: .medium)
        let cornerRadius = preset.cornerRadius

        let centerPara = NSMutableParagraphStyle()
        centerPara.alignment = .center
        centerPara.lineBreakMode = .byClipping

        func drawCentered(_ text: String, in rect: NSRect, font: NSFont, color: NSColor) {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: centerPara
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let textSize = attrStr.size()
            let visualMidFromTop = (font.ascender - font.capHeight) + (font.capHeight / 2.0)
            let y = rect.minY + (rect.height / 2.0) - visualMidFromTop
            let drawRect = NSRect(
                x: rect.minX,
                y: round(y * 2.0) / 2.0,
                width: rect.width,
                height: ceil(textSize.height) + 2.0
            )
            attrStr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }

        // 1. Weekday headers
        for (c, sym) in Self.headers.enumerated() {
            let hRect = NSRect(x: CGFloat(c) * colW, y: 0, width: colW, height: headerH)
            drawCentered(sym, in: hRect, font: headerFont, color: weekdayTagColors[c] ?? kDim)
        }

        // 2. Day cells
        let totalCells = rowsCount * 7
        for i in 0..<totalCells {
            let dNum = i - state.firstWeekday + 1
            guard dNum >= 1 && dNum <= state.numDays else { continue }

            let r = i / 7
            let c = i % 7
            let cellRect = NSRect(
                x: CGFloat(c) * colW + insetX,
                y: headerH + CGFloat(r) * rowH + insetY,
                width: max(8, colW - insetX * 2),
                height: max(8, rowH - insetY * 2)
            )
            guard cellRect.intersects(dirtyRect) else { continue }

            let hasEv = state.eventDays.contains(dNum)
            let recurringColor = weekdayTagColors[c]
            let isToday = (state.todayDay == dNum)

            let fillColor: NSColor?
            let borderColor: NSColor?
            let borderWidth: CGFloat
            let textColor: NSColor
            let font: NSFont
            var dotColor: NSColor?

            if isToday {
                let fg: NSColor = (preset == .glass || preset == .childish) ? .white : kSurface
                fillColor = kAccent
                textColor = fg
                font = dayBoldFont
                borderWidth = recurringColor != nil ? 2.0 : kBorderWidth
                borderColor = recurringColor ?? kBorder
                if hasEv { dotColor = fg }
            } else if hasEv {
                let evBase = Self.eventPurple ?? kAccent
                let fg: NSColor = (preset == .glass) ? (Self.eventLightPurple ?? kText) : (Self.eventDarkPurple ?? kText)
                fillColor = evBase.withAlphaComponent(0.25)
                textColor = fg
                font = dayBoldFont
                borderWidth = 1.5
                borderColor = evBase.withAlphaComponent(0.6)
                dotColor = fg
            } else if let rc = recurringColor {
                fillColor = rc.withAlphaComponent(0.22)
                textColor = rc
                font = daySemiboldFont
                borderWidth = 1.0
                borderColor = rc.withAlphaComponent(0.55)
            } else {
                fillColor = nil
                textColor = kText
                font = dayMediumFont
                borderWidth = 0
                borderColor = nil
            }

            if let fill = fillColor {
                let path = NSBezierPath(roundedRect: cellRect, xRadius: cornerRadius, yRadius: cornerRadius)
                fill.setFill()
                path.fill()
            }
            if borderWidth > 0, let stroke = borderColor {
                let half = borderWidth / 2.0
                let strokeRect = cellRect.insetBy(dx: half, dy: half)
                let path = NSBezierPath(roundedRect: strokeRect, xRadius: max(0, cornerRadius - half), yRadius: max(0, cornerRadius - half))
                path.lineWidth = borderWidth
                stroke.setStroke()
                path.stroke()
            }

            drawCentered("\(dNum)", in: cellRect, font: font, color: textColor)

            if let dot = dotColor {
                let dotRect = NSRect(x: cellRect.minX + (cellRect.width - 3.5) / 2.0, y: cellRect.maxY - 6.0, width: 3.5, height: 3.5)
                dot.setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }
        }
    }
}

// MARK: - 2. MONTHLY CALENDAR WIDGET (with Month Navigation & Events)
class CalendarView: BaseWidgetView {
    private let titleLabel  = NSTextField()
    private let prevBtn     = NSButton()
    private let nextBtn     = NSButton()
    private let legendLabel = NSTextField()
    private let gridView    = CalendarGridView()

    private var displayedMonthOffset = 0
    private var calendarConfig = CalendarConfig.load()
    private var weekdayTagColors: [Int: NSColor] = [:]
    private var midnightTimer: Timer?
    private var needsRefreshWhenVisible = true

    init(frame: NSRect) {
        super.init(frame: frame, widgetKey: "calendar")
        rebuildWeekdayColors()
        build()
        setupDailyRefresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit { midnightTimer?.invalidate() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let oldWin = self.window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: oldWin)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let win = self.window {
            NotificationCenter.default.addObserver(self, selector: #selector(onWindowOcclusionChanged), name: NSWindow.didChangeOcclusionStateNotification, object: win)
            DispatchQueue.main.async { [weak self] in
                self?.syncVisibilityState()
            }
        }
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if window?.isVisible == true {
            if needsRefreshWhenVisible || gridView.state == nil {
                updateCalendar(force: true)
            }
            if midnightTimer == nil { scheduleNextMidnightTimer() }
        }
    }

    @objc private func onWindowOcclusionChanged() {
        syncVisibilityState()
    }

    private func syncVisibilityState() {
        guard let win = self.window else { return }
        if win.isVisible {
            if needsRefreshWhenVisible || gridView.state == nil {
                updateCalendar(force: needsRefreshWhenVisible)
            }
            if midnightTimer == nil {
                scheduleNextMidnightTimer()
            }
        } else {
            midnightTimer?.invalidate()
            midnightTimer = nil
            gridView.state = nil
            gridView.layer?.contents = nil
            needsRefreshWhenVisible = true
        }
    }

    private func rebuildWeekdayColors() {
        var map: [Int: NSColor] = [:]
        for tag in calendarConfig.tags {
            guard let color = NSColor(hex: tag.hexColor) else { continue }
            for wd in tag.weekdays where map[wd] == nil {
                map[wd] = color
            }
        }
        weekdayTagColors = map
        gridView.weekdayTagColors = map
    }

    private func setupDailyRefresh() {
        NotificationCenter.default.addObserver(self, selector: #selector(onDayChanged), name: .NSCalendarDayChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onDayChanged), name: .NSSystemClockDidChange, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(onDayChanged), name: NSWorkspace.didWakeNotification, object: nil)
    }

    private func scheduleNextMidnightTimer() {
        midnightTimer?.invalidate()
        guard window?.isVisible == true else {
            midnightTimer = nil
            return
        }
        let now = Date()
        let cal = Calendar.current
        let midnightComps = DateComponents(hour: 0, minute: 0, second: 1)
        let delay: TimeInterval
        if let nextMidnight = cal.nextDate(after: now, matching: midnightComps, matchingPolicy: .nextTimePreservingSmallerComponents) {
            delay = max(1.0, nextMidnight.timeIntervalSince(now))
        } else {
            delay = 3600.0
        }
        let t = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.updateCalendar(force: false)
            self.scheduleNextMidnightTimer()
        }
        t.tolerance = min(5.0, delay * 0.05)
        midnightTimer = t
    }

    @objc private func onDayChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let reloaded = CalendarConfig.load()
            let configChanged = (reloaded != self.calendarConfig)
            if configChanged {
                self.calendarConfig = reloaded
                self.rebuildWeekdayColors()
                self.legendLabel.stringValue = reloaded.legend
            }
            if self.window?.isVisible == true {
                self.updateCalendar(force: configChanged)
                self.scheduleNextMidnightTimer()
            } else {
                self.needsRefreshWhenVisible = true
            }
        }
    }

    private func build() {
        let titleCell = CenteredTextFieldCell(textCell: "")
        titleCell.alignment = .left; titleCell.font = dynamicFont(size: 13, weight: .bold); titleCell.textColor = kText
        titleLabel.cell = titleCell
        titleLabel.isEditable = false; titleLabel.isBordered = false; titleLabel.drawsBackground = false; titleLabel.backgroundColor = .clear
        let resetClick = NSClickGestureRecognizer(target: self, action: #selector(jumpToToday))
        titleLabel.addGestureRecognizer(resetClick)
        addSubview(titleLabel)

        for (btn, sym, sel) in [(prevBtn, "<", #selector(prevMonth)), (nextBtn, ">", #selector(nextMonth))] {
            btn.isBordered = false; btn.wantsLayer = true
            btn.layer?.cornerRadius = kRadius
            btn.layer?.borderWidth = kBorderWidth; btn.layer?.borderColor = kBorder.cgColor
            btn.layer?.backgroundColor = kSurface.cgColor
            btn.attributedTitle = NSAttributedString(string: sym, attributes: [
                .font: dynamicFont(size: 11, weight: .bold),
                .foregroundColor: kText
            ])
            btn.target = self; btn.action = sel
            addSubview(btn)
        }

        let legendCell = CenteredTextFieldCell(textCell: calendarConfig.legend)
        legendCell.alignment = .center; legendCell.font = dynamicFont(size: 8.5, weight: .bold); legendCell.textColor = kDim
        legendLabel.cell = legendCell; legendLabel.tag = 99
        legendLabel.isEditable = false; legendLabel.isBordered = false; legendLabel.drawsBackground = false; legendLabel.backgroundColor = .clear
        addSubview(legendLabel)

        addSubview(gridView)
    }

    private func displayedDate() -> Date {
        let cal = Calendar.current
        let base = cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()
        return cal.date(byAdding: .month, value: displayedMonthOffset, to: base) ?? base
    }

    @objc private func prevMonth()   { displayedMonthOffset -= 1; updateCalendar(force: true) }
    @objc private func nextMonth()   { displayedMonthOffset += 1; updateCalendar(force: true) }
    @objc private func jumpToToday() { guard displayedMonthOffset != 0 else { return }; displayedMonthOffset = 0; updateCalendar(force: true) }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        titleLabel.frame  = NSRect(x: 12, y: h - 30, width: max(0, w - 76), height: 20)
        prevBtn.frame     = NSRect(x: max(0, w - 60), y: h - 30, width: 22, height: 20)
        nextBtn.frame     = NSRect(x: max(0, w - 34), y: h - 30, width: 22, height: 20)
        legendLabel.frame = NSRect(x: 12, y: 6, width: max(0, w - 24), height: 14)

        let gridFrame = NSRect(x: 12, y: 24, width: max(0, w - 24), height: max(0, h - 60))
        if gridView.frame != gridFrame {
            gridView.frame = gridFrame
            if window?.isVisible == true { gridView.needsDisplay = true }
        }
    }

    private func updateCalendar(force: Bool = false) {
        if let win = self.window, !win.isVisible {
            needsRefreshWhenVisible = true
            return
        }
        needsRefreshWhenVisible = false

        let cal = Calendar.current
        let now = Date()
        let todayComp = cal.dateComponents([.year, .month, .day], from: now)
        let targetDate = displayedDate()
        let comp = cal.dateComponents([.year, .month], from: targetDate)
        guard let year = comp.year, let month = comp.month, let today = todayComp.day else { return }
        let isCurrentMonth = (year == todayComp.year && month == todayComp.month)

        var fComp = DateComponents(); fComp.year = year; fComp.month = month; fComp.day = 1
        guard let fDate = cal.date(from: fComp),
              let dayRange = cal.range(of: .day, in: .month, for: targetDate) else { return }
        let fWeekday = cal.component(.weekday, from: fDate) - 1
        let numDays = dayRange.count
        let neededRows = max(5, Int(ceil(Double(fWeekday + numDays) / 7.0)))

        var eventDays = Set<Int>()
        for dNum in 1...numDays {
            let dateKey = String(format: "%04d-%02d-%02d", year, month, dNum)
            if CalendarEventStore.shared.hasEvents(for: dateKey) {
                eventDays.insert(dNum)
            }
        }

        let newState = CalendarGridView.RenderState(
            year: year,
            month: month,
            firstWeekday: fWeekday,
            numDays: numDays,
            rowCount: neededRows,
            todayDay: isCurrentMonth ? today : nil,
            eventDays: eventDays
        )

        guard force || gridView.state != newState else { return }

        let titleText = AppDateFormatters.monthYear.string(from: targetDate).uppercased()
        if titleLabel.stringValue != titleText {
            titleLabel.stringValue = titleText
        }
        gridView.state = newState
        gridView.needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            let pt = gridView.convert(event.locationInWindow, from: nil)
            if let day = gridView.dayNumber(at: pt), let state = gridView.state {
                let dateKey = String(format: "%04d-%02d-%02d", state.year, state.month, day)
                manageEvents(for: dateKey, day: day, month: state.month, year: state.year)
                return
            }
        }
        super.mouseDown(with: event)
    }

    private func manageEvents(for dateKey: String, day: Int, month: Int, year: Int) {
        guard let window = self.window else { return }
        let evList = CalendarEventStore.shared.events(for: dateKey)
        var dateComp = DateComponents(); dateComp.year = year; dateComp.month = month; dateComp.day = day
        let dateObj = Calendar.current.date(from: dateComp) ?? Date()
        let dateTitle = AppDateFormatters.readableDate.string(from: dateObj)

        let alert = NSAlert()
        alert.messageText = "Events for \(dateTitle)"
        if evList.isEmpty {
            alert.informativeText = "No events scheduled for this day."
        } else {
            let evLines = evList.enumerated().map { "\($0.offset + 1). \($0.element.title)" }.joined(separator: "\n")
            alert.informativeText = "Scheduled Events (\(evList.count)):\n\(evLines)"
        }

        alert.addButton(withTitle: "+ Add Event")
        if !evList.isEmpty {
            alert.addButton(withTitle: "Edit Event")
            alert.addButton(withTitle: "Delete Event")
        }
        alert.addButton(withTitle: "Cancel")

        alert.beginSheetModal(for: window) { [weak self] resp in
            guard let self = self else { return }
            if resp == .alertFirstButtonReturn {
                self.promptAddEvent(dateKey: dateKey, dateTitle: dateTitle)
            } else if resp == .alertSecondButtonReturn && !evList.isEmpty {
                self.promptEditEvent(dateTitle: dateTitle, events: evList)
            } else if resp == .alertThirdButtonReturn && !evList.isEmpty {
                self.promptDeleteEvent(dateTitle: dateTitle, events: evList)
            }
        }
    }

    private func promptAddEvent(dateKey: String, dateTitle: String) {
        guard let window = self.window else { return }
        let alert = NSAlert()
        alert.messageText = "Add Event for \(dateTitle)"
        alert.addButton(withTitle: "Add"); alert.addButton(withTitle: "Cancel")
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        tf.placeholderString = "Event title (e.g. Meeting @ 3PM)"
        alert.accessoryView = tf
        alert.window.initialFirstResponder = tf
        alert.beginSheetModal(for: window) { [weak self] resp in
            if resp == .alertFirstButtonReturn {
                let t = tf.stringValue.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty {
                    CalendarEventStore.shared.add(CalendarEvent(dateKey: dateKey, title: t))
                    self?.updateCalendar(force: true)
                }
            }
        }
        DispatchQueue.main.async { alert.window.makeFirstResponder(tf) }
    }

    private func promptEditEvent(dateTitle: String, events: [CalendarEvent]) {
        guard let window = self.window else { return }
        if events.count == 1 {
            promptSingleEdit(ev: events[0], dateTitle: dateTitle)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Select Event to Edit (\(dateTitle))"
        alert.addButton(withTitle: "Edit Selected"); alert.addButton(withTitle: "Cancel")
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
        for ev in events { pop.addItem(withTitle: ev.title) }
        alert.accessoryView = pop
        alert.beginSheetModal(for: window) { [weak self] resp in
            guard let self = self, resp == .alertFirstButtonReturn else { return }
            let idx = pop.indexOfSelectedItem
            if idx >= 0 && idx < events.count { self.promptSingleEdit(ev: events[idx], dateTitle: dateTitle) }
        }
    }

    private func promptSingleEdit(ev: CalendarEvent, dateTitle: String) {
        guard let window = self.window else { return }
        let alert = NSAlert()
        alert.messageText = "Edit Event (\(dateTitle))"
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        tf.stringValue = ev.title
        alert.accessoryView = tf
        alert.window.initialFirstResponder = tf
        alert.beginSheetModal(for: window) { [weak self] resp in
            if resp == .alertFirstButtonReturn {
                let newT = tf.stringValue.trimmingCharacters(in: .whitespaces)
                if !newT.isEmpty {
                    CalendarEventStore.shared.updateTitle(id: ev.id, title: newT)
                    self?.updateCalendar(force: true)
                }
            }
        }
        DispatchQueue.main.async { alert.window.makeFirstResponder(tf) }
    }

    private func promptDeleteEvent(dateTitle: String, events: [CalendarEvent]) {
        guard let window = self.window else { return }
        if events.count == 1 {
            CalendarEventStore.shared.delete(id: events[0].id)
            updateCalendar(force: true)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Select Event to Delete (\(dateTitle))"
        alert.addButton(withTitle: "Delete Selected"); alert.addButton(withTitle: "Cancel")
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
        for ev in events { pop.addItem(withTitle: ev.title) }
        alert.accessoryView = pop
        alert.beginSheetModal(for: window) { [weak self] resp in
            if resp == .alertFirstButtonReturn {
                let idx = pop.indexOfSelectedItem
                if idx >= 0 && idx < events.count {
                    CalendarEventStore.shared.delete(id: events[idx].id)
                    self?.updateCalendar(force: true)
                }
            }
        }
    }

    override func applyTheme(preset: ThemePreset) {
        for (btn, sym) in [(prevBtn, "<"), (nextBtn, ">")] {
            btn.layer?.cornerRadius = preset.cornerRadius
            btn.layer?.backgroundColor = kSurface.cgColor
            btn.layer?.borderColor = kBorder.cgColor
            btn.layer?.borderWidth = kBorderWidth
            btn.attributedTitle = NSAttributedString(string: sym, attributes: [
                .font: dynamicFont(size: 11, weight: .bold),
                .foregroundColor: kText
            ])
        }
        updateThemeRecursively(preset: preset)
        updateCalendar(force: true)
    }
}

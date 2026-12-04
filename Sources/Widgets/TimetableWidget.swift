import AppKit
import Foundation

// MARK: - 12. TIMETABLE WIDGET (Generalized Defaults + Optional JSON Override)
struct TimetableSlot: Codable, Equatable {
    var startCol: Int // Column index in `headers` (1-based; column 0 is "Day")
    var span: Int     // Number of consecutive columns this class/block occupies
    var code: String  // Short display label (e.g. "MATH", "CS LAB")
}

struct TimetableConfig: Codable, Equatable {
    var days: [String]
    var headers: [String]
    var breakColumns: [Int]
    var schedule: [String: [TimetableSlot]]
    var subjectColors: [String: String]? // Optional hex colors keyed by uppercase subject code

    // =========================================================================
    // MARK: - CUSTOMIZE YOUR HARDCODED TIMETABLE HERE
    // =========================================================================
    // Edit `days`, `headers`, `breakColumns`, `schedule`, and `subjectColors`
    // below, then rebuild with `./build.sh`.
    //
    // Tip: You can also override this WITHOUT recompiling by placing a
    // `timetable.json` file in `~/Library/Application Support/CustomER/`.
    // =========================================================================
    static let defaultConfig = TimetableConfig(
        days: ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday"],
        headers: [
            "Day",          // Col 0
            "8:00-9:00",    // Col 1
            "9:00-10:00",   // Col 2
            "Break",        // Col 3 (narrow break column)
            "10:30-11:30",  // Col 4
            "11:30-12:30",  // Col 5
            "Lunch",        // Col 6 (narrow lunch column)
            "1:15-2:15",    // Col 7
            "2:15-3:15"     // Col 8
        ],
        breakColumns: [3, 6],
        schedule: [
            "Monday": [
                TimetableSlot(startCol: 1, span: 1, code: "CS101"),
                TimetableSlot(startCol: 2, span: 1, code: "MATH"),
                TimetableSlot(startCol: 4, span: 2, code: "PHYS"),
                TimetableSlot(startCol: 7, span: 2, code: "CS LAB")
            ],
            "Tuesday": [
                TimetableSlot(startCol: 1, span: 2, code: "DESIGN"),
                TimetableSlot(startCol: 4, span: 1, code: "MATH"),
                TimetableSlot(startCol: 5, span: 1, code: "ENG")
            ],
            "Wednesday": [
                TimetableSlot(startCol: 1, span: 1, code: "ENG"),
                TimetableSlot(startCol: 2, span: 1, code: "CS101"),
                TimetableSlot(startCol: 4, span: 1, code: "ENG"),
                TimetableSlot(startCol: 5, span: 1, code: "MATH")
            ],
            "Thursday": [
                TimetableSlot(startCol: 1, span: 2, code: "PHYS"),
                TimetableSlot(startCol: 4, span: 1, code: "CS101"),
                TimetableSlot(startCol: 5, span: 1, code: "ENG"),
                TimetableSlot(startCol: 7, span: 2, code: "PHYS LAB")
            ],
            "Friday": [
                TimetableSlot(startCol: 1, span: 1, code: "MATH"),
                TimetableSlot(startCol: 2, span: 1, code: "CS101"),
                TimetableSlot(startCol: 4, span: 2, code: "DESIGN")
            ]
        ],
        subjectColors: [
            "CS101":    "#D9E0FA",
            "ENG":      "#D6EDDB",
            "MATH":     "#EBDBFA",
            "DESIGN":   "#FAE8C7",
            "PHYS":     "#FAD9DE",
            "CS LAB":   "#D1EBFA",
            "PHYS LAB": "#F7D6EB"
        ]
    )

    static func load() -> TimetableConfig {
        let url = AppPaths.file("timetable.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(TimetableConfig.self, from: data),
           !decoded.days.isEmpty,
           decoded.headers.count >= 2 {
            return decoded
        }
        return defaultConfig
    }
}

// MARK: - Single-Layer Timetable Grid Renderer (Zero Subview/CALayer Overhead When Hidden)
private final class TimetableGridView: NSView {
    private static let darkSlateText = NSColor(hex: "#0F172A") ?? .black
    private static let fallbackPalette: [NSColor] = [
        NSColor(srgbRed: 0.85, green: 0.88, blue: 0.98, alpha: 0.92),
        NSColor(srgbRed: 0.84, green: 0.93, blue: 0.86, alpha: 0.92),
        NSColor(srgbRed: 0.92, green: 0.86, blue: 0.98, alpha: 0.92),
        NSColor(srgbRed: 0.98, green: 0.91, blue: 0.78, alpha: 0.92),
        NSColor(srgbRed: 0.98, green: 0.85, blue: 0.87, alpha: 0.92),
        NSColor(srgbRed: 0.82, green: 0.92, blue: 0.98, alpha: 0.92),
        NSColor(srgbRed: 0.97, green: 0.84, blue: 0.92, alpha: 0.92)
    ]

    var config: TimetableConfig?
    var todayName: String = ""

    override var isFlipped: Bool { true }

    private func getMergedItems(for dayName: String, in config: TimetableConfig) -> [TimetableSlot] {
        guard let items = config.schedule[dayName] else { return [] }
        var result: [TimetableSlot] = []
        for item in items {
            if let last = result.last, last.code == item.code, last.startCol + last.span == item.startCol {
                result[result.count - 1].span += item.span
            } else {
                result.append(item)
            }
        }
        return result
    }

    private func colorForSubject(_ code: String, in config: TimetableConfig) -> NSColor {
        let key = code.uppercased()
        if let hex = config.subjectColors?[key], let c = NSColor(hex: hex) {
            return c.withAlphaComponent(0.92)
        }
        // Deterministic pastel color for any custom subject code
        let hash = key.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        return Self.fallbackPalette[abs(hash) % Self.fallbackPalette.count]
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let config = config,
              !config.days.isEmpty,
              config.headers.count >= 2,
              bounds.width > 0,
              bounds.height > 0 else { return }

        let boundsW = bounds.width
        let boundsH = bounds.height
        let numRows = CGFloat(config.days.count + 1)
        let rowH = boundsH / numRows

        let breakSet = Set(config.breakColumns)
        let weights: [CGFloat] = config.headers.indices.map { breakSet.contains($0) ? 0.30 : 1.0 }
        let totalWeight = weights.reduce(0, +)
        guard totalWeight > 0 else { return }

        var colX: [CGFloat] = [0]
        colX.reserveCapacity(weights.count + 1)
        for w in weights {
            colX.append((colX.last ?? 0) + (w / totalWeight) * boundsW)
        }

        let centerPara = NSMutableParagraphStyle()
        centerPara.alignment = .center
        centerPara.lineBreakMode = .byClipping

        func drawCentered(_ text: String, in rect: NSRect, font: NSFont, color: NSColor) {
            guard rect.width > 0, rect.height > 0 else { return }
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

        // 1. Break columns background
        let breakFill = kDim.withAlphaComponent(0.08)
        breakFill.setFill()
        for colIdx in config.breakColumns where colIdx >= 0 && colIdx < config.headers.count {
            let bx1 = colX[colIdx], bw = colX[colIdx + 1] - bx1
            NSRect(x: bx1, y: rowH, width: bw, height: boundsH - rowH).fill()
        }

        // 2. Header row text & divider
        let headerFont = dynamicFont(size: 9.0, weight: .bold)
        for (i, hText) in config.headers.enumerated() {
            let cellX = colX[i], cellW = colX[i + 1] - cellX
            var displayStr = hText
            if breakSet.contains(i) && cellW < 35, let first = hText.first {
                displayStr = String(first)
            }
            drawCentered(displayStr, in: NSRect(x: cellX, y: 0, width: cellW, height: rowH), font: headerFont, color: kText)
        }

        kBorder.setFill()
        NSRect(x: 0, y: rowH - 1.0, width: boundsW, height: 1.0).fill()

        // 3. Days & Classes
        let tileTextColor = (ThemeManager.shared.currentPreset == .glass || ThemeManager.shared.currentTextColor == .white)
            ? Self.darkSlateText
            : kText
        let dayFont = dynamicFont(size: 10, weight: .bold)
        let todayFont = dynamicFont(size: 10, weight: .black)
        let tileSingleFont = dynamicFont(size: 10, weight: .bold)
        let tileSpanFont = dynamicFont(size: 11, weight: .bold)
        let tileBorderColor = kBorder.withAlphaComponent(0.5)
        let rowDividerColor = kBorder.withAlphaComponent(0.20)
        let todayHighlightColor = kAccent.withAlphaComponent(0.15)

        for (rowIdx, dayName) in config.days.enumerated() {
            let y = CGFloat(rowIdx + 1) * rowH
            let isToday = (dayName.caseInsensitiveCompare(todayName) == .orderedSame)

            if isToday {
                todayHighlightColor.setFill()
                NSRect(x: 0, y: y, width: boundsW, height: rowH).fill()
            }

            let dayX = colX[0], dayW = colX[1] - dayX
            drawCentered(
                dayName,
                in: NSRect(x: dayX + 2, y: y, width: max(0, dayW - 4), height: rowH),
                font: isToday ? todayFont : dayFont,
                color: isToday ? kAccent : kText
            )

            for item in getMergedItems(for: dayName, in: config) {
                guard item.startCol >= 1, item.span >= 1, item.startCol + item.span < colX.count else { continue }
                let cx1 = colX[item.startCol], cx2 = colX[item.startCol + item.span], cw = cx2 - cx1
                let boxRect = NSRect(x: cx1 + 2, y: y + 2, width: max(0, cw - 4), height: max(0, rowH - 4))
                guard boxRect.width > 1, boxRect.height > 1 else { continue }

                let fillPath = NSBezierPath(roundedRect: boxRect, xRadius: 4.0, yRadius: 4.0)
                colorForSubject(item.code, in: config).setFill()
                fillPath.fill()

                let strokePath = NSBezierPath(roundedRect: boxRect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.5, yRadius: 3.5)
                strokePath.lineWidth = 1.0
                tileBorderColor.setStroke()
                strokePath.stroke()

                drawCentered(
                    item.code,
                    in: boxRect,
                    font: item.span > 1 ? tileSpanFont : tileSingleFont,
                    color: tileTextColor
                )
            }

            if rowIdx < config.days.count - 1 {
                rowDividerColor.setFill()
                NSRect(x: 0, y: y + rowH - 1.0, width: boundsW, height: 1.0).fill()
            }
        }
    }
}

class TimetableWidgetView: BaseWidgetView {
    private let titleLabel = NSTextField()
    private let cardView   = TimetableGridView()

    init(frame: NSRect) {
        super.init(frame: frame, widgetKey: "timetable")
        build()
        setupDailyRefresh()
    }
    required init?(coder: NSCoder) { fatalError() }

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
        if window?.isVisible == true && cardView.config == nil {
            loadAndRedraw(force: true)
        }
    }

    @objc private func onWindowOcclusionChanged() {
        syncVisibilityState()
    }

    private func syncVisibilityState() {
        guard let win = self.window else { return }
        if win.isVisible {
            if cardView.config == nil {
                loadAndRedraw(force: true)
            } else {
                let today = AppDateFormatters.weekdayFull.string(from: Date())
                if today != cardView.todayName {
                    cardView.todayName = today
                    cardView.needsDisplay = true
                }
            }
        } else {
            // Release config and raster backing store whenever the timetable window is hidden.
            cardView.config = nil
            cardView.todayName = ""
            cardView.layer?.contents = nil
        }
    }

    private func setupDailyRefresh() {
        NotificationCenter.default.addObserver(self, selector: #selector(onDayChanged), name: .NSCalendarDayChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onDayChanged), name: .NSSystemClockDidChange, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(onDayChanged), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func onDayChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if self.window?.isVisible == true {
                self.loadAndRedraw(force: false)
            } else {
                self.cardView.config = nil
                self.cardView.todayName = ""
                self.cardView.layer?.contents = nil
            }
        }
    }

    private func loadAndRedraw(force: Bool) {
        let loaded = TimetableConfig.load()
        let today = AppDateFormatters.weekdayFull.string(from: Date())
        guard force || cardView.config != loaded || cardView.todayName != today else { return }
        cardView.config = loaded
        cardView.todayName = today
        cardView.needsDisplay = true
    }

    private func build() {
        titleLabel.stringValue = "TIMETABLE"
        titleLabel.font = dynamicFont(size: 13, weight: .bold)
        titleLabel.textColor = kText
        titleLabel.isEditable = false; titleLabel.isBordered = false; titleLabel.drawsBackground = false; titleLabel.backgroundColor = .clear
        addSubview(titleLabel)

        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = kRadius / 2
        cardView.layer?.backgroundColor = kSurface.cgColor
        cardView.layer?.borderWidth = kBorderWidth
        cardView.layer?.borderColor = kBorder.cgColor
        cardView.layer?.masksToBounds = true
        addSubview(cardView)
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        titleLabel.frame = NSRect(x: 14, y: h - 26, width: 200, height: 18)
        let cardFrame = NSRect(x: 10, y: 10, width: max(0, w - 20), height: max(0, h - 36))
        if cardView.frame != cardFrame {
            cardView.frame = cardFrame
            if window?.isVisible == true && cardView.config != nil {
                cardView.needsDisplay = true
            }
        }
    }

    override func applyTheme(preset: ThemePreset) {
        cardView.layer?.cornerRadius = preset.cornerRadius / 2
        cardView.layer?.backgroundColor = preset.surfaceColor.cgColor
        cardView.layer?.borderColor = preset.borderColor.cgColor
        cardView.layer?.borderWidth = preset.borderWidth
        titleLabel.textColor = ThemeManager.shared.currentTextColor
        titleLabel.font = dynamicFont(size: 13, weight: .bold)
        if window?.isVisible == true {
            if cardView.config == nil {
                loadAndRedraw(force: true)
            } else {
                cardView.needsDisplay = true
            }
        }
    }
}

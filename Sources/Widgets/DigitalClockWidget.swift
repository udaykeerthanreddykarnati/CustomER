import AppKit
import Foundation

// MARK: - 4. DIGITAL CLOCK WIDGET (Minute-Aligned Timer, Occlusion-Aware, Zero Wasted Redraws)
class DigitalClockView: BaseWidgetView {
    private let timeLabel = NSTextField()
    private let dateLabel = NSTextField()
    private var timer: Timer?
    private var isSleeping = false
    private var lastTimeString = ""
    private var lastDateString = ""
    private var lastDayStamp = -1

    init(frame: NSRect) {
        super.init(frame: frame, widgetKey: "digital_clock")
        build()
        setupObservers()
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit { timer?.invalidate() }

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
            updateTime(force: lastTimeString.isEmpty)
            if !isSleeping && timer == nil {
                scheduleNextMinuteTick()
            }
        }
    }

    private var isEffectivelyVisible: Bool {
        guard let win = self.window, win.isVisible else { return false }
        return win.occlusionState.contains(.visible)
    }

    @objc private func onWindowOcclusionChanged() {
        syncVisibilityState()
    }

    private func syncVisibilityState() {
        if isEffectivelyVisible && !isSleeping {
            updateTime(force: lastTimeString.isEmpty)
            scheduleNextMinuteTick()
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    private func build() {
        timeLabel.font = dynamicFont(size: 42, weight: .bold); timeLabel.textColor = kText; timeLabel.alignment = .center
        timeLabel.isEditable = false; timeLabel.isBordered = false; timeLabel.drawsBackground = false; timeLabel.backgroundColor = .clear
        addSubview(timeLabel)

        dateLabel.font = dynamicFont(size: 12, weight: .bold); dateLabel.textColor = kDim; dateLabel.alignment = .center; dateLabel.tag = 99
        dateLabel.isEditable = false; dateLabel.isBordered = false; dateLabel.drawsBackground = false; dateLabel.backgroundColor = .clear
        addSubview(dateLabel)
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        timeLabel.frame = NSRect(x: 10, y: 32, width: max(0, w - 20), height: 50)
        dateLabel.frame = NSRect(x: 10, y: 12, width: max(0, w - 20), height: 20)
    }

    private func setupObservers() {
        NotificationCenter.default.addObserver(self, selector: #selector(onClockOrDayChanged), name: .NSCalendarDayChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onClockOrDayChanged), name: .NSSystemClockDidChange, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(onSleep), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(onWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    private func scheduleNextMinuteTick() {
        timer?.invalidate()
        guard isEffectivelyVisible && !isSleeping else {
            timer = nil
            return
        }
        let now = Date()
        let cal = Calendar.current
        let secs = cal.component(.second, from: now)
        let nanos = cal.component(.nanosecond, from: now)
        let delay = max(0.25, 60.0 - Double(secs) - Double(nanos) / 1_000_000_000.0 + 0.05)
        let t = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            guard self.isEffectivelyVisible && !self.isSleeping else {
                self.timer = nil
                return
            }
            self.updateTime(force: false)
            self.scheduleNextMinuteTick()
        }
        t.tolerance = 0.2
        timer = t
    }

    @objc private func onSleep() {
        isSleeping = true
        timer?.invalidate()
        timer = nil
    }

    @objc private func onWake() {
        isSleeping = false
        guard isEffectivelyVisible else { return }
        updateTime(force: true)
        scheduleNextMinuteTick()
    }

    @objc private func onClockOrDayChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isEffectivelyVisible && !self.isSleeping else { return }
            self.updateTime(force: true)
            self.scheduleNextMinuteTick()
        }
    }

    private func updateTime(force: Bool) {
        let now = Date()
        let newTime = AppDateFormatters.timeHHmm.string(from: now)
        if force || newTime != lastTimeString {
            lastTimeString = newTime
            timeLabel.stringValue = newTime
        }

        let comps = Calendar.current.dateComponents([.year, .month, .day], from: now)
        let dayStamp = (comps.year ?? 0) * 10000 + (comps.month ?? 0) * 100 + (comps.day ?? 0)
        if force || dayStamp != lastDayStamp {
            lastDayStamp = dayStamp
            let newDate = AppDateFormatters.fullDate.string(from: now).uppercased()
            if force || newDate != lastDateString {
                lastDateString = newDate
                dateLabel.stringValue = newDate
            }
        }
    }

    override func applyTheme(preset: ThemePreset) {
        updateThemeRecursively(preset: preset)
        if window?.isVisible == true {
            updateTime(force: true)
        }
    }
}

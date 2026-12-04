// Dynamic Notch widget — design & UX inspired by boring.notch by TheBoredTeam
// Reference: https://github.com/TheBoredTeam/boring.notch
// Implemented natively in AppKit/CoreAnimation for CustomER's live theme engine.

import AppKit
import Foundation
import ImageIO
import IOKit.ps

// MARK: - Hardware Notch Geometry Detection
struct NotchGeometry {
    let screenFrame: NSRect
    let hardwareWidth: CGFloat
    let hardwareHeight: CGFloat
    let hasPhysicalNotch: Bool

    static func current(for screen: NSScreen? = NSScreen.main) -> NotchGeometry {
        let s = screen ?? NSScreen.screens.first
        let frame = s?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        if let s = s,
           s.safeAreaInsets.top > 0,
           let left = s.auxiliaryTopLeftArea,
           let right = s.auxiliaryTopRightArea {
            let notchW = max(160, frame.width - left.width - right.width)
            let notchH = max(30, s.safeAreaInsets.top)
            return NotchGeometry(screenFrame: frame, hardwareWidth: notchW, hardwareHeight: notchH, hasPhysicalNotch: true)
        }

        return NotchGeometry(screenFrame: frame, hardwareWidth: 185, hardwareHeight: 32, hasPhysicalNotch: false)
    }

    /// Generates an authentic BoringNotch silhouette with concave top ears that merge into the top screen bezel
    /// and convex rounded bottom corners. Constant segment count enables buttery CoreAnimation path morphing.
    static func makeNotchPath(in rect: CGRect, topEarRadius tR: CGFloat, bottomRadius bR: CGFloat) -> CGPath {
        guard rect.width > 0, rect.height > 0 else { return CGMutablePath() }
        let path = CGMutablePath()
        let L = rect.minX
        let R = rect.maxX
        let B = rect.minY
        let T = rect.maxY

        let safeTR = max(0, min(tR, rect.width * 0.2, rect.height * 0.45))
        let safeBR = max(0, min(bR, (rect.width - 2 * safeTR) * 0.45, rect.height - safeTR))

        // Start at top-left outer ear tip (flush with screen top edge)
        path.move(to: CGPoint(x: L, y: T))
        // Concave top-left ear curving smoothly downward into left vertical wall
        path.addQuadCurve(to: CGPoint(x: L + safeTR, y: T - safeTR), control: CGPoint(x: L + safeTR, y: T))
        // Left vertical wall
        path.addLine(to: CGPoint(x: L + safeTR, y: B + safeBR))
        // Convex bottom-left corner
        path.addQuadCurve(to: CGPoint(x: L + safeTR + safeBR, y: B), control: CGPoint(x: L + safeTR, y: B))
        // Bottom edge
        path.addLine(to: CGPoint(x: R - safeTR - safeBR, y: B))
        // Convex bottom-right corner
        path.addQuadCurve(to: CGPoint(x: R - safeTR, y: B + safeBR), control: CGPoint(x: R - safeTR, y: B))
        // Right vertical wall
        path.addLine(to: CGPoint(x: R - safeTR, y: T - safeTR))
        // Concave top-right ear curving smoothly outward into top screen edge
        path.addQuadCurve(to: CGPoint(x: R, y: T), control: CGPoint(x: R - safeTR, y: T))
        path.closeSubpath()
        return path
    }
}

// MARK: - Equalizer Bars (GPU Layer-Backed, Zero Raster Backing Store)
final class NotchEqualizerView: NSView {
    var isPlaying: Bool = false {
        didSet {
            guard oldValue != isPlaying else { return }
            isPlaying ? start() : stop()
        }
    }
    var barColor: NSColor = .white {
        didSet { updateBarColors() }
    }

    private let barLayers: [CALayer] = (0..<4).map { _ in
        let bar = CALayer()
        bar.cornerRadius = 1.2
        return bar
    }
    private var barHeights: [CGFloat] = [0.22, 0.22, 0.22, 0.22]
    private var animTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        for bar in barLayers {
            bar.backgroundColor = barColor.cgColor
            layer?.addSublayer(bar)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit { animTimer?.invalidate() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            animTimer?.invalidate()
            animTimer = nil
        } else if isPlaying && animTimer == nil {
            start()
        }
    }

    override func layout() {
        super.layout()
        updateBarFrames()
    }

    private func start() {
        guard animTimer == nil, window != nil else { return }
        barHeights = [0.35, 0.75, 0.50, 0.90]
        updateBarFrames()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.16, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.barHeights = (0..<4).map { _ in CGFloat.random(in: 0.22...1.0) }
            self.updateBarFrames()
        }
        timer.tolerance = 0.04
        animTimer = timer
    }

    private func stop() {
        animTimer?.invalidate()
        animTimer = nil
        barHeights = [0.22, 0.22, 0.22, 0.22]
        updateBarFrames()
    }

    private func updateBarColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let cg = barColor.cgColor
        for bar in barLayers {
            bar.backgroundColor = cg
        }
        CATransaction.commit()
    }

    private func updateBarFrames() {
        let w = bounds.width
        let maxH = bounds.height
        guard w > 0, maxH > 0 else { return }
        let barCount = barLayers.count
        let gap: CGFloat = 2.0
        let barW = max(1.0, (w - CGFloat(barCount - 1) * gap) / CGFloat(barCount))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in 0..<barCount {
            let h = max(2.5, maxH * barHeights[i])
            barLayers[i].frame = CGRect(
                x: CGFloat(i) * (barW + gap),
                y: (maxH - h) / 2.0,
                width: barW,
                height: h
            )
        }
        CATransaction.commit()
    }
}

// MARK: - Scrubbable Themed Progress Bar (GPU Layer-Backed, Zero Raster Backing Store)
final class NotchProgressView: NSView {
    private var _progress: CGFloat = 0.0
    var progress: CGFloat {
        get { _progress }
        set {
            let clamped = max(0.0, min(1.0, newValue.isFinite ? newValue : 0.0))
            guard abs(_progress - clamped) > 0.0005 else { return }
            _progress = clamped
            updateFillFrame()
        }
    }
    private(set) var isScrubbing = false
    var onScrub: ((CGFloat) -> Void)?
    var onSeek: ((CGFloat) -> Void)?

    private let trackLayer = CALayer()
    private let fillLayer = CALayer()
    private let trackHeight: CGFloat = 5.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        trackLayer.borderWidth = 1.0
        layer?.addSublayer(trackLayer)
        layer?.addSublayer(fillLayer)
        applyTheme()
    }
    required init?(coder: NSCoder) { fatalError() }

    func applyTheme() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.backgroundColor = kSurface.cgColor
        trackLayer.borderColor = kBorder.withAlphaComponent(0.55).cgColor
        fillLayer.backgroundColor = kAccent.cgColor
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let trackY = (bounds.height - trackHeight) / 2.0
        trackLayer.frame = CGRect(x: 0, y: trackY, width: bounds.width, height: trackHeight)
        let fillW = max(0, min(bounds.width * _progress, bounds.width))
        fillLayer.frame = CGRect(x: 0, y: trackY, width: fillW, height: trackHeight)
        CATransaction.commit()
    }

    private func updateFillFrame() {
        guard bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let trackY = (bounds.height - trackHeight) / 2.0
        let fillW = max(0, min(bounds.width * _progress, bounds.width))
        fillLayer.frame = CGRect(x: 0, y: trackY, width: fillW, height: trackHeight)
        CATransaction.commit()
    }

    private func fractionFromEvent(_ event: NSEvent) -> CGFloat {
        let loc = convert(event.locationInWindow, from: nil)
        return max(0, min(1, loc.x / max(1, bounds.width)))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        isScrubbing = true
        let frac = fractionFromEvent(event)
        progress = frac
        onScrub?(frac)
    }

    override func mouseDragged(with event: NSEvent) {
        let frac = fractionFromEvent(event)
        progress = frac
        onScrub?(frac)
    }

    override func mouseUp(with event: NSEvent) {
        let frac = fractionFromEvent(event)
        progress = frac
        isScrubbing = false
        onSeek?(frac)
    }
}

// MARK: - Shelf File Card (Drag Out / Click to Open / Remove)
final class ShelfItemView: NSView, NSDraggingSource {
    let fileURL: URL
    var onRemove: ((URL) -> Void)?

    private let iconView = NSImageView()
    private let nameLabel = NSTextField()
    private let removeBtn = NSButton()
    private var mouseDownPoint: NSPoint = .zero
    private var didStartDrag = false

    init(url: URL) {
        self.fileURL = url
        super.init(frame: .zero)
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    private static func makeCompactFileIcon(forPath path: String, pointSize: CGFloat = 34) -> NSImage {
        autoreleasepool {
            let raw = NSWorkspace.shared.icon(forFile: path)
            let targetPt = NSSize(width: pointSize, height: pointSize)
            let px = Int(ceil(pointSize * 2.0))
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: px,
                pixelsHigh: px,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else {
                raw.size = targetPt
                return raw
            }
            rep.size = targetPt
            NSGraphicsContext.saveGraphicsState()
            if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.current = ctx
                ctx.imageInterpolation = .high
                raw.draw(in: NSRect(origin: .zero, size: targetPt), from: .zero, operation: .copy, fraction: 1.0)
            }
            NSGraphicsContext.restoreGraphicsState()
            let img = NSImage(size: targetPt)
            img.addRepresentation(rep)
            return img
        }
    }

    private func build() {
        wantsLayer = true

        iconView.image = Self.makeCompactFileIcon(forPath: fileURL.path)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        nameLabel.stringValue = fileURL.lastPathComponent
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.isEditable = false
        nameLabel.isBordered = false
        nameLabel.backgroundColor = .clear
        addSubview(nameLabel)

        removeBtn.title = "✕"
        removeBtn.isBordered = false
        removeBtn.refusesFirstResponder = true
        removeBtn.target = self
        removeBtn.action = #selector(removeTapped)
        addSubview(removeBtn)

        applyTheme()
    }

    func applyTheme() {
        layer?.backgroundColor = kSurface.cgColor
        layer?.borderColor = kBorder.cgColor
        layer?.borderWidth = kBorderWidth
        nameLabel.font = dynamicFont(size: 9.5, weight: .bold)
        nameLabel.textColor = kText
        removeBtn.font = dynamicFont(size: 8.5, weight: .bold)
        removeBtn.contentTintColor = kDim
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        iconView.frame = NSRect(x: (w - 34) / 2, y: h - 46, width: 34, height: 34)
        nameLabel.frame = NSRect(x: 4, y: 6, width: w - 8, height: 22)
        removeBtn.frame = NSRect(x: w - 18, y: h - 18, width: 16, height: 16)
    }

    @objc private func removeTapped() { onRemove?(fileURL) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if hypot(pt.x - mouseDownPoint.x, pt.y - mouseDownPoint.y) < 4 { return }
        didStartDrag = true

        let item = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        let icon = iconView.image ?? NSWorkspace.shared.icon(forFile: fileURL.path)
        item.setDraggingFrame(NSRect(x: pt.x - 20, y: pt.y - 20, width: 40, height: 40), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if !didStartDrag && event.clickCount == 2 {
            NSWorkspace.shared.open(fileURL)
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .link] : .copy
    }
}

private final class FirstMouseContainerView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Non-Activating Top Notch Panel (Responds on First Click, Never Steals App Focus)
class NotchWidgetWindow: NSPanel {
    var allowKeyForInput: Bool = false
    override var canBecomeKey: Bool { allowKeyForInput }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

// MARK: - BoringNotch-Inspired Themed Notch View
class NotchWidgetView: NSView, NSTextFieldDelegate {
    let widgetKey = "notch"

    private enum NotchState {
        case idle          // Exact physical notch size (invisible blend when no music)
        case liveActivity  // Physical notch + Left Album Art & Right Live Equalizer wings
        case sneak         // Brief track-change banner peek
        case open          // Full expanded CustomER-themed panel (Home, Pomo & Shelf tabs)
    }

    private enum NotchTab { case home, pomo, shelf }

    private struct ThemeSignature: Equatable {
        let preset: ThemePreset
        let bgHex: String
        let textHex: String
        let accentHex: String
        let fontName: String?

        static func current() -> ThemeSignature {
            let tm = ThemeManager.shared
            return ThemeSignature(
                preset: tm.currentPreset,
                bgHex: tm.currentBgColor.toHex(),
                textHex: tm.currentTextColor.toHex(),
                accentHex: tm.currentAccentColor.toHex(),
                fontName: tm.customFontName
            )
        }
    }

    private struct GlanceSignature: Equatable {
        struct TaskRow: Equatable {
            let id: UUID
            let title: String
            let isStarred: Bool
        }
        let timeString: String
        let rows: [TaskRow]
        let activeCount: Int
        let eventsLine: String
        let theme: ThemeSignature
        let containerWidth: Int
        let containerHeight: Int
    }

    private static let pomoFocusDefaultsKey = "pomo_focus_duration_sec"
    private static let pomoFontLarge = NSFont.monospacedDigitSystemFont(ofSize: 36, weight: .bold)
    private static let pomoFontCompact = NSFont.monospacedDigitSystemFont(ofSize: 31, weight: .bold)
    private static let starTaskColor = NSColor(hex: "#F59E0B")
    private static let chargingBorderColor = NSColor(hex: "#10B981")
    private static let prevSymbol = makeMediaSymbol("backward.end.fill", description: "Previous track")
    private static let playSymbol = makeMediaSymbol("play.fill", description: "Play")
    private static let pauseSymbol = makeMediaSymbol("pause.fill", description: "Pause")
    private static let nextSymbol = makeMediaSymbol("forward.end.fill", description: "Next track")

    private static func makeMediaSymbol(_ name: String, description: String) -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        let img = NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(cfg)
        img?.isTemplate = true
        return img
    }

    private var state: NotchState = .idle
    private var activeTab: NotchTab = .home
    private var isPinned = false
    private var isDraggingFileOver = false
    private var geometry = NotchGeometry.current()

    // Initial compact idle window size — NSWindow shrinks/grows dynamically with notch state
    // so collapsed states NEVER block clicks over apps below the menu bar.
    static func idleWindowSize(for geom: NotchGeometry) -> NSSize {
        NSSize(width: geom.hardwareWidth + 72, height: ceil(geom.hardwareHeight))
    }

    private let openWidth: CGFloat = 570
    private let openHeight: CGFloat = 196

    // CoreAnimation notch silhouette layers
    private let shapeLayer = CAShapeLayer()
    private let strokeLayer = CAShapeLayer()
    private let cameraCapLayer = CAShapeLayer()
    private let contentMaskLayer = CAShapeLayer()
    private let contentHost = FirstMouseContainerView()

    // Compact Live-Activity / Sneak views (flanking physical notch)
    private let compactArtView = NSImageView()
    private let compactEqView = NotchEqualizerView()
    private let compactPomoTag = NSTextField()
    private let compactPomoTime = NSTextField()
    private let sneakLabel = NSTextField()

    // Lazy-built flags for expanded UI sections (saves ~43 views/layers while collapsed at startup)
    private var headerBuilt = false
    private var homeBuilt = false
    private var pomoBuilt = false
    private var shelfBuilt = false

    // Expanded header (flanking physical camera cap)
    private let headerContainer = FirstMouseContainerView()
    private let homeTabBtn = NSButton()
    private let pomoTabBtn = NSButton()
    private let shelfTabBtn = NSButton()
    private let batteryBadge = NSTextField()
    private let pinBtn = NSButton()
    private let themeBtn = NSButton()

    // Tab 1: Home (Left: Media Player, Right: Tasks & Today)
    private let homeContainer = FirstMouseContainerView()
    private let mediaCard = NSView()
    private let artView = NSImageView()
    private let playerSourceBadge = NSTextField()
    private let trackLabel = NSTextField()
    private let artistLabel = NSTextField()
    private let progressBar = NotchProgressView()
    private let currTimeLabel = NSTextField()
    private let durTimeLabel = NSTextField()
    private let prevBtn = NSButton()
    private let playBtn = NSButton()
    private let nextBtn = NSButton()
    private let openEqView = NotchEqualizerView()
    private let offlineLabel = NSTextField()

    private let glanceCard = NSView()
    private let glanceHeaderLabel = NSTextField()
    private let glanceDateLabel = NSTextField()
    private let glanceTasksContainer = NSView()
    private let glanceEventsLabel = NSTextField()
    private var lastGlanceSignature: GlanceSignature?

    // Tab 2: Minimal Pomodoro Focus Timer
    private let pomoContainer = FirstMouseContainerView()
    private let pomoCard = NSView()
    private let pomoModeBtn = NSButton()
    private let pomoTimeLabel = NSTextField()
    private let pomoCustomField = NSTextField()
    private let pomoPreset25Btn = NSButton()
    private let pomoPreset50Btn = NSButton()
    private let pomoPreset5Btn = NSButton()
    private let pomoStartBtn = NSButton()
    private let pomoResetBtn = NSButton()

    private var pomoFocusDurationSec: Int = 25 * 60
    private var pomoDurationSec: Int = 25 * 60
    private var pomoRemainingSec: Int = 25 * 60
    private var pomoIsBreak: Bool = false
    private var pomoRunning: Bool = false
    private var isEditingPomoTime: Bool = false
    private var pomoEndDate: Date?
    private var pomoTimer: Timer?

    // Tab 3: Shelf (Drag & Drop File Staging + AirDrop)
    private let shelfContainer = FirstMouseContainerView()
    private let shelfDropBox = NSView()
    private let shelfEmptyLabel = NSTextField()
    private let shelfScroll = NSScrollView()
    private let shelfContent = NSView()
    private let airDropBtn = NSButton()
    private let clearShelfBtn = NSButton()
    private var shelfURLs: [URL] = []

    // Media state
    private enum MediaSource { case none, spotify, appleMusic }
    private var mediaSource: MediaSource = .none
    private var isPlaying = false
    private var currentTrack = ""
    private var currentArtist = ""
    private var currentArtUrl = ""
    private var currentTrackURI = ""
    private var currentPosition: Double = 0
    private var currentDuration: Double = 1
    private var playbackAnchorPosition: Double = 0
    private var playbackAnchorDate: Date = Date()
    private var lastMediaSyncDate: Date = .distantPast
    private var mediaQueryGen: Int = 0
    private var cachedOpenArtImage: NSImage?
    private var artTask: URLSessionDataTask?
    private var artSession: URLSession?

    // Timers, work items, observers & transition state
    private var localTickTimer: Timer?
    private var openWatchdogTimer: Timer?
    private var resyncCounter = 0
    private var hoverCloseWorkItem: DispatchWorkItem?
    private var sneakDismissWorkItem: DispatchWorkItem?
    private var delayedShrinkWorkItem: DispatchWorkItem?
    private var appleMusicRefreshWorkItem: DispatchWorkItem?
    private var mediaActionRefreshWorkItem: DispatchWorkItem?
    private var lastOpenedAt: Date = .distantPast
    private var currentTrackingArea: NSTrackingArea?
    private var currentNotchRect: NSRect = .zero
    private var powerRunLoopSource: CFRunLoopSource?
    private var globalClickMonitor: Any?
    private weak var observedWindow: NSWindow?
    private var isTransitioningWindowFrame = false
    private var isAnimatingCollapse = false
    private var transitionGen: Int = 0
    private var lastLaidOutSize: NSSize = .zero
    private var lastAppliedThemeSignature: ThemeSignature?
    private var lastBatteryCharging: Bool = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        let savedFocusSec = UserDefaults.standard.integer(forKey: Self.pomoFocusDefaultsKey)
        if savedFocusSec >= 60 && savedFocusSec <= 180 * 60 {
            pomoFocusDurationSec = savedFocusSec
            pomoDurationSec = savedFocusSec
            pomoRemainingSec = savedFocusSec
        }
        buildBase()
        lastAppliedThemeSignature = ThemeSignature.current()
        applyThemeColors()
        setupObservers()
        refreshMediaState()
        applyState(.idle, animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        localTickTimer?.invalidate()
        openWatchdogTimer?.invalidate()
        pomoTimer?.invalidate()
        artTask?.cancel()
        artSession?.invalidateAndCancel()
        hoverCloseWorkItem?.cancel()
        sneakDismissWorkItem?.cancel()
        delayedShrinkWorkItem?.cancel()
        appleMusicRefreshWorkItem?.cancel()
        mediaActionRefreshWorkItem?.cancel()
        if let src = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode)
            CFRunLoopSourceInvalidate(src)
        }
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
        }
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let oldWin = observedWindow {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: oldWin)
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: oldWin)
            observedWindow = nil
        }
        if let newWin = window {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(onWindowDidResignKey),
                name: NSWindow.didResignKeyNotification,
                object: newWin
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(onWindowOcclusionChanged),
                name: NSWindow.didChangeOcclusionStateNotification,
                object: newWin
            )
            observedWindow = newWin
        }
        updateEqualizerAnimations()
        updateLocalTicker()
    }

    // MARK: - Build Base & Lazy Expanded View Hierarchy
    private func buildBase() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        registerForDraggedTypes([.fileURL])

        shapeLayer.fillColor = NSColor.black.cgColor
        layer?.addSublayer(shapeLayer)

        strokeLayer.fillColor = NSColor.clear.cgColor
        strokeLayer.lineWidth = 1.0
        layer?.addSublayer(strokeLayer)

        contentHost.wantsLayer = true
        contentHost.layer?.backgroundColor = NSColor.clear.cgColor
        contentHost.layer?.mask = contentMaskLayer
        addSubview(contentHost)

        // Subtle black camera island cap over the physical webcam cutout when expanded in light themes
        cameraCapLayer.fillColor = NSColor.black.cgColor
        contentHost.layer?.addSublayer(cameraCapLayer)

        buildCompactWings()
    }

    private func buildCompactWings() {
        compactArtView.wantsLayer = true
        compactArtView.layer?.cornerRadius = 4
        compactArtView.layer?.masksToBounds = true
        compactArtView.imageScaling = .scaleAxesIndependently
        contentHost.addSubview(compactArtView)

        compactEqView.barColor = kAccent
        contentHost.addSubview(compactEqView)

        let tagCell = CenteredTextFieldCell(textCell: "FOC")
        tagCell.alignment = .center
        tagCell.font = dynamicFont(size: 9, weight: .bold)
        compactPomoTag.cell = tagCell
        compactPomoTag.font = dynamicFont(size: 9, weight: .bold)
        compactPomoTag.alignment = .center
        compactPomoTag.isEditable = false
        compactPomoTag.isBordered = false
        compactPomoTag.drawsBackground = false
        compactPomoTag.backgroundColor = .clear
        contentHost.addSubview(compactPomoTag)

        let timeCell = CenteredTextFieldCell(textCell: formatPomoTime(pomoRemainingSec))
        timeCell.alignment = .center
        timeCell.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)
        compactPomoTime.cell = timeCell
        compactPomoTime.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)
        compactPomoTime.textColor = .white
        compactPomoTime.alignment = .center
        compactPomoTime.isEditable = false
        compactPomoTime.isBordered = false
        compactPomoTime.drawsBackground = false
        compactPomoTime.backgroundColor = .clear
        contentHost.addSubview(compactPomoTime)

        sneakLabel.font = dynamicFont(size: 10.5, weight: .bold)
        sneakLabel.textColor = .white
        sneakLabel.alignment = .center
        sneakLabel.lineBreakMode = .byTruncatingTail
        sneakLabel.isEditable = false
        sneakLabel.isBordered = false
        sneakLabel.backgroundColor = .clear
        contentHost.addSubview(sneakLabel)
    }

    private func ensureHeaderBuilt() {
        guard !headerBuilt else { return }
        headerBuilt = true
        headerContainer.alphaValue = 0
        headerContainer.isHidden = true
        contentHost.addSubview(headerContainer)

        setupTabBtn(homeTabBtn, title: "HOME", action: #selector(selectHomeTab))
        setupTabBtn(pomoTabBtn, title: pomoRunning ? formatPomoTime(pomoRemainingSec) : "POMO", action: #selector(selectPomoTab))
        setupTabBtn(shelfTabBtn, title: shelfURLs.isEmpty ? "SHELF" : "SHELF (\(shelfURLs.count))", action: #selector(selectShelfTab))

        let batCell = CenteredTextFieldCell(textCell: "")
        batCell.alignment = .center
        batCell.font = dynamicFont(size: 9.5, weight: .bold)
        batteryBadge.cell = batCell
        batteryBadge.isEditable = false
        batteryBadge.isBordered = false
        batteryBadge.drawsBackground = false
        batteryBadge.backgroundColor = .clear
        batteryBadge.wantsLayer = true
        headerContainer.addSubview(batteryBadge)

        pinBtn.title = isPinned ? "PIN*" : "PIN"
        pinBtn.font = dynamicFont(size: 9, weight: .bold)
        pinBtn.isBordered = false
        pinBtn.wantsLayer = true
        pinBtn.refusesFirstResponder = true
        pinBtn.target = self
        pinBtn.action = #selector(togglePin)
        headerContainer.addSubview(pinBtn)

        themeBtn.title = "THEME"
        themeBtn.font = dynamicFont(size: 9, weight: .bold)
        themeBtn.isBordered = false
        themeBtn.wantsLayer = true
        themeBtn.refusesFirstResponder = true
        themeBtn.target = self
        themeBtn.action = #selector(cycleThemePreset)
        headerContainer.addSubview(themeBtn)

        applyHeaderThemeColors()
    }

    private func setupTabBtn(_ btn: NSButton, title: String, action: Selector) {
        btn.title = title
        btn.font = dynamicFont(size: 9.5, weight: .bold)
        btn.isBordered = false
        btn.wantsLayer = true
        btn.refusesFirstResponder = true
        btn.target = self
        btn.action = action
        headerContainer.addSubview(btn)
    }

    private func ensureTabBuilt(_ tab: NotchTab) {
        switch tab {
        case .home:  ensureHomeTabBuilt()
        case .pomo:  ensurePomoTabBuilt()
        case .shelf: ensureShelfTabBuilt()
        }
    }

    private func ensureHomeTabBuilt() {
        guard !homeBuilt else { return }
        homeBuilt = true
        homeContainer.alphaValue = 0
        homeContainer.isHidden = true
        contentHost.addSubview(homeContainer)

        // Left: Media Card
        mediaCard.wantsLayer = true
        homeContainer.addSubview(mediaCard)

        artView.wantsLayer = true
        artView.layer?.masksToBounds = true
        artView.imageScaling = .scaleAxesIndependently
        artView.image = cachedOpenArtImage
        mediaCard.addSubview(artView)

        playerSourceBadge.isEditable = false
        playerSourceBadge.isBordered = false
        playerSourceBadge.backgroundColor = .clear
        mediaCard.addSubview(playerSourceBadge)

        trackLabel.lineBreakMode = .byTruncatingTail
        trackLabel.isEditable = false
        trackLabel.isBordered = false
        trackLabel.backgroundColor = .clear
        mediaCard.addSubview(trackLabel)

        artistLabel.lineBreakMode = .byTruncatingTail
        artistLabel.isEditable = false
        artistLabel.isBordered = false
        artistLabel.backgroundColor = .clear
        mediaCard.addSubview(artistLabel)

        progressBar.onScrub = { [weak self] frac in
            guard let self = self else { return }
            let previewSec = Double(frac) * self.currentDuration
            self.currTimeLabel.stringValue = self.fmtTime(previewSec)
        }
        progressBar.onSeek = { [weak self] frac in
            self?.seekTo(fraction: frac)
        }
        mediaCard.addSubview(progressBar)

        currTimeLabel.isEditable = false
        currTimeLabel.isBordered = false
        currTimeLabel.backgroundColor = .clear
        mediaCard.addSubview(currTimeLabel)

        durTimeLabel.alignment = .right
        durTimeLabel.isEditable = false
        durTimeLabel.isBordered = false
        durTimeLabel.backgroundColor = .clear
        mediaCard.addSubview(durTimeLabel)

        setupMediaBtn(prevBtn, symbol: Self.prevSymbol, fallbackTitle: "|<", action: #selector(onPrev))
        setupMediaBtn(playBtn, symbol: isPlaying ? Self.pauseSymbol : Self.playSymbol, fallbackTitle: isPlaying ? "||" : ">", action: #selector(onPlayPause))
        setupMediaBtn(nextBtn, symbol: Self.nextSymbol, fallbackTitle: ">|", action: #selector(onNext))

        mediaCard.addSubview(openEqView)

        offlineLabel.stringValue = "No Media Playing\nPlay Spotify or Apple Music"
        offlineLabel.alignment = .center
        offlineLabel.maximumNumberOfLines = 2
        offlineLabel.isEditable = false
        offlineLabel.isBordered = false
        offlineLabel.backgroundColor = .clear
        mediaCard.addSubview(offlineLabel)

        // Right: CustomER Glance Card (Live Tasks + Calendar Count)
        glanceCard.wantsLayer = true
        homeContainer.addSubview(glanceCard)

        glanceHeaderLabel.stringValue = "TASKS"
        glanceHeaderLabel.isEditable = false
        glanceHeaderLabel.isBordered = false
        glanceHeaderLabel.backgroundColor = .clear
        glanceCard.addSubview(glanceHeaderLabel)

        glanceDateLabel.alignment = .right
        glanceDateLabel.isEditable = false
        glanceDateLabel.isBordered = false
        glanceDateLabel.backgroundColor = .clear
        glanceCard.addSubview(glanceDateLabel)

        glanceCard.addSubview(glanceTasksContainer)

        glanceEventsLabel.isEditable = false
        glanceEventsLabel.isBordered = false
        glanceEventsLabel.backgroundColor = .clear
        glanceCard.addSubview(glanceEventsLabel)

        applyHomeThemeColors()
        syncMediaViewsToCurrentState()
    }

    private func setupMediaBtn(_ btn: NSButton, symbol: NSImage?, fallbackTitle: String, action: Selector) {
        if let symbol = symbol {
            btn.image = symbol
            btn.imagePosition = .imageOnly
            btn.title = ""
        } else {
            btn.title = fallbackTitle
            btn.imagePosition = .noImage
        }
        btn.isBordered = false
        btn.wantsLayer = true
        btn.refusesFirstResponder = true
        btn.target = self
        btn.action = action
        mediaCard.addSubview(btn)
    }

    private func updatePlayButtonGlyph(playing: Bool) {
        if let symbol = playing ? Self.pauseSymbol : Self.playSymbol {
            playBtn.image = symbol
            playBtn.imagePosition = .imageOnly
            playBtn.title = ""
        } else {
            playBtn.title = playing ? "||" : ">"
            playBtn.imagePosition = .noImage
        }
    }

    private func ensurePomoTabBuilt() {
        guard !pomoBuilt else { return }
        pomoBuilt = true
        pomoContainer.alphaValue = 0
        pomoContainer.isHidden = true
        contentHost.addSubview(pomoContainer)

        pomoCard.wantsLayer = true
        pomoContainer.addSubview(pomoCard)

        pomoModeBtn.title = pomoIsBreak ? "BREAK" : "FOCUS"
        pomoModeBtn.alignment = .left
        pomoModeBtn.isBordered = false
        pomoModeBtn.wantsLayer = true
        pomoModeBtn.refusesFirstResponder = true
        pomoModeBtn.target = self
        pomoModeBtn.action = #selector(togglePomoMode)
        pomoCard.addSubview(pomoModeBtn)

        let initialTime = formatPomoTime(pomoRemainingSec)
        let timerCell = CenteredTextFieldCell(textCell: initialTime)
        timerCell.alignment = .left
        timerCell.font = Self.pomoFontLarge
        pomoTimeLabel.cell = timerCell
        pomoTimeLabel.font = Self.pomoFontLarge
        pomoTimeLabel.alignment = .left
        pomoTimeLabel.isEditable = false
        pomoTimeLabel.isBordered = false
        pomoTimeLabel.drawsBackground = false
        pomoTimeLabel.backgroundColor = .clear
        pomoCard.addSubview(pomoTimeLabel)

        pomoCustomField.isEditable = true
        pomoCustomField.isSelectable = true
        pomoCustomField.isBordered = false
        pomoCustomField.drawsBackground = false
        pomoCustomField.wantsLayer = true
        pomoCustomField.focusRingType = .none
        pomoCustomField.alignment = .center
        pomoCustomField.font = NSFont.monospacedDigitSystemFont(ofSize: 28, weight: .bold)
        pomoCustomField.placeholderString = "25"
        pomoCustomField.delegate = self
        pomoCustomField.isHidden = true
        pomoCard.addSubview(pomoCustomField)

        setupPomoBtn(pomoPreset25Btn, title: "25m", fontSize: 10, action: #selector(selectPomo25))
        setupPomoBtn(pomoPreset50Btn, title: "50m", fontSize: 10, action: #selector(selectPomo50))
        setupPomoBtn(pomoPreset5Btn, title: "5m", fontSize: 10, action: #selector(selectPomo5))
        setupPomoBtn(pomoStartBtn, title: pomoRunning ? "PAUSE" : "START", fontSize: 11, action: #selector(togglePomo))
        setupPomoBtn(pomoResetBtn, title: "RESET", fontSize: 10, action: #selector(resetPomo))

        applyPomoThemeColors()
        updatePomoUI()
    }

    private func setupPomoBtn(_ btn: NSButton, title: String, fontSize: CGFloat, action: Selector) {
        btn.title = title
        btn.font = dynamicFont(size: fontSize, weight: .bold)
        btn.isBordered = false
        btn.wantsLayer = true
        btn.refusesFirstResponder = true
        btn.target = self
        btn.action = action
        pomoCard.addSubview(btn)
    }

    private func ensureShelfTabBuilt() {
        guard !shelfBuilt else { return }
        shelfBuilt = true
        shelfContainer.alphaValue = 0
        shelfContainer.isHidden = true
        contentHost.addSubview(shelfContainer)

        shelfDropBox.wantsLayer = true
        shelfContainer.addSubview(shelfDropBox)

        shelfEmptyLabel.stringValue = "DROP FILES HERE TO STAGE OR AIRDROP\nDrag files out anytime into any app"
        shelfEmptyLabel.alignment = .center
        shelfEmptyLabel.maximumNumberOfLines = 2
        shelfEmptyLabel.isEditable = false
        shelfEmptyLabel.isBordered = false
        shelfEmptyLabel.backgroundColor = .clear
        shelfDropBox.addSubview(shelfEmptyLabel)

        shelfScroll.hasHorizontalScroller = true
        shelfScroll.autohidesScrollers = true
        shelfScroll.drawsBackground = false
        shelfScroll.documentView = shelfContent
        shelfDropBox.addSubview(shelfScroll)

        airDropBtn.title = "AirDrop All"
        airDropBtn.isBordered = false
        airDropBtn.wantsLayer = true
        airDropBtn.refusesFirstResponder = true
        airDropBtn.target = self
        airDropBtn.action = #selector(airDropShelvedFiles)
        shelfContainer.addSubview(airDropBtn)

        clearShelfBtn.title = "Clear Shelf"
        clearShelfBtn.isBordered = false
        clearShelfBtn.wantsLayer = true
        clearShelfBtn.refusesFirstResponder = true
        clearShelfBtn.target = self
        clearShelfBtn.action = #selector(clearShelf)
        shelfContainer.addSubview(clearShelfBtn)

        applyShelfThemeColors()
        rebuildShelfCards()
    }

    private var collapsedTargetState: NotchState {
        ((mediaSource != .none && isPlaying) || pomoRunning) ? .liveActivity : .idle
    }

    // MARK: - Notch Rect Calculations, Dynamic Window Sizing & Layout
    private func windowSize(for targetState: NotchState) -> NSSize {
        let hw = geometry.hardwareWidth
        let hh = geometry.hardwareHeight
        switch targetState {
        case .idle:
            // Strictly inside menu bar: 36px clickable strip flanking physical notch, 0px below menu bar
            return NSSize(width: hw + 72, height: ceil(hh))
        case .liveActivity:
            // Strictly inside the menu bar strip; 0px below menu bar
            let liveW = pomoRunning ? (hw + 112) : (hw + 86)
            return NSSize(width: liveW, height: ceil(hh))
        case .sneak:
            // Passive track/timer banner (ignoresMouseEvents = true while shown)
            return NSSize(width: max(hw + 140, 340) + 4, height: ceil(hh) + 30)
        case .open:
            // Small outer margin so thick theme borders never clip on left/right/bottom
            return NSSize(width: openWidth + 4, height: openHeight + 4)
        }
    }

    private func windowFrame(for targetState: NotchState) -> NSRect {
        let sf = geometry.screenFrame
        let sz = windowSize(for: targetState)
        return NSRect(
            x: sf.midX - sz.width / 2.0,
            y: sf.maxY - sz.height,
            width: sz.width,
            height: sz.height
        )
    }

    private func rectForState(_ targetState: NotchState) -> (rect: NSRect, topR: CGFloat, bottomR: CGFloat) {
        let midX = bounds.width / 2.0
        let topY = bounds.height
        let hw = geometry.hardwareWidth
        let hh = geometry.hardwareHeight

        switch targetState {
        case .idle:
            let w = hw + 16 // includes 8px top concave ears flush with hardware notch
            return (NSRect(x: midX - w / 2, y: topY - hh, width: w, height: hh), 8, 10)
        case .liveActivity:
            let w = pomoRunning ? (hw + 112) : (hw + 86) // hardware notch + wings + ears
            return (NSRect(x: midX - w / 2, y: topY - hh, width: w, height: hh), 9, 12)
        case .sneak:
            let w = max(hw + 140, 340)
            let h = hh + 28
            return (NSRect(x: midX - w / 2, y: topY - h, width: w, height: h), 12, 16)
        case .open:
            return (NSRect(x: midX - openWidth / 2, y: topY - openHeight, width: openWidth, height: openHeight), 16, 22)
        }
    }

    private func applyState(_ newState: NotchState, animated: Bool) {
        hoverCloseWorkItem?.cancel()
        hoverCloseWorkItem = nil
        delayedShrinkWorkItem?.cancel()
        delayedShrinkWorkItem = nil
        if newState == .open {
            sneakDismissWorkItem?.cancel()
            sneakDismissWorkItem = nil
            ensureHeaderBuilt()
            ensureTabBuilt(activeTab)
        } else if isEditingPomoTime {
            endPomoTimeEdit(commit: false)
        }

        let previousState = state
        state = newState
        if newState == .open && previousState != .open {
            lastOpenedAt = Date()
        }
        transitionGen += 1
        let myGen = transitionGen

        let targetWinFrame = windowFrame(for: newState)
        var translatedStartPath: CGPath? = shapeLayer.presentation()?.path ?? shapeLayer.path
        let startFill: CGColor = shapeLayer.presentation()?.fillColor ?? shapeLayer.fillColor ?? NSColor.black.cgColor
        let startStroke: CGColor = strokeLayer.presentation()?.strokeColor ?? strokeLayer.strokeColor ?? NSColor.clear.cgColor
        var needsDelayedShrink = false
        var shrinkDelay: TimeInterval = 0.45

        if let w = window {
            let oldFrame = w.frame
            let isGrowing = targetWinFrame.width > oldFrame.width + 0.5 || targetWinFrame.height > oldFrame.height + 0.5
            let isShrinking = targetWinFrame.width < oldFrame.width - 0.5 || targetWinFrame.height < oldFrame.height - 0.5

            if !animated {
                isAnimatingCollapse = false
                if isGrowing || isShrinking {
                    isTransitioningWindowFrame = true
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    w.setFrame(targetWinFrame, display: false)
                    CATransaction.commit()
                    isTransitioningWindowFrame = false
                }
                w.ignoresMouseEvents = (newState == .sneak)
            } else if isGrowing {
                // Grow NSWindow first so the spring morph has room, translating in-flight path to new local coords (0 flicker)
                isAnimatingCollapse = false
                let animSize = NSSize(
                    width: max(oldFrame.width, targetWinFrame.width),
                    height: max(oldFrame.height, targetWinFrame.height)
                )
                let animFrame = NSRect(
                    x: geometry.screenFrame.midX - animSize.width / 2.0,
                    y: geometry.screenFrame.maxY - animSize.height,
                    width: animSize.width,
                    height: animSize.height
                )
                if let live = translatedStartPath {
                    var t = CGAffineTransform(
                        translationX: oldFrame.minX - animFrame.minX,
                        y: oldFrame.minY - animFrame.minY
                    )
                    translatedStartPath = live.copy(using: &t) ?? live
                }
                isTransitioningWindowFrame = true
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                w.setFrame(animFrame, display: false)
                w.ignoresMouseEvents = (newState == .sneak)
                CATransaction.commit()
                isTransitioningWindowFrame = false
            } else if isShrinking {
                // Immediately let clicks pass straight through to apps underneath (0ms latency),
                // smoothly morph upward inside the current window, then shrink NSWindow tightly.
                w.ignoresMouseEvents = true
                isAnimatingCollapse = true
                needsDelayedShrink = true
            } else {
                isAnimatingCollapse = false
                w.ignoresMouseEvents = (newState == .sneak)
            }
        }

        let spec = rectForState(newState)
        currentNotchRect = spec.rect
        let newPath = NotchGeometry.makeNotchPath(in: spec.rect, topEarRadius: spec.topR, bottomRadius: spec.bottomR)

        // When idle/liveActivity/sneak: stay sleek black around physical camera cutout with themed rim.
        // When open: morph smoothly into the active CustomER theme background!
        let targetFill: CGColor = (newState == .open) ? kBg.cgColor : NSColor.black.cgColor
        let targetStroke: CGColor = (newState == .open)
            ? kBorder.cgColor
            : (newState == .idle ? NSColor.clear.cgColor : kAccent.withAlphaComponent(0.75).cgColor)

        // Hide contentHost (and skip offscreen mask compositing) once settled in idle
        contentHost.isHidden = (newState == .idle && !needsDelayedShrink)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Keep a near-invisible alpha when settled in collapsed strip so WindowServer routes clicks cleanly,
        // but stay clear during animated collapse so the closing spring isn't backed by a faint tint.
        layer?.backgroundColor = ((newState == .idle || newState == .liveActivity) && !needsDelayedShrink)
            ? NSColor(white: 0, alpha: 0.004).cgColor
            : NSColor.clear.cgColor
        contentHost.frame = bounds
        shapeLayer.path = newPath
        shapeLayer.fillColor = targetFill
        strokeLayer.path = newPath
        strokeLayer.strokeColor = targetStroke
        strokeLayer.lineWidth = (newState == .open) ? max(1.0, kBorderWidth) : 1.0
        contentMaskLayer.path = newPath

        // Show subtle black hardware camera cap when expanded (and while collapsing) so light themes stay clean
        let capW = geometry.hardwareWidth + 12
        let capH = geometry.hardwareHeight
        let capRect = NSRect(x: bounds.width / 2 - capW / 2, y: bounds.height - capH, width: capW, height: capH)
        cameraCapLayer.path = NotchGeometry.makeNotchPath(in: capRect, topEarRadius: 7, bottomRadius: 10)
        cameraCapLayer.isHidden = (!geometry.hasPhysicalNotch || (newState != .open && !needsDelayedShrink))

        if animated, let fromPath = translatedStartPath {
            let pathAnim = CASpringAnimation(keyPath: "path")
            pathAnim.fromValue = fromPath
            pathAnim.toValue = newPath
            if needsDelayedShrink {
                pathAnim.damping = 30
                pathAnim.stiffness = 340
                pathAnim.mass = 0.85
            } else {
                pathAnim.damping = 24
                pathAnim.stiffness = 340
                pathAnim.mass = 0.85
            }
            pathAnim.duration = pathAnim.settlingDuration
            if needsDelayedShrink {
                shrinkDelay = min(max(pathAnim.settlingDuration, 0.38), 0.65)
            }

            shapeLayer.add(pathAnim, forKey: "notchPathMorph")
            strokeLayer.add(pathAnim, forKey: "notchStrokeMorph")
            contentMaskLayer.add(pathAnim, forKey: "notchMaskMorph")

            let fillAnim = CABasicAnimation(keyPath: "fillColor")
            fillAnim.fromValue = startFill
            fillAnim.toValue = targetFill
            fillAnim.duration = 0.22
            shapeLayer.add(fillAnim, forKey: "notchFill")

            let strokeAnim = CABasicAnimation(keyPath: "strokeColor")
            strokeAnim.fromValue = startStroke
            strokeAnim.toValue = targetStroke
            strokeAnim.duration = 0.22
            strokeLayer.add(strokeAnim, forKey: "notchStrokeColor")
        } else {
            shapeLayer.removeAllAnimations()
            strokeLayer.removeAllAnimations()
            contentMaskLayer.removeAllAnimations()
        }
        CATransaction.commit()

        lastLaidOutSize = bounds.size
        layoutSubviewsForCurrentState()
        updateTrackingRegion()
        applySubviewVisibility(for: newState, animated: animated, generation: myGen)

        if newState == .open {
            if homeBuilt && activeTab == .home {
                refreshGlancePanel()
                syncMediaProgressFromAnchor()
                if isPlaying && Date().timeIntervalSince(lastMediaSyncDate) > 25.0 {
                    refreshActiveMediaSource()
                }
            }
            updateBatteryBadge()
            updateOpenWatchdogState()
        } else {
            stopOpenWatchdog()
            if !needsDelayedShrink {
                releaseCollapsedTransientViews()
            }
        }

        updateEqualizerAnimations()
        updateLocalTicker()

        if needsDelayedShrink {
            let shrinkWork = DispatchWorkItem { [weak self] in
                guard let self = self, self.transitionGen == myGen, self.state == newState else { return }
                self.shrinkWindowToSettledState()
            }
            delayedShrinkWorkItem = shrinkWork
            DispatchQueue.main.asyncAfter(deadline: .now() + shrinkDelay, execute: shrinkWork)
        }
    }

    private func applySubviewVisibility(for targetState: NotchState, animated: Bool, generation myGen: Int) {
        let inCompactWing = (targetState == .liveActivity || targetState == .sneak)
        let hasPlayingMedia = (mediaSource != .none && isPlaying)
        let showMediaArt = inCompactWing && hasPlayingMedia
        let showMediaEq  = inCompactWing && hasPlayingMedia && !pomoRunning
        let showPomoTag  = inCompactWing && pomoRunning && !hasPlayingMedia
        let showPomoTime = inCompactWing && pomoRunning
        let showSneak = (targetState == .sneak)
        let showOpen  = (targetState == .open)
        let showHome  = showOpen && activeTab == .home
        let showPomo  = showOpen && activeTab == .pomo
        let showShelf = showOpen && activeTab == .shelf

        // Unhide incoming views immediately, and let outgoing views fade out before hiding
        if showMediaArt { compactArtView.isHidden = false }
        if showMediaEq  { compactEqView.isHidden = false }
        if showPomoTag  { compactPomoTag.isHidden = false }
        if showPomoTime { compactPomoTime.isHidden = false }
        if showSneak    { sneakLabel.isHidden = false }
        if headerBuilt && showOpen  { headerContainer.isHidden = false }
        if homeBuilt && showHome    { homeContainer.isHidden = false }
        if pomoBuilt && showPomo    { pomoContainer.isHidden = false }
        if shelfBuilt && showShelf  { shelfContainer.isHidden = false }

        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = showOpen ? 0.20 : 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                compactArtView.animator().alphaValue  = showMediaArt ? 1 : 0
                compactEqView.animator().alphaValue   = showMediaEq ? 1 : 0
                compactPomoTag.animator().alphaValue  = showPomoTag ? 1 : 0
                compactPomoTime.animator().alphaValue = showPomoTime ? 1 : 0
                sneakLabel.animator().alphaValue      = showSneak ? 1 : 0
                if headerBuilt { headerContainer.animator().alphaValue = showOpen ? 1 : 0 }
                if homeBuilt   { homeContainer.animator().alphaValue   = showHome ? 1 : 0 }
                if pomoBuilt   { pomoContainer.animator().alphaValue   = showPomo ? 1 : 0 }
                if shelfBuilt  { shelfContainer.animator().alphaValue  = showShelf ? 1 : 0 }
            }, completionHandler: { [weak self] in
                guard let self = self, self.transitionGen == myGen else { return }
                self.compactArtView.isHidden  = !showMediaArt
                self.compactEqView.isHidden   = !showMediaEq
                self.compactPomoTag.isHidden  = !showPomoTag
                self.compactPomoTime.isHidden = !showPomoTime
                self.sneakLabel.isHidden      = !showSneak
                if self.headerBuilt { self.headerContainer.isHidden = !showOpen }
                if self.homeBuilt   { self.homeContainer.isHidden   = !showHome }
                if self.pomoBuilt   { self.pomoContainer.isHidden   = !showPomo }
                if self.shelfBuilt  { self.shelfContainer.isHidden  = !showShelf }
            })
        } else {
            compactArtView.alphaValue  = showMediaArt ? 1 : 0
            compactEqView.alphaValue   = showMediaEq ? 1 : 0
            compactPomoTag.alphaValue  = showPomoTag ? 1 : 0
            compactPomoTime.alphaValue = showPomoTime ? 1 : 0
            sneakLabel.alphaValue      = showSneak ? 1 : 0
            compactArtView.isHidden    = !showMediaArt
            compactEqView.isHidden     = !showMediaEq
            compactPomoTag.isHidden    = !showPomoTag
            compactPomoTime.isHidden   = !showPomoTime
            sneakLabel.isHidden        = !showSneak

            if headerBuilt {
                headerContainer.alphaValue = showOpen ? 1 : 0
                headerContainer.isHidden = !showOpen
            }
            if homeBuilt {
                homeContainer.alphaValue = showHome ? 1 : 0
                homeContainer.isHidden = !showHome
            }
            if pomoBuilt {
                pomoContainer.alphaValue = showPomo ? 1 : 0
                pomoContainer.isHidden = !showPomo
            }
            if shelfBuilt {
                shelfContainer.alphaValue = showShelf ? 1 : 0
                shelfContainer.isHidden = !showShelf
            }
        }
    }

    private func shrinkWindowToSettledState() {
        delayedShrinkWorkItem = nil
        guard let w = window else {
            isAnimatingCollapse = false
            return
        }
        let targetFrame = windowFrame(for: state)
        isTransitioningWindowFrame = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shapeLayer.removeAllAnimations()
        strokeLayer.removeAllAnimations()
        contentMaskLayer.removeAllAnimations()

        if abs(w.frame.width - targetFrame.width) > 0.5 || abs(w.frame.height - targetFrame.height) > 0.5 ||
           abs(w.frame.minX - targetFrame.minX) > 0.5 || abs(w.frame.minY - targetFrame.minY) > 0.5 {
            w.setFrame(targetFrame, display: true)
        }

        layer?.backgroundColor = (state == .idle || state == .liveActivity)
            ? NSColor(white: 0, alpha: 0.004).cgColor
            : NSColor.clear.cgColor
        contentHost.frame = bounds
        contentHost.isHidden = (state == .idle)
        let spec = rectForState(state)
        currentNotchRect = spec.rect
        let settledPath = NotchGeometry.makeNotchPath(in: spec.rect, topEarRadius: spec.topR, bottomRadius: spec.bottomR)
        shapeLayer.path = settledPath
        strokeLayer.path = settledPath
        contentMaskLayer.path = settledPath

        let capW = geometry.hardwareWidth + 12
        let capH = geometry.hardwareHeight
        let capRect = NSRect(x: bounds.width / 2 - capW / 2, y: bounds.height - capH, width: capW, height: capH)
        cameraCapLayer.path = NotchGeometry.makeNotchPath(in: capRect, topEarRadius: 7, bottomRadius: 10)
        cameraCapLayer.isHidden = (state != .open || !geometry.hasPhysicalNotch)

        lastLaidOutSize = bounds.size
        layoutSubviewsForCurrentState()
        updateTrackingRegion()
        w.ignoresMouseEvents = (state == .sneak)
        CATransaction.commit()
        isAnimatingCollapse = false
        isTransitioningWindowFrame = false

        releaseCollapsedTransientViews()
        updateEqualizerAnimations()
        updateLocalTicker()
    }

    private func releaseCollapsedTransientViews() {
        guard state != .open, homeBuilt else { return }
        if !glanceTasksContainer.subviews.isEmpty {
            glanceTasksContainer.subviews.forEach { $0.removeFromSuperview() }
            lastGlanceSignature = nil
        }
    }

    private func updateOpenWatchdogState() {
        if state == .open && !isPinned {
            startOpenWatchdog()
        } else {
            stopOpenWatchdog()
        }
    }

    private func startOpenWatchdog() {
        guard openWatchdogTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            guard let self = self, self.state == .open, !self.isPinned, !self.isDraggingFileOver,
                  !self.isEditingPomoTime, let w = self.window else { return }
            if !w.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation) {
                self.scheduleCollapse(delay: 0.12)
            }
        }
        timer.tolerance = 0.1
        openWatchdogTimer = timer
    }

    private func stopOpenWatchdog() {
        openWatchdogTimer?.invalidate()
        openWatchdogTimer = nil
    }

    private func updateEqualizerAnimations() {
        let winVisible: Bool
        if let w = window {
            winVisible = w.isVisible && w.occlusionState.contains(.visible)
        } else {
            winVisible = false
        }
        let hasPlayingMedia = (mediaSource != .none && isPlaying)
        let inCompactWing = (state == .liveActivity || state == .sneak)
        compactEqView.isPlaying = winVisible && inCompactWing && hasPlayingMedia && !pomoRunning
        if homeBuilt {
            openEqView.isPlaying = winVisible && (state == .open) && activeTab == .home && hasPlayingMedia
        }
    }

    private func layoutSubviewsForCurrentState() {
        contentHost.frame = bounds
        let midX = bounds.width / 2.0
        let topY = bounds.height
        let hw = geometry.hardwareWidth
        let hh = geometry.hardwareHeight

        // 1. Compact wings flanking the physical notch cutout
        let artDim: CGFloat = min(22, hh - 8)
        let wingY = topY - hh + (hh - artDim) / 2
        compactArtView.frame  = NSRect(x: midX - hw / 2 - artDim - 10, y: wingY, width: artDim, height: artDim)
        compactEqView.frame   = NSRect(x: midX + hw / 2 + 10, y: topY - hh + (hh - 14) / 2, width: 24, height: 14)
        compactPomoTag.frame  = NSRect(x: midX - hw / 2 - 48, y: topY - hh + (hh - 16) / 2, width: 40, height: 16)
        compactPomoTime.frame = NSRect(x: midX + hw / 2 + 8, y: topY - hh + (hh - 16) / 2, width: 42, height: 16)
        sneakLabel.frame      = NSRect(x: midX - 145, y: topY - hh - 22, width: 290, height: 18)

        guard state == .open || bounds.height >= openHeight else { return }

        let metrics = expandedLayoutMetrics()
        if headerBuilt { layoutHeader(metrics) }
        if homeBuilt   { layoutHomeTab(metrics) }
        if pomoBuilt   { layoutPomoTab(metrics) }
        if shelfBuilt  { layoutShelfTab(metrics) }
    }

    private struct ExpandedMetrics {
        let topY: CGFloat
        let innerX: CGFloat
        let innerW: CGFloat
        let headerH: CGFloat
        let bodyY: CGFloat
        let bodyH: CGFloat
    }

    private func expandedLayoutMetrics() -> ExpandedMetrics {
        let openSpec = rectForState(.open)
        let innerX = openSpec.rect.minX + 26
        let innerW = openSpec.rect.width - 52
        let openBottom = openSpec.rect.minY
        let headerH: CGFloat = max(28, geometry.hardwareHeight)
        let bodyY = openBottom + 14
        let bodyH = openHeight - headerH - 24
        return ExpandedMetrics(
            topY: bounds.height,
            innerX: innerX,
            innerW: innerW,
            headerH: headerH,
            bodyY: bodyY,
            bodyH: bodyH
        )
    }

    private func layoutHeader(_ m: ExpandedMetrics) {
        headerContainer.frame = NSRect(x: m.innerX, y: m.topY - m.headerH - 4, width: m.innerW, height: m.headerH)
        let hBtnY: CGFloat = (m.headerH - 20) / 2
        homeTabBtn.frame  = NSRect(x: 0, y: hBtnY, width: 46, height: 20)
        pomoTabBtn.frame  = NSRect(x: 50, y: hBtnY, width: 48, height: 20)
        shelfTabBtn.frame = NSRect(x: 102, y: hBtnY, width: 58, height: 20)

        themeBtn.frame     = NSRect(x: m.innerW - 50, y: hBtnY, width: 50, height: 20)
        pinBtn.frame       = NSRect(x: m.innerW - 90, y: hBtnY, width: 34, height: 20)
        batteryBadge.frame = NSRect(x: m.innerW - 158, y: hBtnY, width: 62, height: 20)
    }

    private func layoutHomeTab(_ m: ExpandedMetrics) {
        homeContainer.frame = NSRect(x: m.innerX, y: m.bodyY, width: m.innerW, height: m.bodyH)
        let gap: CGFloat = 10
        let mediaW = floor(m.innerW * 0.57)
        let glanceW = m.innerW - mediaW - gap
        mediaCard.frame  = NSRect(x: 0, y: 0, width: mediaW, height: m.bodyH)
        glanceCard.frame = NSRect(x: mediaW + gap, y: 0, width: glanceW, height: m.bodyH)

        // Media card internal layout
        let artSize: CGFloat = m.bodyH - 22
        artView.frame = NSRect(x: 11, y: 11, width: artSize, height: artSize)
        let infoX = artSize + 21
        let infoW = mediaW - infoX - 11
        playerSourceBadge.frame = NSRect(x: infoX, y: m.bodyH - 23, width: infoW - 30, height: 12)
        openEqView.frame        = NSRect(x: mediaW - 34, y: m.bodyH - 23, width: 22, height: 12)
        trackLabel.frame        = NSRect(x: infoX, y: m.bodyH - 44, width: infoW, height: 19)
        artistLabel.frame       = NSRect(x: infoX, y: m.bodyH - 61, width: infoW, height: 15)
        progressBar.frame       = NSRect(x: infoX, y: 48, width: infoW, height: 12)
        currTimeLabel.frame     = NSRect(x: infoX, y: 35, width: infoW / 2, height: 12)
        durTimeLabel.frame      = NSRect(x: infoX + infoW / 2, y: 35, width: infoW / 2, height: 12)
        let btnW: CGFloat = 38, btnH: CGFloat = 22, btnGap: CGFloat = 6
        prevBtn.frame = NSRect(x: infoX, y: 10, width: btnW, height: btnH)
        playBtn.frame = NSRect(x: infoX + btnW + btnGap, y: 10, width: btnW, height: btnH)
        nextBtn.frame = NSRect(x: infoX + (btnW + btnGap) * 2, y: 10, width: btnW, height: btnH)
        offlineLabel.frame = NSRect(x: 10, y: (m.bodyH - 36) / 2, width: mediaW - 20, height: 36)

        // Glance card internal layout
        glanceHeaderLabel.frame    = NSRect(x: 10, y: m.bodyH - 22, width: 80, height: 14)
        glanceDateLabel.frame      = NSRect(x: 84, y: m.bodyH - 22, width: glanceW - 94, height: 14)
        glanceTasksContainer.frame = NSRect(x: 8, y: 24, width: glanceW - 16, height: m.bodyH - 50)
        glanceEventsLabel.frame    = NSRect(x: 10, y: 6, width: glanceW - 20, height: 14)
    }

    private func layoutPomoTab(_ m: ExpandedMetrics) {
        pomoContainer.frame = NSRect(x: m.innerX, y: m.bodyY, width: m.innerW, height: m.bodyH)
        pomoCard.frame = pomoContainer.bounds
        pomoModeBtn.frame = NSRect(x: 18, y: m.bodyH - 30, width: 100, height: 16)
        let timeBoxH = m.bodyH - 54
        pomoTimeLabel.frame = NSRect(x: 16, y: 20, width: 196, height: timeBoxH)
        let fieldH: CGFloat = 42
        pomoCustomField.frame = NSRect(x: 16, y: 20 + (timeBoxH - fieldH) / 2, width: 184, height: fieldH)
        let pRightX: CGFloat = 226
        let pRightW = max(120, m.innerW - pRightX - 18)
        let pGap: CGFloat = 8
        let presetW = (pRightW - pGap * 2) / 3
        let presetY = m.bodyH - 52
        pomoPreset25Btn.frame = NSRect(x: pRightX, y: presetY, width: presetW, height: 28)
        pomoPreset50Btn.frame = NSRect(x: pRightX + presetW + pGap, y: presetY, width: presetW, height: 28)
        pomoPreset5Btn.frame  = NSRect(x: pRightX + (presetW + pGap) * 2, y: presetY, width: presetW, height: 28)
        let startW = floor((pRightW - pGap) * 0.62)
        let resetW = pRightW - pGap - startW
        pomoStartBtn.frame = NSRect(x: pRightX, y: 22, width: startW, height: 34)
        pomoResetBtn.frame = NSRect(x: pRightX + startW + pGap, y: 22, width: resetW, height: 34)
    }

    private func layoutShelfTab(_ m: ExpandedMetrics) {
        shelfContainer.frame  = NSRect(x: m.innerX, y: m.bodyY, width: m.innerW, height: m.bodyH)
        let actionW: CGFloat = 96
        shelfDropBox.frame    = NSRect(x: 0, y: 0, width: m.innerW - actionW - 10, height: m.bodyH)
        shelfEmptyLabel.frame = NSRect(x: 10, y: (m.bodyH - 34) / 2, width: shelfDropBox.bounds.width - 20, height: 34)
        shelfScroll.frame     = shelfDropBox.bounds.insetBy(dx: 6, dy: 6)
        airDropBtn.frame      = NSRect(x: m.innerW - actionW, y: m.bodyH - 34, width: actionW, height: 28)
        clearShelfBtn.frame   = NSRect(x: m.innerW - actionW, y: m.bodyH - 68, width: actionW, height: 26)
        layoutShelfItems()
    }

    override func layout() {
        super.layout()
        guard !isTransitioningWindowFrame, !isAnimatingCollapse else { return }
        guard bounds.size != lastLaidOutSize else { return }
        lastLaidOutSize = bounds.size
        applyState(state, animated: false)
    }

    // MARK: - Theme Integration (Live Sync with CustomER ThemeManager)
    private var onAccentColor: NSColor {
        let p = ThemeManager.shared.currentPreset
        return (p == .glass || p == .childish) ? .white : kSurface
    }

    private func applyThemeColors() {
        let p = ThemeManager.shared.currentPreset

        if state == .open {
            shapeLayer.fillColor = kBg.cgColor
            strokeLayer.strokeColor = kBorder.cgColor
            strokeLayer.lineWidth = max(1.0, kBorderWidth)
        } else if state != .idle {
            strokeLayer.strokeColor = kAccent.withAlphaComponent(0.75).cgColor
        }

        compactEqView.barColor = (p == .minimal) ? kBg : kAccent
        compactPomoTag.textColor = kAccent
        compactPomoTag.font = dynamicFont(size: 9, weight: .bold)
        (compactPomoTag.cell as? CenteredTextFieldCell)?.font = compactPomoTag.font
        compactPomoTime.textColor = .white
        sneakLabel.font = dynamicFont(size: 10.5, weight: .bold)

        if headerBuilt { applyHeaderThemeColors() }
        if homeBuilt   { applyHomeThemeColors() }
        if pomoBuilt   { applyPomoThemeColors() }
        if shelfBuilt  { applyShelfThemeColors() }

        lastGlanceSignature = nil
        if homeBuilt && state == .open && activeTab == .home {
            refreshGlancePanel()
        }
    }

    private func applyHeaderThemeColors() {
        let onAccent = onAccentColor
        updateHeaderTabStyles()
        styleHeaderButton(themeBtn, active: false, onAccent: onAccent)

        let batFont = dynamicFont(size: 9.5, weight: .bold)
        batteryBadge.font = batFont
        (batteryBadge.cell as? CenteredTextFieldCell)?.font = batFont
        batteryBadge.textColor = kText
        batteryBadge.layer?.backgroundColor = kSurface.cgColor
        batteryBadge.layer?.borderWidth = kBorderWidth
        batteryBadge.layer?.borderColor = lastBatteryCharging
            ? (Self.chargingBorderColor ?? kBorder).cgColor
            : kBorder.cgColor
    }

    private func updateHeaderTabStyles() {
        guard headerBuilt else { return }
        let onAccent = onAccentColor
        styleHeaderButton(homeTabBtn, active: activeTab == .home, onAccent: onAccent)
        styleHeaderButton(pomoTabBtn, active: activeTab == .pomo, onAccent: onAccent)
        styleHeaderButton(shelfTabBtn, active: activeTab == .shelf, onAccent: onAccent)
        styleHeaderButton(pinBtn, active: isPinned, onAccent: onAccent)
    }

    private func applyCardStyle(_ card: NSView) {
        card.layer?.backgroundColor = kSurface.cgColor
        card.layer?.borderWidth = kBorderWidth
        card.layer?.borderColor = kBorder.cgColor
        card.layer?.cornerRadius = kRadius / 2
    }

    private func applyHomeThemeColors() {
        let onAccent = onAccentColor
        applyCardStyle(mediaCard)
        applyCardStyle(glanceCard)

        openEqView.barColor = kAccent
        artView.layer?.borderWidth = kBorderWidth
        artView.layer?.borderColor = kBorder.cgColor

        playerSourceBadge.textColor = kAccent
        playerSourceBadge.font = dynamicFont(size: 8.5, weight: .bold)
        trackLabel.textColor = kText
        trackLabel.font = dynamicFont(size: 13, weight: .bold)
        artistLabel.textColor = kDim
        artistLabel.font = dynamicFont(size: 10.5, weight: .medium)
        currTimeLabel.textColor = kText
        currTimeLabel.font = dynamicFont(size: 9, weight: .bold)
        durTimeLabel.textColor = kDim
        durTimeLabel.font = dynamicFont(size: 9, weight: .bold)
        offlineLabel.textColor = kDim
        offlineLabel.font = dynamicFont(size: 11, weight: .bold)

        let mediaBtnFont = dynamicFont(size: 11.5, weight: .bold)
        for btn in [prevBtn, playBtn, nextBtn] {
            btn.font = mediaBtnFont
            btn.layer?.backgroundColor = kAccent.cgColor
            btn.layer?.borderWidth = kBorderWidth
            btn.layer?.borderColor = kBorder.cgColor
            btn.contentTintColor = onAccent
        }

        glanceHeaderLabel.textColor = kAccent
        glanceHeaderLabel.font = dynamicFont(size: 9.5, weight: .bold)
        glanceDateLabel.textColor = kDim
        glanceDateLabel.font = dynamicFont(size: 9, weight: .bold)
        glanceEventsLabel.textColor = kDim
        glanceEventsLabel.font = dynamicFont(size: 9, weight: .bold)

        progressBar.applyTheme()
    }

    private func applyPomoThemeColors() {
        let onAccent = onAccentColor
        applyCardStyle(pomoCard)

        pomoModeBtn.font = dynamicFont(size: 9.5, weight: .bold)
        pomoModeBtn.contentTintColor = kAccent
        pomoModeBtn.layer?.backgroundColor = NSColor.clear.cgColor
        pomoTimeLabel.textColor = kText
        pomoCustomField.textColor = kText
        pomoCustomField.layer?.backgroundColor = kBg.cgColor
        pomoCustomField.layer?.borderWidth = max(1.0, kBorderWidth)
        pomoCustomField.layer?.borderColor = kAccent.cgColor
        pomoCustomField.layer?.cornerRadius = kRadius / 2

        updatePomoButtonStyles()

        pomoStartBtn.font = dynamicFont(size: 11, weight: .bold)
        pomoStartBtn.layer?.borderWidth = kBorderWidth
        pomoStartBtn.layer?.borderColor = kBorder.cgColor
        pomoStartBtn.layer?.backgroundColor = kAccent.cgColor
        pomoStartBtn.contentTintColor = onAccent
        styleHeaderButton(pomoResetBtn, active: false, onAccent: onAccent)
    }

    private func updatePomoButtonStyles() {
        guard pomoBuilt else { return }
        let onAccent = onAccentColor
        styleHeaderButton(pomoPreset25Btn, active: !pomoIsBreak && pomoDurationSec == 25 * 60, onAccent: onAccent)
        styleHeaderButton(pomoPreset50Btn, active: !pomoIsBreak && pomoDurationSec == 50 * 60, onAccent: onAccent)
        styleHeaderButton(pomoPreset5Btn, active: pomoIsBreak && pomoDurationSec == 5 * 60, onAccent: onAccent)
    }

    private func applyShelfThemeColors() {
        let onAccent = onAccentColor
        applyCardStyle(shelfDropBox)
        if isDraggingFileOver {
            shelfDropBox.layer?.borderColor = kAccent.cgColor
            shelfDropBox.layer?.borderWidth = 2.0
        }

        shelfEmptyLabel.textColor = kDim
        shelfEmptyLabel.font = dynamicFont(size: 10.5, weight: .bold)

        airDropBtn.font = dynamicFont(size: 10, weight: .bold)
        airDropBtn.layer?.backgroundColor = kAddBg.cgColor
        airDropBtn.layer?.borderWidth = kBorderWidth
        airDropBtn.layer?.borderColor = kBorder.cgColor
        airDropBtn.contentTintColor = onAccent

        clearShelfBtn.font = dynamicFont(size: 10, weight: .bold)
        clearShelfBtn.layer?.backgroundColor = kSurface.cgColor
        clearShelfBtn.layer?.borderWidth = kBorderWidth
        clearShelfBtn.layer?.borderColor = kBorder.cgColor
        clearShelfBtn.contentTintColor = kText

        for case let card as ShelfItemView in shelfContent.subviews {
            card.applyTheme()
        }
    }

    private func styleHeaderButton(_ btn: NSButton, active: Bool, onAccent: NSColor) {
        btn.font = dynamicFont(size: 9.5, weight: .bold)
        btn.layer?.borderWidth = kBorderWidth
        btn.layer?.borderColor = kBorder.cgColor
        btn.layer?.backgroundColor = active ? kAccent.cgColor : kSurface.cgColor
        btn.contentTintColor = active ? onAccent : kText
    }

    // MARK: - Hit Testing & Collapse Mechanics (Click-Only Open, Click-Through Outside Active Notch)
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if state == .idle || state == .liveActivity {
            let hit = local.x >= bounds.minX - 1 && local.x <= bounds.maxX + 1
                && local.y >= bounds.minY - 1 && local.y <= bounds.maxY + 2
            return hit ? self : nil
        }
        let r = currentNotchRect
        let inside = local.x >= r.minX && local.x <= r.maxX
            && local.y >= r.minY && local.y <= r.maxY + 2
        guard inside else { return nil }
        return super.hitTest(point)
    }

    private func updateTrackingRegion() {
        // Only track mouse enter/exit while expanded; when collapsed, notch is click-only (zero hover wakeups)
        guard state == .open else {
            if let existing = currentTrackingArea {
                removeTrackingArea(existing)
                currentTrackingArea = nil
            }
            return
        }
        let trackRect = bounds.intersection(currentNotchRect.insetBy(dx: -4, dy: -2))
        let resolvedRect = trackRect.isEmpty ? bounds : trackRect
        if let existing = currentTrackingArea, existing.rect == resolvedRect {
            return
        }
        if let existing = currentTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: resolvedRect,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        currentTrackingArea = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        hoverCloseWorkItem?.cancel()
        hoverCloseWorkItem = nil
    }

    override func mouseExited(with event: NSEvent) {
        guard state == .open, !isPinned, !isDraggingFileOver, !isEditingPomoTime else { return }
        scheduleCollapse()
    }

    private func scheduleCollapse(delay: TimeInterval = 0.28) {
        hoverCloseWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.state == .open,
                  !self.isPinned, !self.isDraggingFileOver, !self.isEditingPomoTime else { return }
            self.applyState(self.collapsedTargetState, animated: true)
        }
        hoverCloseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    override func mouseDown(with event: NSEvent) {
        sneakDismissWorkItem?.cancel()
        sneakDismissWorkItem = nil
        if state != .open {
            applyState(.open, animated: true)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        if activeTab == .pomo && pomoBuilt {
            let ptInCard = pomoCard.convert(pt, from: self)
            if pomoTimeLabel.frame.contains(ptInCard) {
                if isEditingPomoTime {
                    endPomoTimeEdit(commit: false)
                } else {
                    beginPomoTimeEdit()
                }
                return
            }
        }
        let hit = super.hitTest(convert(pt, to: superview))
        if hit is NSButton || hit is NSTextField || hit is NSTextView || hit is NotchProgressView || hit is ShelfItemView {
            super.mouseDown(with: event)
            return
        }
        if isEditingPomoTime {
            endPomoTimeEdit(commit: false)
            return
        }
        if !isPinned && Date().timeIntervalSince(lastOpenedAt) > 0.25 {
            applyState(collapsedTargetState, animated: true)
        }
    }

    // MARK: - Drag-and-Drop Shelf (BoringNotch Style)
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else {
            return []
        }
        if isEditingPomoTime {
            endPomoTimeEdit(commit: false)
        }
        isDraggingFileOver = true
        hoverCloseWorkItem?.cancel()
        hoverCloseWorkItem = nil
        activeTab = .shelf
        ensureHeaderBuilt()
        ensureShelfTabBuilt()
        updateHeaderTabStyles()
        if state != .open {
            applyState(.open, animated: true)
        } else {
            layoutShelfTab(expandedLayoutMetrics())
            updateOpenTabVisibility()
            updateEqualizerAnimations()
            updateLocalTicker()
        }
        shelfDropBox.layer?.borderColor = kAccent.cgColor
        shelfDropBox.layer?.borderWidth = 2.0
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        isDraggingFileOver ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDraggingFileOver = false
        if shelfBuilt {
            shelfDropBox.layer?.borderColor = kBorder.cgColor
            shelfDropBox.layer?.borderWidth = kBorderWidth
        }
        scheduleCollapse(delay: 0.5)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        guard isDraggingFileOver else { return }
        isDraggingFileOver = false
        if shelfBuilt {
            shelfDropBox.layer?.borderColor = kBorder.cgColor
            shelfDropBox.layer?.borderWidth = kBorderWidth
        }
        if state == .open && !isPinned {
            scheduleCollapse(delay: 0.4)
        }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDraggingFileOver = false
        if shelfBuilt {
            shelfDropBox.layer?.borderColor = kBorder.cgColor
            shelfDropBox.layer?.borderWidth = kBorderWidth
        }
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { return false }

        for u in urls where !shelfURLs.contains(u) {
            shelfURLs.append(u)
        }
        if headerBuilt {
            shelfTabBtn.title = shelfURLs.isEmpty ? "SHELF" : "SHELF (\(shelfURLs.count))"
        }
        if shelfBuilt {
            rebuildShelfCards()
        }
        return true
    }

    private func rebuildShelfCards() {
        guard shelfBuilt else { return }
        shelfContent.subviews.forEach { $0.removeFromSuperview() }
        shelfEmptyLabel.isHidden = !shelfURLs.isEmpty
        shelfScroll.isHidden = shelfURLs.isEmpty
        airDropBtn.isEnabled = !shelfURLs.isEmpty
        clearShelfBtn.isEnabled = !shelfURLs.isEmpty
        if headerBuilt {
            shelfTabBtn.title = shelfURLs.isEmpty ? "SHELF" : "SHELF (\(shelfURLs.count))"
        }

        for u in shelfURLs {
            let card = ShelfItemView(url: u)
            card.onRemove = { [weak self] url in
                self?.shelfURLs.removeAll { $0 == url }
                self?.rebuildShelfCards()
            }
            shelfContent.addSubview(card)
        }
        layoutShelfItems()
    }

    private func layoutShelfItems() {
        guard shelfBuilt else { return }
        let cardW: CGFloat = 78
        let cardH = max(72, shelfScroll.bounds.height - 6)
        let gap: CGFloat = 8
        let totalW = max(shelfScroll.bounds.width, CGFloat(shelfURLs.count) * (cardW + gap) + gap)
        shelfContent.frame = NSRect(x: 0, y: 0, width: totalW, height: shelfScroll.bounds.height)
        for (idx, v) in shelfContent.subviews.enumerated() {
            v.frame = NSRect(x: gap + CGFloat(idx) * (cardW + gap), y: 3, width: cardW, height: cardH)
        }
    }

    @objc private func airDropShelvedFiles() {
        let existing = shelfURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty,
              let service = NSSharingService(named: .sendViaAirDrop) else { return }
        service.perform(withItems: existing)
    }

    @objc private func clearShelf() {
        shelfURLs.removeAll()
        rebuildShelfCards()
    }

    // MARK: - Header Actions & Pomodoro Timer
    private func switchTab(to tab: NotchTab) {
        if tab != .pomo && isEditingPomoTime {
            endPomoTimeEdit(commit: false)
        }
        guard activeTab != tab || state != .open else { return }
        activeTab = tab
        ensureHeaderBuilt()
        ensureTabBuilt(tab)
        if state != .open {
            applyState(.open, animated: true)
            return
        }
        let m = expandedLayoutMetrics()
        switch tab {
        case .home:  layoutHomeTab(m)
        case .pomo:  layoutPomoTab(m)
        case .shelf: layoutShelfTab(m)
        }
        updateHeaderTabStyles()
        updateOpenTabVisibility()
        if tab == .home {
            refreshGlancePanel()
            syncMediaProgressFromAnchor()
            if isPlaying && Date().timeIntervalSince(lastMediaSyncDate) > 25.0 {
                refreshActiveMediaSource()
            }
        }
        updateEqualizerAnimations()
        updateLocalTicker()
    }

    private func updateOpenTabVisibility() {
        guard state == .open else { return }
        transitionGen += 1
        if headerBuilt {
            headerContainer.layer?.removeAnimation(forKey: "opacity")
            headerContainer.alphaValue = 1
            headerContainer.isHidden = false
        }
        if homeBuilt {
            let show = (activeTab == .home)
            homeContainer.layer?.removeAnimation(forKey: "opacity")
            homeContainer.alphaValue = show ? 1 : 0
            homeContainer.isHidden = !show
        }
        if pomoBuilt {
            let show = (activeTab == .pomo)
            pomoContainer.layer?.removeAnimation(forKey: "opacity")
            pomoContainer.alphaValue = show ? 1 : 0
            pomoContainer.isHidden = !show
        }
        if shelfBuilt {
            let show = (activeTab == .shelf)
            shelfContainer.layer?.removeAnimation(forKey: "opacity")
            shelfContainer.alphaValue = show ? 1 : 0
            shelfContainer.isHidden = !show
        }
    }

    @objc private func selectHomeTab()  { switchTab(to: .home) }
    @objc private func selectPomoTab()  { switchTab(to: .pomo) }
    @objc private func selectShelfTab() { switchTab(to: .shelf) }

    @objc private func togglePomoMode() {
        pomoIsBreak.toggle()
        if !pomoIsBreak {
            saveFocusDurationPreference(pomoDurationSec)
        }
        updatePomoUI()
        updatePomoButtonStyles()
    }

    @objc private func selectPomo25() { setPomoPreset(minutes: 25, isBreak: false) }
    @objc private func selectPomo50() { setPomoPreset(minutes: 50, isBreak: false) }
    @objc private func selectPomo5()  { setPomoPreset(minutes: 5, isBreak: true) }

    private func saveFocusDurationPreference(_ sec: Int) {
        let clamped = max(60, min(180 * 60, sec))
        pomoFocusDurationSec = clamped
        UserDefaults.standard.set(clamped, forKey: Self.pomoFocusDefaultsKey)
    }

    private func setPomoPreset(minutes: Int, isBreak: Bool) {
        endPomoTimeEdit(commit: false)
        pomoTimer?.invalidate()
        pomoTimer = nil
        pomoRunning = false
        pomoEndDate = nil
        pomoIsBreak = isBreak
        pomoDurationSec = minutes * 60
        pomoRemainingSec = pomoDurationSec
        if !isBreak {
            saveFocusDurationPreference(pomoDurationSec)
        }
        updatePomoUI()
        updatePomoButtonStyles()
    }

    private func beginPomoTimeEdit() {
        guard pomoBuilt, !isEditingPomoTime else { return }
        isEditingPomoTime = true
        hoverCloseWorkItem?.cancel()
        hoverCloseWorkItem = nil

        let baseSec = pomoRunning ? pomoRemainingSec : pomoDurationSec
        if baseSec % 60 == 0 {
            pomoCustomField.stringValue = "\(baseSec / 60)"
        } else {
            pomoCustomField.stringValue = String(format: "%d:%02d", baseSec / 60, baseSec % 60)
        }

        pomoTimeLabel.isHidden = true
        pomoCustomField.isHidden = false

        if let notchWin = window as? NotchWidgetWindow {
            notchWin.allowKeyForInput = true
            notchWin.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            notchWin.makeFirstResponder(pomoCustomField)
        }
        pomoCustomField.currentEditor()?.selectAll(nil)
    }

    private func endPomoTimeEdit(commit: Bool) {
        guard isEditingPomoTime else {
            if let notchWin = window as? NotchWidgetWindow, notchWin.allowKeyForInput {
                notchWin.allowKeyForInput = false
            }
            return
        }
        if commit, pomoBuilt, let sec = Self.parseCustomDurationSeconds(pomoCustomField.stringValue) {
            pomoTimer?.invalidate()
            pomoTimer = nil
            pomoRunning = false
            pomoEndDate = nil
            pomoDurationSec = sec
            pomoRemainingSec = sec
            if !pomoIsBreak {
                saveFocusDurationPreference(sec)
            }
        }

        isEditingPomoTime = false
        if pomoBuilt {
            pomoCustomField.isHidden = true
            pomoTimeLabel.isHidden = false
        }

        if let notchWin = window as? NotchWidgetWindow {
            notchWin.makeFirstResponder(nil)
            notchWin.allowKeyForInput = false
        }
        updatePomoUI()
        updatePomoButtonStyles()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            endPomoTimeEdit(commit: true)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            endPomoTimeEdit(commit: false)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard isEditingPomoTime else { return }
        endPomoTimeEdit(commit: false)
    }

    static func parseCustomDurationSeconds(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        let minSec = 10
        let maxSec = 180 * 60

        if trimmed.contains(":") {
            let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count == 2, let m = Int(parts[0]), let s = Int(parts[1]), m >= 0, s >= 0, s < 60 {
                guard m > 0 || s > 0 else { return nil }
                let (mSec, mOverflow) = m.multipliedReportingOverflow(by: 60)
                if mOverflow { return maxSec }
                let (total, addOverflow) = mSec.addingReportingOverflow(s)
                if addOverflow { return maxSec }
                return max(minSec, min(maxSec, total))
            }
            if parts.count == 3, let h = Int(parts[0]), let m = Int(parts[1]), let s = Int(parts[2]),
               h >= 0, m >= 0, m < 60, s >= 0, s < 60 {
                guard h > 0 || m > 0 || s > 0 else { return nil }
                let (hSec, hOverflow) = h.multipliedReportingOverflow(by: 3600)
                if hOverflow { return maxSec }
                let (total, addOverflow) = hSec.addingReportingOverflow(m * 60 + s)
                if addOverflow { return maxSec }
                return max(minSec, min(maxSec, total))
            }
            return nil
        }

        if trimmed.contains("h") || trimmed.contains("m") || trimmed.contains("s") {
            let compact = trimmed.replacingOccurrences(of: " ", with: "")
            var totalSeconds: Double = 0
            var numBuffer = ""
            var parsedAnyUnit = false

            for ch in compact {
                if ch.isNumber || ch == "." {
                    numBuffer.append(ch)
                } else if (ch == "h" || ch == "m" || ch == "s"),
                          let val = Double(numBuffer), val.isFinite, val >= 0 {
                    parsedAnyUnit = true
                    switch ch {
                    case "h": totalSeconds += val * 3600.0
                    case "m": totalSeconds += val * 60.0
                    case "s": totalSeconds += val
                    default: break
                    }
                    numBuffer = ""
                } else {
                    return nil
                }
            }
            if !numBuffer.isEmpty || !parsedAnyUnit || !totalSeconds.isFinite || totalSeconds <= 0 { return nil }
            let clamped = min(Double(maxSec), max(Double(minSec), round(totalSeconds)))
            return Int(clamped)
        }

        if let mins = Double(trimmed), mins.isFinite, mins > 0 {
            let rawSec = mins * 60.0
            guard rawSec.isFinite else { return maxSec }
            let clamped = min(Double(maxSec), max(Double(minSec), round(rawSec)))
            return Int(clamped)
        }
        return nil
    }

    @objc private func togglePomo() {
        if isEditingPomoTime {
            endPomoTimeEdit(commit: true)
        }
        if pomoRunning {
            if let end = pomoEndDate {
                pomoRemainingSec = max(0, Int(ceil(end.timeIntervalSinceNow)))
            }
            pomoTimer?.invalidate()
            pomoTimer = nil
            pomoRunning = false
            pomoEndDate = nil
        } else {
            if pomoRemainingSec <= 0 { pomoRemainingSec = pomoDurationSec }
            pomoRunning = true
            pomoEndDate = Date().addingTimeInterval(TimeInterval(pomoRemainingSec))
            pomoTimer?.invalidate()
            let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.tickPomo()
            }
            timer.tolerance = 0.1
            pomoTimer = timer
        }
        updatePomoUI()
    }

    @objc private func resetPomo() {
        if isEditingPomoTime {
            endPomoTimeEdit(commit: false)
        }
        pomoTimer?.invalidate()
        pomoTimer = nil
        pomoRunning = false
        pomoEndDate = nil
        pomoRemainingSec = pomoDurationSec
        updatePomoUI()
    }

    private func tickPomo() {
        let rem = max(0, Int(ceil((pomoEndDate ?? Date()).timeIntervalSinceNow)))
        pomoRemainingSec = rem
        updatePomoUI()
        if rem == 0 {
            completePomo()
        }
    }

    private func completePomo() {
        pomoTimer?.invalidate()
        pomoTimer = nil
        pomoRunning = false
        pomoEndDate = nil
        NSSound(named: NSSound.Name("Glass"))?.play()

        let wasBreak = pomoIsBreak
        if !wasBreak {
            pomoIsBreak = true
            pomoDurationSec = 5 * 60
            pomoRemainingSec = 5 * 60
        } else {
            pomoIsBreak = false
            pomoDurationSec = pomoFocusDurationSec
            pomoRemainingSec = pomoFocusDurationSec
        }
        let bannerText = wasBreak ? "BREAK DONE - READY TO FOCUS" : "FOCUS DONE - 5m BREAK READY"
        updatePomoUI()
        updatePomoButtonStyles()

        if state != .open {
            sneakLabel.stringValue = bannerText
            applyState(.sneak, animated: true)
            sneakDismissWorkItem?.cancel()
            let dismiss = DispatchWorkItem { [weak self] in
                guard let self = self, self.state == .sneak else { return }
                self.applyState(self.collapsedTargetState, animated: true)
            }
            sneakDismissWorkItem = dismiss
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: dismiss)
        }
    }

    private func formatPomoTime(_ sec: Int) -> String {
        String(format: "%02d:%02d", sec / 60, sec % 60)
    }

    private func updatePomoUI() {
        let formatted = formatPomoTime(pomoRemainingSec)
        if compactPomoTime.stringValue != formatted {
            compactPomoTime.stringValue = formatted
        }
        let compactTag = pomoIsBreak ? "BRK" : "FOC"
        if compactPomoTag.stringValue != compactTag {
            compactPomoTag.stringValue = compactTag
        }

        if headerBuilt {
            let tabTitle = pomoRunning ? formatted : "POMO"
            if pomoTabBtn.title != tabTitle {
                pomoTabBtn.title = tabTitle
            }
        }

        guard pomoBuilt else { return }
        let timerFont = (pomoRemainingSec >= 6000) ? Self.pomoFontCompact : Self.pomoFontLarge
        if pomoTimeLabel.font !== timerFont {
            pomoTimeLabel.font = timerFont
            (pomoTimeLabel.cell as? CenteredTextFieldCell)?.font = timerFont
        }
        if pomoTimeLabel.stringValue != formatted {
            pomoTimeLabel.stringValue = formatted
        }
        let modeTitle = pomoIsBreak ? "BREAK" : "FOCUS"
        if pomoModeBtn.title != modeTitle {
            pomoModeBtn.title = modeTitle
        }
        let startTitle = pomoRunning ? "PAUSE" : "START"
        if pomoStartBtn.title != startTitle {
            pomoStartBtn.title = startTitle
        }
    }

    @objc private func togglePin() {
        isPinned.toggle()
        if headerBuilt {
            pinBtn.title = isPinned ? "PIN*" : "PIN"
            updateHeaderTabStyles()
        }
        updateOpenWatchdogState()
    }

    @objc private func cycleThemePreset() {
        ThemeManager.shared.cyclePreset()
    }

    // MARK: - Glance Panel (Live Tasks & Calendar Integration)
    private func refreshGlancePanel() {
        guard homeBuilt, state == .open else { return }

        let now = Date()
        let timeStr = AppDateFormatters.timeHHmm.string(from: now)
        let activeTasks = ReminderStore.shared.items
            .filter { !$0.isCompleted }
            .sorted { a, b in (a.isStarred != b.isStarred) ? a.isStarred : (a.createdAt > b.createdAt) }
        let visibleTasks = Array(activeTasks.prefix(3))

        let todayKey = HabitStore.currentCycleKey()
        let todayEvents = CalendarEventStore.shared.events(for: todayKey)
        let eventsLine: String
        if let firstEv = todayEvents.first {
            eventsLine = "• \(firstEv.title)" + (todayEvents.count > 1 ? " (+\(todayEvents.count - 1))" : "")
        } else {
            eventsLine = "\(activeTasks.count) active • \(AppDateFormatters.fullDate.string(from: now).prefix(14))"
        }

        let w = max(120, glanceTasksContainer.bounds.width)
        let h = glanceTasksContainer.bounds.height
        let sig = GlanceSignature(
            timeString: timeStr,
            rows: visibleTasks.map { GlanceSignature.TaskRow(id: $0.id, title: $0.title, isStarred: $0.isStarred) },
            activeCount: activeTasks.count,
            eventsLine: eventsLine,
            theme: lastAppliedThemeSignature ?? ThemeSignature.current(),
            containerWidth: Int(round(w)),
            containerHeight: Int(round(h))
        )
        guard sig != lastGlanceSignature else { return }
        lastGlanceSignature = sig

        glanceDateLabel.stringValue = timeStr
        glanceEventsLabel.stringValue = eventsLine
        glanceTasksContainer.subviews.forEach { $0.removeFromSuperview() }

        if visibleTasks.isEmpty {
            let empty = NSTextField(labelWithString: "All tasks done!")
            empty.font = dynamicFont(size: 10, weight: .medium)
            empty.textColor = kDim
            empty.alignment = .center
            empty.frame = NSRect(x: 0, y: (h - 16) / 2, width: w, height: 16)
            glanceTasksContainer.addSubview(empty)
        } else {
            let rowH: CGFloat = 22
            let boldFont = dynamicFont(size: 10.5, weight: .bold)
            let medFont = dynamicFont(size: 10.5, weight: .medium)
            let starFg = Self.starTaskColor ?? kAccent
            for (i, task) in visibleTasks.enumerated() {
                let y = h - CGFloat(i + 1) * (rowH + 3)
                let btn = NSButton(frame: NSRect(x: 0, y: y, width: w, height: rowH))
                btn.isBordered = false
                btn.alignment = .left
                btn.refusesFirstResponder = true
                let prefix = task.isStarred ? "★ " : "☐ "
                btn.attributedTitle = NSAttributedString(string: prefix + task.title, attributes: [
                    .font: task.isStarred ? boldFont : medFont,
                    .foregroundColor: task.isStarred ? starFg : kText
                ])
                btn.lineBreakMode = .byTruncatingTail
                btn.target = self
                btn.action = #selector(completeTaskFromNotch(_:))
                btn.identifier = NSUserInterfaceItemIdentifier(task.id.uuidString)
                glanceTasksContainer.addSubview(btn)
            }
        }
    }

    @objc private func completeTaskFromNotch(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let id = UUID(uuidString: raw) else { return }
        ReminderStore.shared.toggle(id: id)
        refreshGlancePanel()
        NotificationCenter.default.post(name: NSNotification.Name("com.user.tututodo.reload"), object: nil)
    }

    // MARK: - Live Battery Badge (Event-Driven IOKit)
    private func updateBatteryBadge() {
        guard headerBuilt else { return }
        var pct = 100
        var charging = false
        if let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] {
            for src in sources {
                if let info = IOPSGetPowerSourceDescription(snapshot, src)?.takeUnretainedValue() as? [String: Any] {
                    pct = info[kIOPSCurrentCapacityKey] as? Int ?? 100
                    charging = (info[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
                    break
                }
            }
        }
        lastBatteryCharging = charging
        let label = charging ? "\(pct)% CHG" : "\(pct)%"
        if batteryBadge.stringValue != label {
            batteryBadge.stringValue = label
        }
        batteryBadge.layer?.borderColor = charging
            ? (Self.chargingBorderColor ?? kBorder).cgColor
            : kBorder.cgColor
    }

    // MARK: - Event-Driven Media & System Observers (Zero Idle Polling)
    private func setupObservers() {
        NotificationCenter.default.addObserver(self, selector: #selector(onThemeChanged), name: ThemeManager.notifName, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(onThemeChanged), name: ThemeManager.notifName, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onTasksReload), name: NSNotification.Name("com.user.tututodo.reload"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onScreenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)

        DistributedNotificationCenter.default().addObserver(self, selector: #selector(onSpotifyChanged(_:)), name: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(onAppleMusicChanged(_:)), name: Notification.Name("com.apple.Music.playerInfo"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(onAppTerminated(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ptr in
            guard let ptr = ptr else { return }
            let view = Unmanaged<NotchWidgetView>.fromOpaque(ptr).takeUnretainedValue()
            DispatchQueue.main.async { [weak view] in
                guard let view = view, view.state == .open else { return }
                view.updateBatteryBadge()
            }
        }, ctx)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
            powerRunLoopSource = src
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            guard let self = self,
                  (self.state == .idle || self.state == .liveActivity),
                  let w = self.window, w.isVisible else { return }
            let pt = NSEvent.mouseLocation
            let f = self.isAnimatingCollapse ? self.windowFrame(for: self.state) : w.frame
            let topLimit = max(f.maxY, self.geometry.screenFrame.maxY) + 2.0
            if pt.x >= f.minX && pt.x <= f.maxX && pt.y >= f.minY && pt.y <= topLimit {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.state != .open else { return }
                    self.sneakDismissWorkItem?.cancel()
                    self.sneakDismissWorkItem = nil
                    self.applyState(.open, animated: true)
                }
            }
        }
    }

    @objc private func onWindowDidResignKey() {
        if isEditingPomoTime {
            endPomoTimeEdit(commit: false)
        } else if let notchWin = window as? NotchWidgetWindow, notchWin.allowKeyForInput {
            notchWin.allowKeyForInput = false
        }
    }

    @objc private func onWindowOcclusionChanged() {
        if let w = window, !w.isVisible {
            if isEditingPomoTime {
                endPomoTimeEdit(commit: false)
            }
            if state == .open && !isPinned {
                applyState(collapsedTargetState, animated: false)
            }
        }
        updateEqualizerAnimations()
        updateLocalTicker()
    }

    @objc private func onThemeChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let sig = ThemeSignature.current()
            guard sig != self.lastAppliedThemeSignature else { return }
            self.lastAppliedThemeSignature = sig
            self.applyThemeColors()
        }
    }

    @objc private func onTasksReload() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.lastGlanceSignature = nil
            if self.state == .open && self.homeBuilt && self.activeTab == .home {
                self.refreshGlancePanel()
            }
        }
    }

    @objc private func onScreenChanged() {
        geometry = NotchGeometry.current(for: window?.screen ?? NSScreen.main)
        if window != nil {
            repositionWindowToTopCenter()
        } else {
            applyState(state, animated: false)
        }
    }

    func repositionWindowToTopCenter() {
        guard let w = window else { return }
        geometry = NotchGeometry.current(for: w.screen ?? NSScreen.main)
        isAnimatingCollapse = false
        delayedShrinkWorkItem?.cancel()
        delayedShrinkWorkItem = nil
        isTransitioningWindowFrame = true
        w.setFrame(windowFrame(for: state), display: true)
        isTransitioningWindowFrame = false
        lastLaidOutSize = .zero
        applyState(state, animated: false)
    }

    @objc private func onAppTerminated(_ notif: Notification) {
        guard let app = notif.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let bundleID = app.bundleIdentifier
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if (bundleID == "com.spotify.client" && self.mediaSource == .spotify) ||
               (bundleID == "com.apple.Music" && self.mediaSource == .appleMusic) {
                self.setMediaOffline()
            }
        }
    }

    @objc private func onSpotifyChanged(_ notif: Notification) {
        // Use the notification payload directly. Never AppleScript here: Spotify posts this while
        // quitting and `tell application "Spotify"` at that instant relaunches it.
        guard let info = notif.userInfo else { return }
        let playerState = (info["Player State"] as? String) ?? ""
        if playerState == "Stopped" || playerState.isEmpty {
            if mediaSource == .spotify || mediaSource == .none { setMediaOffline() }
            return
        }
        let track = (info["Name"] as? String) ?? ""
        guard !track.isEmpty else { return }
        let playing = (playerState == "Playing")
        // Do not let a paused background Spotify notification clobber actively playing Apple Music
        if !playing && mediaSource == .appleMusic && isPlaying { return }

        let trackChanged = (track != currentTrack)
        let artist = (info["Artist"] as? String) ?? ""
        let durMs = (info["Duration"] as? NSNumber)?.doubleValue ?? 0
        let pos = (info["Playback Position"] as? NSNumber)?.doubleValue ?? currentPosition
        let trackURI = (info["Track ID"] as? String) ?? ""

        mediaQueryGen += 1
        applyMediaUpdate(
            source: .spotify,
            track: track,
            artist: artist,
            artUrl: "",
            playing: playing,
            position: pos,
            duration: durMs / 1000.0
        )

        if !trackURI.isEmpty {
            let needsResolve = (trackURI != currentTrackURI) || currentArtUrl.isEmpty
            currentTrackURI = trackURI
            if needsResolve {
                let expectedTrack = track
                SpotifyArtworkResolver.resolve(trackURI: trackURI) { [weak self] url in
                    guard let self = self,
                          self.mediaSource == .spotify,
                          self.currentTrack == expectedTrack,
                          self.currentTrackURI == trackURI else { return }
                    if let url = url, !url.isEmpty {
                        if url != self.currentArtUrl {
                            self.currentArtUrl = url
                            self.loadArt(urlStr: url)
                        }
                    } else {
                        self.clearArtwork()
                    }
                }
            }
        } else if trackChanged {
            currentTrackURI = ""
            clearArtwork()
        }
    }

    @objc private func onAppleMusicChanged(_ notif: Notification) {
        let playerState = (notif.userInfo?["Player State"] as? String) ?? ""
        if playerState == "Stopped" {
            if mediaSource == .appleMusic || mediaSource == .none { setMediaOffline() }
            return
        }
        // Small delay so a quit-in-progress Music app is already gone before we check `is running`
        appleMusicRefreshWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.refreshAppleMusic()
        }
        appleMusicRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func refreshMediaState() {
        if mediaSource == .appleMusic && isAppRunning("com.apple.Music") {
            refreshAppleMusic()
        } else if mediaSource == .spotify && isAppRunning("com.spotify.client") {
            refreshSpotify()
        } else if isAppRunning("com.spotify.client") {
            refreshSpotify(fallbackToAppleMusic: true)
        } else if isAppRunning("com.apple.Music") {
            refreshAppleMusic()
        } else {
            setMediaOffline()
        }
    }

    private func refreshActiveMediaSource() {
        switch mediaSource {
        case .spotify:    refreshSpotify()
        case .appleMusic: refreshAppleMusic()
        case .none:       refreshMediaState()
        }
    }

    private func refreshSpotify(fallbackToAppleMusic: Bool = false) {
        guard isAppRunning("com.spotify.client") else {
            if fallbackToAppleMusic && isAppRunning("com.apple.Music") {
                refreshAppleMusic()
            } else {
                setMediaOffline()
            }
            return
        }
        mediaQueryGen += 1
        let gen = mediaQueryGen
        let body = """
            if player state is playing or player state is paused then
                set trackName to name of current track
                set artistName to artist of current track
                set artUrl to artwork url of current track
                set pState to (player state is playing)
                set pPos to player position
                set pDur to (duration of current track) / 1000.0
                return trackName & "|||" & artistName & "|||" & artUrl & "|||" & pState & "|||" & pPos & "|||" & pDur
            end if
        """
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let res = runGuardedAppScript(bundleID: "com.spotify.client", appName: "Spotify", body: body)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.mediaQueryGen == gen else { return }
                if (res == "OFFLINE" || res.isEmpty) && fallbackToAppleMusic && isAppRunning("com.apple.Music") {
                    self.refreshAppleMusic()
                    return
                }
                guard isAppRunning("com.spotify.client") else {
                    self.setMediaOffline()
                    return
                }
                self.handleMediaResult(res, source: .spotify)
            }
        }
    }

    private func refreshAppleMusic() {
        guard isAppRunning("com.apple.Music") else {
            setMediaOffline()
            return
        }
        mediaQueryGen += 1
        let gen = mediaQueryGen
        let body = """
            if player state is playing or player state is paused then
                set trackName to name of current track
                set artistName to artist of current track
                set pState to (player state is playing)
                set pPos to player position
                set pDur to duration of current track
                return trackName & "|||" & artistName & "||||||" & pState & "|||" & pPos & "|||" & pDur
            end if
        """
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let res = runGuardedAppScript(bundleID: "com.apple.Music", appName: "Music", body: body)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.mediaQueryGen == gen else { return }
                guard isAppRunning("com.apple.Music") else {
                    self.setMediaOffline()
                    return
                }
                self.handleMediaResult(res, source: .appleMusic)
            }
        }
    }

    private func clearArtwork() {
        artTask?.cancel()
        artTask = nil
        currentArtUrl = ""
        cachedOpenArtImage = nil
        compactArtView.image = nil
        if homeBuilt {
            artView.image = nil
        }
    }

    private func setMediaOffline() {
        mediaQueryGen += 1
        appleMusicRefreshWorkItem?.cancel()
        appleMusicRefreshWorkItem = nil
        mediaActionRefreshWorkItem?.cancel()
        mediaActionRefreshWorkItem = nil

        let wasPlaying = isPlaying
        mediaSource = .none
        isPlaying = false
        currentTrack = ""
        currentArtist = ""
        currentTrackURI = ""
        currentPosition = 0
        currentDuration = 1
        playbackAnchorPosition = 0
        clearArtwork()

        if homeBuilt {
            setMediaControlsHidden(true)
        }
        updateEqualizerAnimations()
        updateLocalTicker()
        if state == .liveActivity || state == .sneak {
            let target = collapsedTargetState
            if state != target || wasPlaying {
                applyState(target, animated: true)
            }
        }
    }

    private func setMediaControlsHidden(_ hidden: Bool) {
        guard homeBuilt else { return }
        artView.isHidden = hidden
        playerSourceBadge.isHidden = hidden
        trackLabel.isHidden = hidden
        artistLabel.isHidden = hidden
        progressBar.isHidden = hidden
        currTimeLabel.isHidden = hidden
        durTimeLabel.isHidden = hidden
        prevBtn.isHidden = hidden
        playBtn.isHidden = hidden
        nextBtn.isHidden = hidden
        openEqView.isHidden = hidden
        offlineLabel.isHidden = !hidden
    }

    private func syncMediaViewsToCurrentState() {
        guard homeBuilt else { return }
        if mediaSource == .none {
            setMediaControlsHidden(true)
            return
        }
        playerSourceBadge.stringValue = (mediaSource == .spotify) ? "SPOTIFY" : "APPLE MUSIC"
        trackLabel.stringValue = currentTrack
        artistLabel.stringValue = currentArtist
        updatePlayButtonGlyph(playing: isPlaying)
        artView.image = cachedOpenArtImage
        let pos = interpolatedMediaPosition()
        currTimeLabel.stringValue = fmtTime(pos)
        durTimeLabel.stringValue = fmtTime(currentDuration)
        progressBar.progress = CGFloat(pos / currentDuration)
        setMediaControlsHidden(false)
    }

    private func handleMediaResult(_ res: String, source: MediaSource) {
        if res == "OFFLINE" || res.isEmpty {
            setMediaOffline()
            return
        }
        let p = res.components(separatedBy: "|||")
        guard p.count >= 6 else { return }
        applyMediaUpdate(
            source: source,
            track: p[0],
            artist: p[1],
            artUrl: p[2],
            playing: (p[3] == "true"),
            position: Double(p[4]) ?? 0,
            duration: Double(p[5]) ?? 1
        )
    }

    private func applyMediaUpdate(
        source: MediaSource,
        track: String,
        artist: String,
        artUrl: String,
        playing: Bool,
        position: Double,
        duration: Double
    ) {
        let prevSource = mediaSource
        let wasPlaying = isPlaying
        let trackChanged = (track != currentTrack && !track.isEmpty)

        mediaSource = source
        currentTrack = track
        currentArtist = artist
        isPlaying = playing
        currentDuration = max(1, duration.isFinite ? duration : 1)
        currentPosition = max(0, min(position.isFinite ? position : 0, currentDuration))
        playbackAnchorPosition = currentPosition
        playbackAnchorDate = Date()
        lastMediaSyncDate = playbackAnchorDate

        if source == .appleMusic && (prevSource != .appleMusic || trackChanged) {
            clearArtwork()
        }

        if homeBuilt {
            playerSourceBadge.stringValue = (source == .spotify) ? "SPOTIFY" : "APPLE MUSIC"
            trackLabel.stringValue = track
            artistLabel.stringValue = artist
            updatePlayButtonGlyph(playing: playing)
            if !progressBar.isScrubbing {
                currTimeLabel.stringValue = fmtTime(currentPosition)
                progressBar.progress = CGFloat(currentPosition / currentDuration)
            }
            durTimeLabel.stringValue = fmtTime(currentDuration)
            setMediaControlsHidden(false)
        }

        if !artUrl.isEmpty && artUrl != currentArtUrl {
            currentArtUrl = artUrl
            loadArt(urlStr: artUrl)
        }

        // Trigger BoringNotch sneak-peek on new track when collapsed
        if state != .open {
            if trackChanged && playing {
                sneakLabel.stringValue = "\(track) — \(artist)"
                applyState(.sneak, animated: true)
                sneakDismissWorkItem?.cancel()
                let dismiss = DispatchWorkItem { [weak self] in
                    guard let self = self, self.state == .sneak else { return }
                    self.applyState(self.collapsedTargetState, animated: true)
                }
                sneakDismissWorkItem = dismiss
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: dismiss)
            } else {
                let desired = collapsedTargetState
                if state != desired || (state == .liveActivity && wasPlaying != playing) {
                    applyState(desired, animated: true)
                }
            }
        }

        updateEqualizerAnimations()
        updateLocalTicker()
    }

    private static func downsampleImage(data: Data, maxPixelSize: CGFloat, pointSize: NSSize) -> NSImage? {
        autoreleasepool {
            guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: pointSize)
        }
    }

    private func ensureArtSession() -> URLSession {
        if let session = artSession { return session }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config)
        artSession = session
        return session
    }

    private func loadArt(urlStr: String) {
        artTask?.cancel()
        guard let url = URL(string: urlStr) else { return }
        let expectedUrl = urlStr
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpShouldHandleCookies = false
        artTask = ensureArtSession().dataTask(with: request) { [weak self] data, _, _ in
            guard let data = data, !data.isEmpty else { return }
            let openImg = Self.downsampleImage(data: data, maxPixelSize: 240, pointSize: NSSize(width: 120, height: 120))
            let compactImg = Self.downsampleImage(data: data, maxPixelSize: 48, pointSize: NSSize(width: 24, height: 24))
            guard openImg != nil || compactImg != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self = self,
                      self.mediaSource != .none,
                      self.currentArtUrl == expectedUrl else { return }
                self.cachedOpenArtImage = openImg
                self.compactArtView.image = compactImg ?? openImg
                if self.homeBuilt {
                    self.artView.image = openImg
                }
            }
        }
        artTask?.resume()
    }

    private func interpolatedMediaPosition() -> Double {
        guard isPlaying else { return currentPosition }
        let elapsed = max(0, Date().timeIntervalSince(playbackAnchorDate))
        return min(playbackAnchorPosition + elapsed, currentDuration)
    }

    private func syncMediaProgressFromAnchor() {
        guard homeBuilt, mediaSource != .none, !progressBar.isScrubbing else { return }
        let pos = interpolatedMediaPosition()
        currentPosition = pos
        currTimeLabel.stringValue = fmtTime(pos)
        progressBar.progress = CGFloat(pos / currentDuration)
    }

    private func updateLocalTicker() {
        let shouldTick = isPlaying && state == .open && activeTab == .home && homeBuilt && (window?.isVisible ?? false)
        if shouldTick {
            guard localTickTimer == nil else { return }
            resyncCounter = 0
            let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                guard let self = self, self.isPlaying, self.state == .open, self.activeTab == .home else {
                    self?.updateLocalTicker()
                    return
                }
                self.syncMediaProgressFromAnchor()
                self.resyncCounter += 1
                if self.resyncCounter >= 20 {
                    self.resyncCounter = 0
                    self.refreshActiveMediaSource()
                }
            }
            timer.tolerance = 0.15
            localTickTimer = timer
        } else {
            localTickTimer?.invalidate()
            localTickTimer = nil
        }
    }

    private func fmtTime(_ sec: Double) -> String {
        guard sec > 0 && sec.isFinite else { return "0:00" }
        let t = Int(sec)
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    private var mediaBundle: (id: String, name: String) {
        mediaSource == .appleMusic ? ("com.apple.Music", "Music") : ("com.spotify.client", "Spotify")
    }

    private func seekTo(fraction: CGFloat) {
        guard mediaSource != .none else { return }
        let targetSec = max(0, min(Double(fraction) * currentDuration, currentDuration))
        currentPosition = targetSec
        playbackAnchorPosition = targetSec
        playbackAnchorDate = Date()
        if homeBuilt {
            currTimeLabel.stringValue = fmtTime(targetSec)
        }
        mediaQueryGen += 1
        let app = mediaBundle
        DispatchQueue.global(qos: .userInitiated).async {
            _ = runGuardedAppScript(bundleID: app.id, appName: app.name, body: "set player position to \(targetSec)")
        }
    }

    private func scheduleMediaActionRefresh(delay: TimeInterval) {
        mediaActionRefreshWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.refreshActiveMediaSource()
        }
        mediaActionRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    @objc private func onPrev() {
        guard mediaSource != .none else { return }
        let app = mediaBundle
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = runGuardedAppScript(bundleID: app.id, appName: app.name, body: "previous track")
            DispatchQueue.main.async { [weak self] in
                self?.scheduleMediaActionRefresh(delay: 0.25)
            }
        }
    }

    @objc private func onPlayPause() {
        guard mediaSource != .none else { return }
        let app = mediaBundle
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = runGuardedAppScript(bundleID: app.id, appName: app.name, body: "playpause")
            DispatchQueue.main.async { [weak self] in
                self?.scheduleMediaActionRefresh(delay: 0.2)
            }
        }
    }

    @objc private func onNext() {
        guard mediaSource != .none else { return }
        let app = mediaBundle
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = runGuardedAppScript(bundleID: app.id, appName: app.name, body: "next track")
            DispatchQueue.main.async { [weak self] in
                self?.scheduleMediaActionRefresh(delay: 0.25)
            }
        }
    }
}

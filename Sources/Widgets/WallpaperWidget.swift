import AppKit
import Foundation
import ImageIO

// MARK: - Center Wallpaper Expansion Transition Manager
final class CenterWallpaperTransitionManager {
    static let shared = CenterWallpaperTransitionManager()
    private var transitionWindow: NSWindow?
    private var transitionImageView: NSView?
    private var isAnimating = false

    func animateAndSetWallpaper(url: URL, completion: (() -> Void)? = nil) {
        guard !isAnimating, let screen = NSScreen.main ?? NSScreen.screens.first else {
            completion?()
            return
        }
        isAnimating = true
        let screenFrame = screen.frame
        let scale = max(1.0, screen.backingScaleFactor)
        let maxPx = max(64.0, ceil(max(screenFrame.width, screenFrame.height) * scale))
        let targetScreens = NSScreen.screens

        DispatchQueue.global(qos: .userInitiated).async {
            var decodedCGImage: CGImage?
            autoreleasepool {
                if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
                    let options: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: maxPx
                    ]
                    decodedCGImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                }
            }

            guard let cgImg = decodedCGImage else {
                self.setNativeWallpaper(url: url, screens: targetScreens) {
                    DispatchQueue.main.async {
                        self.isAnimating = false
                        completion?()
                    }
                }
                return
            }

            DispatchQueue.main.async {
                self.runCenterExpandAnimation(
                    url: url,
                    cgImage: cgImg,
                    screenFrame: screenFrame,
                    scale: scale,
                    screens: targetScreens,
                    completion: completion
                )
            }
        }
    }

    private func runCenterExpandAnimation(
        url: URL,
        cgImage: CGImage,
        screenFrame: NSRect,
        scale: CGFloat,
        screens: [NSScreen],
        completion: (() -> Void)?
    ) {
        tearDownTransitionWindow()

        let win = NSWindow(contentRect: screenFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.isOpaque = false
        win.backgroundColor = .clear
        win.isRestorable = false
        win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone, .fullScreenDisallowsTiling]
        win.ignoresMouseEvents = true

        let localBounds = NSRect(origin: .zero, size: screenFrame.size)
        let container = NSView(frame: localBounds)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor

        let startW: CGFloat = 180, startH: CGFloat = 112
        let startFrame = NSRect(
            x: localBounds.midX - startW / 2.0,
            y: localBounds.midY - startH / 2.0,
            width: startW,
            height: startH
        )

        let iv = NSView(frame: startFrame)
        iv.wantsLayer = true
        iv.layer?.contentsScale = scale
        iv.layer?.contentsGravity = .resizeAspectFill
        iv.layer?.contents = cgImage
        iv.alphaValue = 0.0
        iv.layer?.cornerRadius = 20
        iv.layer?.masksToBounds = true
        iv.layer?.borderColor = NSColor.white.withAlphaComponent(0.4).cgColor
        iv.layer?.borderWidth = 2.0

        container.addSubview(iv)
        win.contentView = container

        transitionWindow = win
        transitionImageView = iv

        win.orderFrontRegardless()
        win.display()
        completion?()

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.35
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            iv.animator().frame = localBounds
            iv.layer?.cornerRadius = 0
            iv.layer?.borderWidth = 0
            iv.animator().alphaValue = 1.0
        }, completionHandler: {
            self.setNativeWallpaper(url: url, screens: screens) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.40) {
                    NSAnimationContext.runAnimationGroup({ ctx in
                        ctx.duration = 0.65
                        ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                        iv.animator().alphaValue = 0.0
                    }, completionHandler: {
                        self.tearDownTransitionWindow()
                        self.isAnimating = false
                    })
                }
            }
        })
    }

    private func tearDownTransitionWindow() {
        transitionImageView?.layer?.contents = nil
        transitionImageView?.removeFromSuperview()
        transitionImageView = nil
        if let win = transitionWindow {
            win.isReleasedWhenClosed = false
            win.orderOut(nil)
            win.contentView = nil
            win.close()
        }
        transitionWindow = nil
    }

    private func setNativeWallpaper(url: URL, screens: [NSScreen], completion: (() -> Void)? = nil) {
        DispatchQueue.global(qos: .userInitiated).async {
            for screen in screens {
                try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
            }
            completion?()
        }
    }
}

// MARK: - Cached Thumbnail Box
private final class CachedThumbnail {
    let cgImage: CGImage
    let cost: Int

    init(cgImage: CGImage) {
        self.cgImage = cgImage
        self.cost = cgImage.bytesPerRow * cgImage.height
    }
}

// MARK: - Lightweight Layer-Backed Wallpaper Card
private final class WallpaperCardButton: NSButton {
    let imageURL: URL
    let thumbLayer = CALayer()
    var isThumbnailRequested = false
    var hasThumbnailLoaded = false

    init(frame: NSRect, url: URL, scale: CGFloat) {
        self.imageURL = url
        super.init(frame: frame)
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = kRadius / 2
        layer?.masksToBounds = true
        layer?.backgroundColor = kSurface.cgColor

        thumbLayer.frame = bounds
        thumbLayer.contentsGravity = .resizeAspectFill
        thumbLayer.contentsScale = scale
        thumbLayer.masksToBounds = true
        layer?.insertSublayer(thumbLayer, at: 0)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbLayer.frame = bounds
        CATransaction.commit()
    }

    func setThumbnail(_ cgImage: CGImage?, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbLayer.contentsScale = scale
        thumbLayer.contents = cgImage
        CATransaction.commit()
        hasThumbnailLoaded = (cgImage != nil)
        if cgImage == nil {
            isThumbnailRequested = false
        }
    }
}

// MARK: - 13. WALLPAPER SWITCHER WIDGET (Option + W)
class WallpaperPickerView: BaseWidgetView {
    private static let itemW: CGFloat = 150
    private static let itemH: CGFloat = 95
    private static let itemGap: CGFloat = 10
    private static let supportedExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "webp", "avif"]

    private let titleLabel      = NSTextField()
    private let pathLabel       = NSTextField()
    private let chooseFolderBtn = NSButton()
    private let randomBtn       = NSButton()
    private let scrollView      = NSScrollView()
    private let contentView     = NSView()

    private var wallpaperFolderURL: URL = {
        if let savedPath = UserDefaults.standard.string(forKey: "customER_wallpaper_folder"),
           FileManager.default.fileExists(atPath: savedPath) {
            return URL(fileURLWithPath: savedPath)
        }
        let defaultWalls = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Wallpapers")
        if FileManager.default.fileExists(atPath: defaultWalls.path) {
            return defaultWalls
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
    }()

    private var imageURLs: [URL] = []
    private var cardButtons: [WallpaperCardButton] = []
    private var activeWallpaperURL: URL?
    private let thumbnailCache: NSCache<NSURL, CachedThumbnail> = {
        let cache = NSCache<NSURL, CachedThumbnail>()
        cache.countLimit = 48
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
    private let thumbnailQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.customER.wallpaperThumbnails"
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private var folderWatcher: DispatchSourceFileSystemObject?
    private var folderReloadWorkItem: DispatchWorkItem?
    private weak var observedWindow: NSWindow?
    private var isActive = false
    private var loadGeneration: Int = 0
    private var lastRenderedBoundsSize: NSSize = .zero
    private var lastRenderedURLsCount: Int = 0

    init(frame: NSRect) {
        super.init(frame: frame, widgetKey: "wallpaper_switcher")
        build()
        registerScrollAndAppObservers()
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        stopWatchingFolder()
        folderReloadWorkItem?.cancel()
        thumbnailQueue.cancelAllOperations()
        thumbnailCache.removeAllObjects()
        removeWindowObservers()
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            window?.orderOut(nil)
            deactivateAndReleaseMemory()
        } else {
            super.keyDown(with: event)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        removeWindowObservers()
        if newWindow == nil {
            deactivateAndReleaseMemory()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let win = window else {
            deactivateAndReleaseMemory()
            return
        }
        registerWindowObservers(for: win)
        DispatchQueue.main.async { [weak self] in
            self?.syncVisibilityState()
        }
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if window?.isVisible == true && !isActive {
            activateIfNeeded()
        }
    }

    private func registerScrollAndAppObservers() {
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScrollBoundsChanged),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowStateChangeDeferred),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
    }

    private func registerWindowObservers(for win: NSWindow) {
        removeWindowObservers()
        observedWindow = win
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleWindowStateChange), name: NSWindow.didBecomeKeyNotification, object: win)
        nc.addObserver(self, selector: #selector(handleWindowStateChangeDeferred), name: NSWindow.didResignKeyNotification, object: win)
        nc.addObserver(self, selector: #selector(handleWindowStateChange), name: NSWindow.didChangeOcclusionStateNotification, object: win)
        nc.addObserver(self, selector: #selector(handleWindowWillClose), name: NSWindow.willCloseNotification, object: win)
    }

    private func removeWindowObservers() {
        guard let win = observedWindow else { return }
        let nc = NotificationCenter.default
        nc.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: win)
        nc.removeObserver(self, name: NSWindow.didResignKeyNotification, object: win)
        nc.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: win)
        nc.removeObserver(self, name: NSWindow.willCloseNotification, object: win)
        observedWindow = nil
    }

    @objc private func handleWindowStateChange() {
        syncVisibilityState()
    }

    @objc private func handleWindowStateChangeDeferred() {
        DispatchQueue.main.async { [weak self] in
            self?.syncVisibilityState()
        }
    }

    @objc private func handleWindowWillClose() {
        deactivateAndReleaseMemory()
    }

    @objc private func handleScrollBoundsChanged() {
        guard isActive else { return }
        updateVisibleThumbnails()
    }

    private func syncVisibilityState() {
        if window?.isVisible == true {
            activateIfNeeded()
        } else {
            deactivateAndReleaseMemory()
        }
    }

    private func activateIfNeeded() {
        guard !isActive else { return }
        isActive = true
        startWatchingFolder()
        loadWallpapers()
    }

    private func deactivateAndReleaseMemory() {
        let hadState = isActive || !cardButtons.isEmpty || !imageURLs.isEmpty || folderWatcher != nil
        isActive = false
        loadGeneration += 1
        folderReloadWorkItem?.cancel()
        folderReloadWorkItem = nil
        thumbnailQueue.cancelAllOperations()
        stopWatchingFolder()

        guard hadState else { return }

        for card in cardButtons {
            card.setThumbnail(nil, scale: 1.0)
            card.removeFromSuperview()
        }
        cardButtons.removeAll()
        for sub in contentView.subviews {
            sub.removeFromSuperview()
        }
        contentView.frame = .zero
        imageURLs.removeAll()
        thumbnailCache.removeAllObjects()
        lastRenderedBoundsSize = .zero
        lastRenderedURLsCount = 0
    }

    private func startWatchingFolder() {
        stopWatchingFolder()
        let fd = open(wallpaperFolderURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .link, .rename, .revoke],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.scheduleFolderReload()
        }
        // Close fd exclusively in cancel handler (prevents double-close)
        source.setCancelHandler { close(fd) }
        folderWatcher = source
        source.resume()
    }

    private func scheduleFolderReload() {
        guard isActive else { return }
        folderReloadWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.isActive else { return }
            self.loadWallpapers()
        }
        folderReloadWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func stopWatchingFolder() {
        folderWatcher?.cancel()
        folderWatcher = nil
    }

    private func build() {
        titleLabel.stringValue = "WALLPAPER SWITCHER"
        titleLabel.font = dynamicFont(size: 13, weight: .bold); titleLabel.textColor = kText
        titleLabel.isEditable = false; titleLabel.isBordered = false; titleLabel.backgroundColor = .clear
        addSubview(titleLabel)

        pathLabel.stringValue = ""; pathLabel.font = dynamicFont(size: 10, weight: .bold); pathLabel.textColor = kDim; pathLabel.tag = 99
        pathLabel.alignment = .right; pathLabel.lineBreakMode = .byTruncatingHead
        pathLabel.isEditable = false; pathLabel.isBordered = false; pathLabel.backgroundColor = .clear
        addSubview(pathLabel)

        setupBtn(chooseFolderBtn, title: "Choose Folder", action: #selector(onChooseFolder))
        setupBtn(randomBtn, title: "Random Wallpaper", action: #selector(onRandomWallpaper))

        scrollView.hasVerticalScroller = true; scrollView.drawsBackground = false; scrollView.wantsLayer = true
        scrollView.layer?.cornerRadius = kRadius / 2; scrollView.layer?.backgroundColor = kSurface.cgColor
        scrollView.layer?.borderWidth = kBorderWidth; scrollView.layer?.borderColor = kBorder.cgColor

        contentView.wantsLayer = true; contentView.layer?.backgroundColor = NSColor.clear.cgColor
        scrollView.documentView = contentView
        addSubview(scrollView)
    }

    private func setupBtn(_ btn: NSButton, title: String, action: Selector) {
        btn.title = title; btn.font = dynamicFont(size: 10, weight: .bold); btn.isBordered = false; btn.wantsLayer = true; btn.tag = 100
        btn.layer?.cornerRadius = kRadius / 2; btn.layer?.backgroundColor = kAccent.cgColor
        btn.layer?.borderWidth = kBorderWidth; btn.layer?.borderColor = kBorder.cgColor
        btn.contentTintColor = (ThemeManager.shared.currentPreset == .glass || ThemeManager.shared.currentPreset == .childish) ? .white : kSurface
        btn.target = self; btn.action = action; addSubview(btn)
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        titleLabel.frame = NSRect(x: 12, y: h - 28, width: 180, height: 18)
        pathLabel.frame = NSRect(x: 200, y: h - 28, width: max(40, w - 212), height: 18)

        let btnW: CGFloat = 125, btnH: CGFloat = 24
        chooseFolderBtn.frame = NSRect(x: 12, y: h - 58, width: btnW, height: btnH)
        randomBtn.frame = NSRect(x: 12 + btnW + 8, y: h - 58, width: 135, height: btnH)
        scrollView.frame = NSRect(x: 12, y: 12, width: max(40, w - 24), height: max(40, h - 78))

        if isActive && (bounds.size != lastRenderedBoundsSize || imageURLs.count != lastRenderedURLsCount) {
            lastRenderedBoundsSize = bounds.size
            lastRenderedURLsCount = imageURLs.count
            renderGrid()
        }
    }

    private func loadWallpapers() {
        guard isActive else { return }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            activeWallpaperURL = NSWorkspace.shared.desktopImageURL(for: screen)
        }

        loadGeneration += 1
        let gen = loadGeneration
        let folderURL = wallpaperFolderURL
        pathLabel.stringValue = "\(folderURL.lastPathComponent) (loading...)"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var found: [URL] = []
            autoreleasepool {
                if let files = try? FileManager.default.contentsOfDirectory(
                    at: folderURL,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) {
                    found = files
                        .filter { Self.supportedExtensions.contains($0.pathExtension.lowercased()) }
                        .sorted { $0.lastPathComponent < $1.lastPathComponent }
                }
            }

            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.isActive, self.loadGeneration == gen else { return }
                self.imageURLs = found
                self.pathLabel.stringValue = "\(folderURL.lastPathComponent) (\(found.count) wallpapers)"
                self.lastRenderedBoundsSize = self.bounds.size
                self.lastRenderedURLsCount = found.count
                self.renderGrid()
            }
        }
    }

    private func renderGrid() {
        guard isActive else { return }
        if scrollView.bounds.width <= 0 || scrollView.bounds.height <= 0 {
            layoutSubtreeIfNeeded()
        }
        thumbnailQueue.cancelAllOperations()

        for card in cardButtons {
            card.setThumbnail(nil, scale: 1.0)
            card.removeFromSuperview()
        }
        cardButtons.removeAll()
        for sub in contentView.subviews {
            sub.removeFromSuperview()
        }

        let gridW = scrollView.bounds.width > 16 ? scrollView.bounds.width - 16 : 640.0
        let itemW = Self.itemW, itemH = Self.itemH, gap = Self.itemGap
        let cols = max(1, Int((gridW + gap) / (itemW + gap)))
        let rows = Int(ceil(Double(imageURLs.count) / Double(cols)))
        let contentH = max(scrollView.bounds.height, CGFloat(rows) * (itemH + gap) + gap)
        contentView.frame = NSRect(x: 0, y: 0, width: gridW, height: contentH)

        let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)

        for (idx, url) in imageURLs.enumerated() {
            let r = idx / cols, c = idx % cols
            let x = gap + CGFloat(c) * (itemW + gap)
            let y = contentH - CGFloat(r + 1) * (itemH + gap)

            let card = WallpaperCardButton(frame: NSRect(x: x, y: y, width: itemW, height: itemH), url: url, scale: scale)

            let isCurrent = (url.path == activeWallpaperURL?.path)
            card.layer?.borderWidth = isCurrent ? 3.0 : kBorderWidth
            card.layer?.borderColor = isCurrent ? kAccent.cgColor : kBorder.cgColor

            if isCurrent {
                let activeBadge = NSTextField(frame: NSRect(x: 6, y: itemH - 20, width: 54, height: 14))
                activeBadge.stringValue = "ACTIVE"; activeBadge.font = dynamicFont(size: 8, weight: .bold)
                activeBadge.textColor = .white; activeBadge.alignment = .center; activeBadge.tag = 100
                activeBadge.isEditable = false; activeBadge.isBordered = false; activeBadge.wantsLayer = true
                activeBadge.layer?.cornerRadius = 3; activeBadge.layer?.backgroundColor = kAccent.cgColor
                card.addSubview(activeBadge)
            }

            card.tag = idx
            card.target = self
            card.action = #selector(onWallpaperSelected(_:))
            contentView.addSubview(card)
            cardButtons.append(card)
        }

        // Start scrolled to top of grid
        contentView.scroll(NSPoint(x: 0, y: max(0, contentH - scrollView.bounds.height)))
        updateVisibleThumbnails()
    }

    private func updateVisibleThumbnails() {
        guard isActive, !cardButtons.isEmpty else { return }

        let visibleRect = scrollView.documentVisibleRect
        let loadRect = visibleRect.insetBy(dx: 0, dy: -(Self.itemH + Self.itemGap) * 1.5)
        let keepRect = visibleRect.insetBy(dx: 0, dy: -(Self.itemH + Self.itemGap) * 4.0)
        let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        let maxPx = max(64.0, ceil(max(Self.itemW, Self.itemH) * scale))
        let gen = loadGeneration

        for card in cardButtons {
            let frame = card.frame
            if frame.intersects(loadRect) {
                if card.hasThumbnailLoaded || card.isThumbnailRequested { continue }
                let nsURL = card.imageURL as NSURL
                if let cached = thumbnailCache.object(forKey: nsURL) {
                    card.setThumbnail(cached.cgImage, scale: scale)
                    continue
                }
                card.isThumbnailRequested = true
                let url = card.imageURL
                let op = BlockOperation()
                op.addExecutionBlock { [weak self, weak card, weak op] in
                    guard let op = op, !op.isCancelled else { return }
                    var decoded: CGImage?
                    autoreleasepool {
                        if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
                            let options: [CFString: Any] = [
                                kCGImageSourceCreateThumbnailFromImageAlways: true,
                                kCGImageSourceShouldCacheImmediately: true,
                                kCGImageSourceCreateThumbnailWithTransform: true,
                                kCGImageSourceThumbnailMaxPixelSize: maxPx
                            ]
                            decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                        }
                    }
                    guard !op.isCancelled, let cgImg = decoded else { return }
                    let box = CachedThumbnail(cgImage: cgImg)
                    DispatchQueue.main.async { [weak self, weak card] in
                        guard let self = self, self.isActive, self.loadGeneration == gen else { return }
                        self.thumbnailCache.setObject(box, forKey: nsURL, cost: box.cost)
                        card?.setThumbnail(cgImg, scale: scale)
                    }
                }
                thumbnailQueue.addOperation(op)
            } else if card.hasThumbnailLoaded && !frame.intersects(keepRect) {
                card.setThumbnail(nil, scale: scale)
            }
        }
    }

    @objc private func onWallpaperSelected(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < imageURLs.count else { return }
        let url = imageURLs[sender.tag]
        activeWallpaperURL = url
        let win = self.window
        CenterWallpaperTransitionManager.shared.animateAndSetWallpaper(url: url) { [weak self] in
            win?.orderOut(nil)
            self?.deactivateAndReleaseMemory()
        }
    }

    @objc private func onChooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
        panel.prompt = "Select Wallpaper Folder"; panel.directoryURL = wallpaperFolderURL
        panel.begin { [weak self] result in
            guard let self = self, result == .OK, let selectedURL = panel.url else { return }
            self.wallpaperFolderURL = selectedURL
            UserDefaults.standard.set(selectedURL.path, forKey: "customER_wallpaper_folder")
            self.thumbnailCache.removeAllObjects()
            if self.isActive {
                self.startWatchingFolder()
                self.loadWallpapers()
            }
        }
    }

    @objc private func onRandomWallpaper() {
        guard !imageURLs.isEmpty else { return }
        let candidates = imageURLs.count > 1
            ? imageURLs.filter { $0.path != activeWallpaperURL?.path }
            : imageURLs
        guard let targetURL = (candidates.isEmpty ? imageURLs : candidates).randomElement() else { return }
        activeWallpaperURL = targetURL
        let win = self.window
        CenterWallpaperTransitionManager.shared.animateAndSetWallpaper(url: targetURL) { [weak self] in
            win?.orderOut(nil)
            self?.deactivateAndReleaseMemory()
        }
    }

    override func applyTheme(preset: ThemePreset) {
        scrollView.layer?.cornerRadius = preset.cornerRadius / 2
        scrollView.layer?.backgroundColor = preset.surfaceColor.cgColor
        scrollView.layer?.borderColor = preset.borderColor.cgColor
        scrollView.layer?.borderWidth = preset.borderWidth
        for btn in [chooseFolderBtn, randomBtn] {
            btn.layer?.cornerRadius = preset.cornerRadius / 2
            btn.layer?.backgroundColor = kAccent.cgColor
            btn.layer?.borderColor = preset.borderColor.cgColor
            btn.layer?.borderWidth = preset.borderWidth
            btn.contentTintColor = (preset == .glass || preset == .childish) ? .white : kSurface
        }
        updateThemeRecursively(preset: preset)
        pathLabel.cell?.lineBreakMode = .byTruncatingHead
        if isActive {
            renderGrid()
        }
    }
}

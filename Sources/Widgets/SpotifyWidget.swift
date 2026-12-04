import AppKit
import Foundation
import ImageIO

// MARK: - 7. SPOTIFY LIVE PLAYER WIDGET (Event-Driven, Zero Idle osascript Polling)
class AudioEqualizerView: NSView {
    var isPlaying: Bool = false {
        didSet {
            guard isPlaying != oldValue else { return }
            isPlaying ? startAnimation() : stopAnimation()
        }
    }
    private var barHeights: [CGFloat] = [0.15, 0.15, 0.15, 0.15]
    private var animTimer: Timer?

    deinit { animTimer?.invalidate() }

    private func startAnimation() {
        guard animTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            for i in 0..<self.barHeights.count {
                self.barHeights[i] = CGFloat.random(in: 0.25...1.0)
            }
            self.needsDisplay = true
        }
        timer.tolerance = 0.05
        animTimer = timer
    }

    private func stopAnimation() {
        animTimer?.invalidate(); animTimer = nil
        for i in 0..<barHeights.count {
            barHeights[i] = 0.15
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let barCount = barHeights.count, gap: CGFloat = 3
        let barW = (bounds.width - CGFloat(barCount - 1) * gap) / CGFloat(barCount)
        let maxH = bounds.height
        ctx.setFillColor(kAccent.cgColor)
        for i in 0..<barCount {
            let h = max(3.0, maxH * barHeights[i])
            ctx.fill(CGRect(x: CGFloat(i) * (barW + gap), y: (maxH - h) / 2.0, width: barW, height: h))
        }
    }
}

class ProgressBarView: NSView {
    var progress: CGFloat = 0.0 {
        didSet {
            let clamped = max(0.0, min(1.0, progress))
            if clamped != progress {
                progress = clamped
            }
            if abs(progress - oldValue) > 0.0005 {
                needsDisplay = true
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(kSurface.cgColor); ctx.fill(bounds)
        ctx.setStrokeColor(kBorder.cgColor); ctx.setLineWidth(kBorderWidth); ctx.stroke(bounds)
        let fillW = max(0, min(bounds.width * progress, bounds.width))
        if fillW > 0 {
            ctx.setFillColor(kAccent.cgColor); ctx.fill(NSRect(x: 0, y: 0, width: fillW, height: bounds.height))
            let r: CGFloat = 4.0, c = CGPoint(x: fillW, y: bounds.midY)
            ctx.setFillColor(kText.cgColor); ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)); ctx.fillPath()
            ctx.setStrokeColor(kBorder.cgColor); ctx.setLineWidth(1.0); ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)); ctx.strokePath()
        }
    }
}

class SpotifyView: BaseWidgetView {
    private static let spotifyBundleID = "com.spotify.client"
    private static let artPointSize: CGFloat = 96.0
    private static let symbolConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold)
    private static let prevIcon: NSImage? = makeControlIcon("backward.end.fill", description: "Previous")
    private static let playIcon: NSImage? = makeControlIcon("play.fill", description: "Play")
    private static let pauseIcon: NSImage? = makeControlIcon("pause.fill", description: "Pause")
    private static let nextIcon: NSImage? = makeControlIcon("forward.end.fill", description: "Next")

    private static func makeControlIcon(_ symbolName: String, description: String) -> NSImage? {
        guard let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: description) else {
            return nil
        }
        let configured = base.withSymbolConfiguration(symbolConfig) ?? base
        configured.isTemplate = true
        return configured
    }

    private let eqView = AudioEqualizerView()
    private let artImageView = NSImageView()
    private let trackLabel = NSTextField(), artistLabel = NSTextField()
    private let progressBar = ProgressBarView(), currTimeLabel = NSTextField(), durTimeLabel = NSTextField()
    private let prevBtn = NSButton(), playBtn = NSButton(), nextBtn = NSButton(), statusLabel = NSTextField()

    private let artworkCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 8
        cache.totalCostLimit = 2 * 1024 * 1024
        return cache
    }()
    private let artSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }()

    private var localTickTimer: Timer?
    private var resyncTickCounter = 0
    private var currentArtUrl = ""
    private var currentTrackURI = ""
    private var isPlaying = false
    private var currentPosition: Double = 0.0
    private var currentDuration: Double = 1.0
    private var stateGeneration: Int = 0
    private var isVisibleActive = false
    private var lastArtScale: CGFloat = 0
    private var artTask: URLSessionDataTask?
    private weak var observedWindow: NSWindow?

    init(frame: NSRect) {
        super.init(frame: frame, widgetKey: "spotify")
        build()
        setupSpotifyObservers()
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        localTickTimer?.invalidate()
        artTask?.cancel()
        artSession.invalidateAndCancel()
        artworkCache.removeAllObjects()
        removeWindowObservers()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        removeWindowObservers()
        if newWindow == nil {
            releaseResourcesForHiddenState()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let win = window else {
            releaseResourcesForHiddenState()
            return
        }
        registerWindowObservers(for: win)
        DispatchQueue.main.async { [weak self] in
            self?.syncVisibilityState()
        }
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if window?.isVisible == true && !isVisibleActive {
            syncVisibilityState()
        }
    }

    private func registerWindowObservers(for win: NSWindow) {
        removeWindowObservers()
        observedWindow = win
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleWindowVisibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: win)
        nc.addObserver(self, selector: #selector(handleWindowWillClose), name: NSWindow.willCloseNotification, object: win)
        nc.addObserver(self, selector: #selector(handleBackingPropertiesChanged), name: NSWindow.didChangeBackingPropertiesNotification, object: win)
    }

    private func removeWindowObservers() {
        guard let win = observedWindow else { return }
        let nc = NotificationCenter.default
        nc.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: win)
        nc.removeObserver(self, name: NSWindow.willCloseNotification, object: win)
        nc.removeObserver(self, name: NSWindow.didChangeBackingPropertiesNotification, object: win)
        observedWindow = nil
    }

    @objc private func handleWindowVisibilityChanged() {
        syncVisibilityState()
    }

    @objc private func handleWindowWillClose() {
        releaseResourcesForHiddenState()
    }

    @objc private func handleBackingPropertiesChanged() {
        guard isVisibleActive, !currentArtUrl.isEmpty else { return }
        let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        if abs(scale - lastArtScale) > 0.01 {
            loadArtwork(from: currentArtUrl)
        }
    }

    private func syncVisibilityState() {
        if window?.isVisible == true {
            guard !isVisibleActive else { return }
            isVisibleActive = true
            querySpotifyFullState()
        } else {
            releaseResourcesForHiddenState()
        }
    }

    private func releaseResourcesForHiddenState() {
        isVisibleActive = false
        stateGeneration += 1
        localTickTimer?.invalidate()
        localTickTimer = nil
        eqView.isPlaying = false
        artTask?.cancel()
        artTask = nil
        artImageView.image = nil
        currentArtUrl = ""
        currentTrackURI = ""
        artworkCache.removeAllObjects()
    }

    private func build() {
        addSubview(eqView)

        artImageView.wantsLayer = true; artImageView.layer?.cornerRadius = 0.0
        artImageView.layer?.borderWidth = kBorderWidth; artImageView.layer?.borderColor = kBorder.cgColor
        artImageView.imageScaling = .scaleAxesIndependently; artImageView.imageAlignment = .alignCenter
        addSubview(artImageView)

        trackLabel.font = dynamicFont(size: 13, weight: .bold); trackLabel.textColor = kText
        trackLabel.isEditable = false; trackLabel.isBordered = false; trackLabel.backgroundColor = .clear; trackLabel.lineBreakMode = .byTruncatingTail
        addSubview(trackLabel)

        artistLabel.font = dynamicFont(size: 11, weight: .bold); artistLabel.textColor = kDim; artistLabel.tag = 99
        artistLabel.isEditable = false; artistLabel.isBordered = false; artistLabel.backgroundColor = .clear; artistLabel.lineBreakMode = .byTruncatingTail
        addSubview(artistLabel)

        progressBar.wantsLayer = true; addSubview(progressBar)

        currTimeLabel.font = dynamicFont(size: 10, weight: .bold); currTimeLabel.textColor = kText
        currTimeLabel.isEditable = false; currTimeLabel.isBordered = false; currTimeLabel.backgroundColor = .clear
        addSubview(currTimeLabel)

        durTimeLabel.font = dynamicFont(size: 10, weight: .bold); durTimeLabel.textColor = kDim; durTimeLabel.tag = 99
        durTimeLabel.isEditable = false; durTimeLabel.isBordered = false; durTimeLabel.backgroundColor = .clear; durTimeLabel.alignment = .right
        addSubview(durTimeLabel)

        setupBtn(prevBtn, icon: Self.prevIcon, fallbackTitle: "|<", action: #selector(onPrev))
        setupBtn(playBtn, icon: Self.playIcon, fallbackTitle: ">", action: #selector(onPlayPause))
        setupBtn(nextBtn, icon: Self.nextIcon, fallbackTitle: ">|", action: #selector(onNext))

        statusLabel.stringValue = "Spotify Offline"; statusLabel.font = dynamicFont(size: 12, weight: .bold); statusLabel.textColor = kDim; statusLabel.tag = 99
        statusLabel.alignment = .center; statusLabel.isEditable = false; statusLabel.isBordered = false; statusLabel.backgroundColor = .clear; statusLabel.isHidden = true
        addSubview(statusLabel)
    }

    private func setupBtn(_ btn: NSButton, icon: NSImage?, fallbackTitle: String, action: Selector) {
        if let icon = icon {
            btn.title = ""
            btn.image = icon
            btn.imagePosition = .imageOnly
        } else {
            btn.title = fallbackTitle
            btn.font = dynamicFont(size: 11, weight: .bold)
        }
        btn.isBordered = false; btn.wantsLayer = true; btn.tag = 100
        btn.layer?.cornerRadius = kRadius / 2; btn.layer?.backgroundColor = kAccent.cgColor; btn.layer?.borderWidth = kBorderWidth; btn.layer?.borderColor = kBorder.cgColor
        btn.contentTintColor = (ThemeManager.shared.currentPreset == .glass || ThemeManager.shared.currentPreset == .childish) ? .white : kSurface
        btn.target = self; btn.action = action; addSubview(btn)
    }

    private func updatePlayButtonAppearance(playing: Bool) {
        if let icon = playing ? Self.pauseIcon : Self.playIcon {
            playBtn.title = ""
            playBtn.image = icon
            playBtn.imagePosition = .imageOnly
        } else {
            playBtn.image = nil
            playBtn.title = playing ? "||" : ">"
        }
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height, artSize = Self.artPointSize
        eqView.frame = NSRect(x: w - 44, y: h - 22, width: 32, height: 14)
        artImageView.frame = NSRect(x: 12, y: 12, width: artSize, height: artSize)
        let infoX = artSize + 22, infoW = w - infoX - 12
        trackLabel.frame  = NSRect(x: infoX, y: h - 42, width: infoW - 36, height: 20)
        artistLabel.frame = NSRect(x: infoX, y: h - 58, width: infoW, height: 16)
        progressBar.frame   = NSRect(x: infoX, y: 46, width: infoW, height: 6)
        currTimeLabel.frame = NSRect(x: infoX, y: 28, width: infoW / 2, height: 14)
        durTimeLabel.frame  = NSRect(x: infoX + infoW / 2, y: 28, width: infoW / 2, height: 14)
        let btnW: CGFloat = 38, btnH: CGFloat = 20, gap: CGFloat = 6
        prevBtn.frame = NSRect(x: infoX, y: 6, width: btnW, height: btnH)
        playBtn.frame = NSRect(x: infoX + btnW + gap, y: 6, width: btnW, height: btnH)
        nextBtn.frame = NSRect(x: infoX + (btnW + gap) * 2, y: 6, width: btnW, height: btnH)
        statusLabel.frame = NSRect(x: 10, y: (h - 30) / 2, width: w - 20, height: 30)
    }

    // MARK: - Event-Driven Spotify Notifications (Zero Polling When Idle)
    private func setupSpotifyObservers() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(onSpotifyPlaybackNotification(_:)),
            name: Notification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(onAppTerminated(_:)),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(onAppLaunched(_:)),
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil
        )
    }

    @objc private func onAppLaunched(_ notif: Notification) {
        if let app = notif.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.bundleIdentifier == Self.spotifyBundleID {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self = self, self.isVisibleActive else { return }
                self.querySpotifyFullState()
            }
        }
    }

    @objc private func onAppTerminated(_ notif: Notification) {
        if let app = notif.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.bundleIdentifier == Self.spotifyBundleID {
            DispatchQueue.main.async { [weak self] in
                self?.showOfflineState()
            }
        }
    }

    @objc private func onSpotifyPlaybackNotification(_ notif: Notification) {
        // Never respond to a playback notification with AppleScript: Spotify posts one while it is
        // quitting, and a `tell application "Spotify"` at that moment relaunches it.
        // Everything we need is already in the notification payload.
        guard let info = notif.userInfo else { return }
        let playerState = (info["Player State"] as? String) ?? ""
        if playerState == "Stopped" || playerState.isEmpty {
            DispatchQueue.main.async { [weak self] in
                self?.showOfflineState()
            }
            return
        }
        let track = (info["Name"] as? String) ?? ""
        let artist = (info["Artist"] as? String) ?? ""
        let durationMs = (info["Duration"] as? Double) ?? ((info["Duration"] as? Int).map(Double.init) ?? 0)
        let position = (info["Playback Position"] as? Double) ?? ((info["Playback Position"] as? Int).map(Double.init))
        let trackURI = (info["Track ID"] as? String) ?? ""
        let playing = (playerState == "Playing")

        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isVisibleActive, !track.isEmpty else { return }
            self.stateGeneration += 1
            self.trackLabel.stringValue = track
            self.artistLabel.stringValue = artist
            if durationMs > 0 { self.currentDuration = durationMs / 1000.0 }
            if let pos = position { self.currentPosition = pos }
            self.isPlaying = playing
            self.updatePlayButtonAppearance(playing: playing)
            self.eqView.isPlaying = playing
            self.currTimeLabel.stringValue = self.fmtTime(self.currentPosition)
            self.durTimeLabel.stringValue = self.fmtTime(self.currentDuration)
            self.progressBar.progress = self.currentDuration > 0 ? CGFloat(self.currentPosition / self.currentDuration) : 0.0
            self.setControlsHidden(false)
            self.updateLocalTicker()

            if !trackURI.isEmpty && (trackURI != self.currentTrackURI || self.currentArtUrl.isEmpty) {
                self.currentTrackURI = trackURI
                SpotifyArtworkResolver.resolve(trackURI: trackURI) { [weak self] url in
                    guard let self = self,
                          self.isVisibleActive,
                          self.currentTrackURI == trackURI,
                          let url = url,
                          url != self.currentArtUrl else { return }
                    self.currentArtUrl = url
                    self.loadArtwork(from: url)
                }
            }
        }
    }

    private func updateLocalTicker() {
        if isPlaying && isVisibleActive {
            guard localTickTimer == nil else { return }
            resyncTickCounter = 0
            let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                guard let self = self, self.isPlaying, self.isVisibleActive else { return }
                self.currentPosition = min(self.currentPosition + 1.0, self.currentDuration)
                self.currTimeLabel.stringValue = self.fmtTime(self.currentPosition)
                self.durTimeLabel.stringValue = self.fmtTime(self.currentDuration)
                self.progressBar.progress = self.currentDuration > 0 ? CGFloat(self.currentPosition / self.currentDuration) : 0.0
                self.resyncTickCounter += 1
                // Resync drift only once every 20s while actively playing (instead of every 1s)
                if self.resyncTickCounter >= 20 {
                    self.resyncTickCounter = 0
                    self.querySpotifyFullState()
                }
            }
            timer.tolerance = 0.2
            localTickTimer = timer
        } else {
            localTickTimer?.invalidate()
            localTickTimer = nil
        }
    }

    private func fmtTime(_ sec: Double) -> String {
        guard sec > 0 && !sec.isNaN && !sec.isInfinite else { return "0:00" }
        let t = Int(sec); return String(format: "%d:%02d", t / 60, t % 60)
    }

    private func querySpotifyFullState() {
        guard isVisibleActive else { return }
        guard isAppRunning(Self.spotifyBundleID) else {
            showOfflineState()
            return
        }
        stateGeneration += 1
        let gen = stateGeneration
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
            let res = runGuardedAppScript(bundleID: Self.spotifyBundleID, appName: "Spotify", body: body)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.isVisibleActive, self.stateGeneration == gen else { return }
                self.handleSpotifyResult(res)
            }
        }
    }

    private func showOfflineState() {
        stateGeneration += 1
        isPlaying = false
        eqView.isPlaying = false
        updateLocalTicker()
        artTask?.cancel()
        artTask = nil
        artImageView.image = nil
        currentArtUrl = ""
        currentTrackURI = ""
        artworkCache.removeAllObjects()
        setControlsHidden(true)
        statusLabel.stringValue = "Spotify Offline"
    }

    private func setControlsHidden(_ hidden: Bool) {
        eqView.isHidden = hidden
        artImageView.isHidden = hidden
        trackLabel.isHidden = hidden
        artistLabel.isHidden = hidden
        progressBar.isHidden = hidden
        currTimeLabel.isHidden = hidden
        durTimeLabel.isHidden = hidden
        prevBtn.isHidden = hidden
        playBtn.isHidden = hidden
        nextBtn.isHidden = hidden
        statusLabel.isHidden = !hidden
    }

    private func handleSpotifyResult(_ res: String) {
        guard isAppRunning(Self.spotifyBundleID) else {
            showOfflineState()
            return
        }
        if res == "OFFLINE" || res.isEmpty {
            showOfflineState()
            return
        }
        let p = res.components(separatedBy: "|||")
        guard p.count >= 6 else { return }
        trackLabel.stringValue = p[0]
        artistLabel.stringValue = p[1]
        isPlaying = (p[3] == "true")
        updatePlayButtonAppearance(playing: isPlaying)
        eqView.isPlaying = isPlaying
        currentPosition = Double(p[4]) ?? 0.0
        currentDuration = max(1.0, Double(p[5]) ?? 1.0)
        currTimeLabel.stringValue = fmtTime(currentPosition)
        durTimeLabel.stringValue = fmtTime(currentDuration)
        progressBar.progress = CGFloat(currentPosition / currentDuration)
        setControlsHidden(false)
        updateLocalTicker()

        if !p[2].isEmpty && (p[2] != currentArtUrl || artImageView.image == nil) {
            currentArtUrl = p[2]
            loadArtwork(from: p[2])
        }
    }

    private func loadArtwork(from urlStr: String) {
        artTask?.cancel()
        guard isVisibleActive, let url = URL(string: urlStr) else { return }

        let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        let maxPx = max(64.0, ceil(Self.artPointSize * scale))
        let cacheKey = "\(urlStr)@\(Int(maxPx))" as NSString

        if let cached = artworkCache.object(forKey: cacheKey) {
            lastArtScale = scale
            artImageView.image = cached
            return
        }

        let targetSize = NSSize(width: Self.artPointSize, height: Self.artPointSize)
        let task = artSession.dataTask(with: url) { [weak self] data, _, error in
            guard error == nil, let data = data else { return }
            var downsampled: NSImage?
            var byteCost = 0
            autoreleasepool {
                if let source = CGImageSourceCreateWithData(data as CFData, nil) {
                    let options: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: maxPx
                    ]
                    if let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                        byteCost = cgImg.bytesPerRow * cgImg.height
                        downsampled = NSImage(cgImage: cgImg, size: targetSize)
                    }
                }
            }
            guard let img = downsampled else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.isVisibleActive, self.currentArtUrl == urlStr else { return }
                self.artworkCache.setObject(img, forKey: cacheKey, cost: byteCost)
                self.lastArtScale = scale
                self.artImageView.image = img
            }
        }
        artTask = task
        task.resume()
    }

    @objc private func onPrev() {
        guard isAppRunning(Self.spotifyBundleID) else { showOfflineState(); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = runGuardedAppScript(bundleID: Self.spotifyBundleID, appName: "Spotify", body: "previous track")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.querySpotifyFullState()
            }
        }
    }

    @objc private func onPlayPause() {
        guard isAppRunning(Self.spotifyBundleID) else { showOfflineState(); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = runGuardedAppScript(bundleID: Self.spotifyBundleID, appName: "Spotify", body: "playpause")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.querySpotifyFullState()
            }
        }
    }

    @objc private func onNext() {
        guard isAppRunning(Self.spotifyBundleID) else { showOfflineState(); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = runGuardedAppScript(bundleID: Self.spotifyBundleID, appName: "Spotify", body: "next track")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.querySpotifyFullState()
            }
        }
    }

    override func applyTheme(preset: ThemePreset) {
        artImageView.layer?.borderColor = preset.borderColor.cgColor
        artImageView.layer?.borderWidth = preset.borderWidth
        for btn in [prevBtn, playBtn, nextBtn] {
            btn.layer?.cornerRadius = preset.cornerRadius / 2
            btn.layer?.backgroundColor = kAccent.cgColor
            btn.layer?.borderColor = preset.borderColor.cgColor
            btn.layer?.borderWidth = preset.borderWidth
            btn.contentTintColor = (preset == .glass || preset == .childish) ? .white : kSurface
        }
        updateThemeRecursively(preset: preset)
        progressBar.needsDisplay = true
        eqView.needsDisplay = true
    }
}

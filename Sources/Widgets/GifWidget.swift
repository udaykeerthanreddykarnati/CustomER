import AppKit
import Foundation
import ImageIO

// MARK: - 8. TRANSPARENT GIF WIDGET (Click to Play/Pause, Drag to Reposition)
class GifView: BaseWidgetView {
    private let imageHostView = NSView()
    private var localDragStart: NSPoint = .zero
    private var localWinOrigin: NSPoint = .zero
    private var dragMoved = false

    private var gifURL: URL?
    private var frameCount: Int = 0
    private var currentFrameIndex: Int = 0
    private var isPlaying: Bool = false
    private var didAttemptLoad: Bool = false
    private var loadGeneration: Int = 0
    private var playbackGeneration: Int = 0
    private var lastLoadedScale: CGFloat = 0
    private weak var observedWindow: NSWindow?

    init(frame: NSRect) {
        super.init(frame: frame, widgetKey: "gif")
        allowWindowDrag = false
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        isPlaying = false
        playbackGeneration += 1
        loadGeneration += 1
        removeWindowObservers()
    }

    private func build() {
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor

        imageHostView.wantsLayer = true
        imageHostView.layer?.isOpaque = false
        imageHostView.layer?.backgroundColor = NSColor.clear.cgColor
        imageHostView.layer?.contentsGravity = .resizeAspect
        imageHostView.layer?.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        addSubview(imageHostView)
    }

    override func applyTheme(preset: ThemePreset) {
        // Keep GIF widget transparent regardless of theme changes
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func layout() {
        super.layout()
        imageHostView.frame = bounds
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
        if window?.isVisible == true && !didAttemptLoad && !isPlaying {
            loadFirstFrame()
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
        guard window?.isVisible == true, !isPlaying else { return }
        let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        if abs(scale - lastLoadedScale) > 0.01 {
            loadFirstFrame()
        }
    }

    private func syncVisibilityState() {
        if window?.isVisible == true {
            if !didAttemptLoad && !isPlaying {
                loadFirstFrame()
            }
        } else {
            releaseResourcesForHiddenState()
        }
    }

    private func releaseResourcesForHiddenState() {
        isPlaying = false
        playbackGeneration += 1
        loadGeneration += 1
        didAttemptLoad = false
        currentFrameIndex = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageHostView.layer?.contents = nil
        CATransaction.commit()
    }

    private func loadFirstFrame() {
        didAttemptLoad = true
        loadGeneration += 1
        let gen = loadGeneration
        let targetSize = bounds.size
        let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        let maxPx = max(64.0, ceil(max(targetSize.width, targetSize.height) * scale))
        let existingURL = gifURL

        DispatchQueue.global(qos: .utility).async { [weak self] in
            var resolvedURL: URL? = existingURL
            var totalFrames = 0
            var decodedCGImage: CGImage?

            autoreleasepool {
                if resolvedURL == nil || !(resolvedURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false) {
                    let dir = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("CustomERGifs")
                    if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                        resolvedURL = files
                            .filter { $0.pathExtension.lowercased() == "gif" }
                            .sorted { $0.lastPathComponent < $1.lastPathComponent }
                            .first
                    }
                }

                if let url = resolvedURL, let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
                    totalFrames = CGImageSourceGetCount(source)
                    if totalFrames > 0 {
                        let options: [CFString: Any] = [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceShouldCacheImmediately: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: maxPx
                        ]
                        decodedCGImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                    }
                }
            }

            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.loadGeneration == gen, self.window?.isVisible == true else { return }
                self.gifURL = resolvedURL
                self.frameCount = totalFrames
                self.currentFrameIndex = 0
                self.lastLoadedScale = scale
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.imageHostView.layer?.contentsScale = scale
                self.imageHostView.layer?.contents = decodedCGImage
                CATransaction.commit()
            }
        }
    }

    private func startPlayback() {
        guard let url = gifURL, frameCount > 1, window?.isVisible == true else { return }
        isPlaying = true
        playbackGeneration += 1
        let gen = playbackGeneration
        let startIndex = frameCount > 0 ? (currentFrameIndex % frameCount) : 0
        var options: [CFString: Any] = [
            kCGImageAnimationStartIndex: startIndex
        ]
        if let infiniteLoop = kCFNumberPositiveInfinity {
            options[kCGImageAnimationLoopCount] = infiniteLoop
        }

        let status = CGAnimateImageAtURLWithBlock(url as CFURL, options as CFDictionary) { [weak self] index, image, stop in
            guard let self = self, self.isPlaying, self.playbackGeneration == gen, self.window?.isVisible == true else {
                stop.pointee = true
                return
            }
            self.currentFrameIndex = index
            self.didAttemptLoad = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.imageHostView.layer?.contents = image
            CATransaction.commit()
        }

        if status != noErr {
            isPlaying = false
        }
    }

    private func pausePlayback() {
        isPlaying = false
        playbackGeneration += 1

        // Downsample the paused full-res frame to exact widget pixels so paused RAM stays minimal.
        let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        let maxPx = Int(max(64.0, ceil(max(bounds.width, bounds.height) * scale)))
        guard let currentObj = imageHostView.layer?.contents,
              CFGetTypeID(currentObj as CFTypeRef) == CGImage.typeID else {
            return
        }
        let currentImage = currentObj as! CGImage
        guard currentImage.width > maxPx || currentImage.height > maxPx else { return }

        loadGeneration += 1
        let gen = loadGeneration
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var resized: CGImage?
            autoreleasepool {
                resized = Self.downsampleCGImage(currentImage, maxPixelSize: maxPx)
            }
            guard let finalImage = resized else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.isPlaying, self.loadGeneration == gen, self.window?.isVisible == true else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.imageHostView.layer?.contentsScale = scale
                self.imageHostView.layer?.contents = finalImage
                CATransaction.commit()
            }
        }
    }

    private static func downsampleCGImage(_ image: CGImage, maxPixelSize: Int) -> CGImage? {
        let srcW = CGFloat(image.width)
        let srcH = CGFloat(image.height)
        guard srcW > 0, srcH > 0 else { return nil }
        let ratio = min(CGFloat(maxPixelSize) / srcW, CGFloat(maxPixelSize) / srcH)
        guard ratio < 1.0 else { return image }
        let dstW = max(1, Int(round(srcW * ratio)))
        let dstH = max(1, Int(round(srcH * ratio)))

        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: dstW,
            height: dstH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) else { return nil }

        ctx.interpolationQuality = .high
        ctx.clear(CGRect(x: 0, y: 0, width: dstW, height: dstH))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
        return ctx.makeImage()
    }

    override func mouseDown(with event: NSEvent) {
        localDragStart = NSEvent.mouseLocation
        if let w = window { localWinOrigin = w.frame.origin }
        dragMoved = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let w = window else { return }
        let c = NSEvent.mouseLocation
        let dx = c.x - localDragStart.x, dy = c.y - localDragStart.y
        if abs(dx) > 2 || abs(dy) > 2 {
            dragMoved = true
            w.setFrameOrigin(NSPoint(x: localWinOrigin.x + dx, y: localWinOrigin.y + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        if !dragMoved {
            if isPlaying {
                pausePlayback()
            } else {
                startPlayback()
            }
        } else if let w = window {
            PositionManager.shared.savePosition(key: widgetKey, origin: w.frame.origin)
        }
    }
}

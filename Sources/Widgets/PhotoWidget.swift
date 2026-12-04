import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Presets & Data Model

enum PhotoAspectPreset: String, CaseIterable {
    case square = "1:1"
    case portrait2x3 = "2:3"
    case landscape3x2 = "3:2"
    case classic4x3 = "4:3"
    case portrait3x4 = "3:4"
    case vertical9x16 = "9:16"
    case wide16x9 = "16:9"
    case free = "free"

    var menuTitle: String {
        switch self {
        case .square:       return "1x1 (Square)"
        case .portrait2x3:  return "2x3 (Portrait)"
        case .landscape3x2: return "3x2 (Landscape)"
        case .classic4x3:   return "4x3 (Classic)"
        case .portrait3x4:  return "3x4 (Portrait)"
        case .vertical9x16: return "9x16 (Vertical)"
        case .wide16x9:     return "16x9 (Wide)"
        case .free:         return "Free (Custom)"
        }
    }

    var badgeTitle: String {
        switch self {
        case .square:       return "1x1"
        case .portrait2x3:  return "2x3"
        case .landscape3x2: return "3x2"
        case .classic4x3:   return "4x3"
        case .portrait3x4:  return "3x4"
        case .vertical9x16: return "9x16"
        case .wide16x9:     return "16x9"
        case .free:         return "FREE"
        }
    }

    var ratio: CGFloat? {
        switch self {
        case .square:       return 1.0
        case .portrait2x3:  return 2.0 / 3.0
        case .landscape3x2: return 3.0 / 2.0
        case .classic4x3:   return 4.0 / 3.0
        case .portrait3x4:  return 3.0 / 4.0
        case .vertical9x16: return 9.0 / 16.0
        case .wide16x9:     return 16.0 / 9.0
        case .free:         return nil
        }
    }

    static func nearest(for imageSize: CGSize) -> PhotoAspectPreset {
        guard imageSize.width > 0, imageSize.height > 0 else { return .square }
        let actualRatio = imageSize.width / imageSize.height
        var bestPreset: PhotoAspectPreset = .square
        var bestDistance = CGFloat.greatestFiniteMagnitude

        for preset in PhotoAspectPreset.allCases {
            guard let targetRatio = preset.ratio else { continue }
            let dist = abs(log(actualRatio / targetRatio))
            if dist < bestDistance {
                bestDistance = dist
                bestPreset = preset
            }
        }
        return bestPreset
    }
}

enum PhotoSizePreset: String, CaseIterable {
    case small
    case medium
    case large

    var menuTitle: String {
        switch self {
        case .small:  return "Small"
        case .medium: return "Medium"
        case .large:  return "Large"
        }
    }

    var baseSide: CGFloat {
        switch self {
        case .small:  return 180.0
        case .medium: return 250.0
        case .large:  return 350.0
        }
    }

    func size(for aspect: PhotoAspectPreset, currentSize: CGSize) -> NSSize {
        Self.size(baseSide: baseSide, for: aspect, currentSize: currentSize)
    }

    static func size(baseSide: CGFloat, for aspect: PhotoAspectPreset, currentSize: CGSize) -> NSSize {
        let ratio = aspect.ratio ?? max(0.35, min(2.8, currentSize.width / max(1.0, currentSize.height)))
        let rawW = round(baseSide * sqrt(ratio))
        let rawH = round(baseSide / sqrt(ratio))
        return clampSize(NSSize(width: rawW, height: rawH), ratio: aspect.ratio)
    }

    static func clampSize(_ proposed: NSSize, ratio: CGFloat?, minSide: CGFloat = 90.0, maxSide: CGFloat = 720.0) -> NSSize {
        var w = proposed.width
        var h = proposed.height
        if let ratio = ratio, ratio > 0 {
            let minH = max(minSide, minSide / ratio)
            let maxH = min(maxSide, maxSide / ratio)
            if h < minH { h = minH }
            if h > maxH { h = maxH }
            w = h * ratio
            if w < minSide { w = minSide; h = w / ratio }
            if w > maxSide { w = maxSide; h = w / ratio }
            return NSSize(width: round(w), height: round(h))
        }
        w = max(minSide, min(maxSide, w))
        h = max(minSide, min(maxSide, h))
        return NSSize(width: round(w), height: round(h))
    }
}

enum PhotoCornerStyle: String, CaseIterable {
    case sharp
    case soft
    case round

    var menuTitle: String {
        switch self {
        case .sharp: return "Sharp (0px)"
        case .soft:  return "Soft (10px)"
        case .round: return "Rounded (18px)"
        }
    }

    var radius: CGFloat {
        switch self {
        case .sharp: return 0.0
        case .soft:  return 10.0
        case .round: return 18.0
        }
    }
}

struct PhotoWidgetItem: Codable, Identifiable {
    let id: UUID
    var imagePath: String
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var aspectPreset: String
    var fillMode: String
    var showBorder: Bool
    var cornerStyle: String

    var frame: NSRect {
        get { NSRect(x: x, y: y, width: width, height: height) }
        set {
            x = Double(newValue.origin.x)
            y = Double(newValue.origin.y)
            width = Double(newValue.size.width)
            height = Double(newValue.size.height)
        }
    }

    var preset: PhotoAspectPreset {
        PhotoAspectPreset(rawValue: aspectPreset) ?? .free
    }

    var corner: PhotoCornerStyle {
        PhotoCornerStyle(rawValue: cornerStyle) ?? .sharp
    }

    var isFill: Bool {
        fillMode != "fit"
    }
}

// MARK: - Persistence Store

final class PhotoWidgetStore {
    static let shared = PhotoWidgetStore()
    static let photosChangedNotification = Notification.Name("com.user.CustomER.photosChanged")
    private let fileURL = AppPaths.file("photo_widgets.json")
    private(set) var items: [PhotoWidgetItem] = []

    private init() {
        load()
    }

    private func postChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.photosChangedNotification, object: nil)
        }
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([PhotoWidgetItem].self, from: data) else {
            items = []
            return
        }
        items = decoded
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(items) {
            AppPaths.writeAtomically(data, to: fileURL)
        }
    }

    func add(_ item: PhotoWidgetItem) {
        items.append(item)
        save()
        postChanged()
    }

    func update(_ updated: PhotoWidgetItem) {
        if let idx = items.firstIndex(where: { $0.id == updated.id }) {
            items[idx] = updated
            save()
            postChanged()
        }
    }

    func remove(id: UUID) {
        items.removeAll { $0.id == id }
        save()
        postChanged()
    }

    func item(for id: UUID) -> PhotoWidgetItem? {
        items.first { $0.id == id }
    }
}

// MARK: - Photo Widget Lifecycle Manager

final class PhotoWidgetManager {
    static let shared = PhotoWidgetManager()

    private var windowFactory: ((NSRect, NSView) -> NSWindow)?
    private(set) var photoWindows: [UUID: NSWindow] = [:]
    private(set) var isPickerOpen: Bool = false
    private(set) var arePhotosHidden: Bool = false

    static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "tif", "bmp", "gif"
    ]

    private init() {}

    func configure(windowFactory: @escaping (NSRect, NSView) -> NSWindow) {
        self.windowFactory = windowFactory
    }

    func restoreAll(hidden: Bool = false) {
        arePhotosHidden = hidden
        PhotoWidgetStore.shared.load()
        for var item in PhotoWidgetStore.shared.items {
            let clamped = PositionManager.shared.clampToScreens(origin: item.frame.origin, size: item.frame.size)
            if clamped != item.frame.origin {
                item.x = Double(clamped.x)
                item.y = Double(clamped.y)
                PhotoWidgetStore.shared.update(item)
            }
            spawnWindow(for: item, hidden: hidden)
        }
    }

    func promptAddPhotoWidget() {
        guard !isPickerOpen else { return }
        isPickerOpen = true

        let panel = NSOpenPanel()
        panel.title = "Add Photo Widget"
        panel.prompt = "Add"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]

        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard let self = self else { return }
            self.isPickerOpen = false
            guard response == .OK, !panel.urls.isEmpty else { return }
            if self.arePhotosHidden {
                self.showAll()
            }
            for (idx, url) in panel.urls.enumerated() {
                self.createPhotoWidget(imageURL: url, cascadeIndex: idx)
            }
        }
    }

    func createPhotoWidget(imageURL: URL, cascadeIndex: Int = 0) {
        let dims = Self.imageDimensions(at: imageURL) ?? NSSize(width: 250, height: 250)
        let preset = PhotoAspectPreset.nearest(for: dims)
        let size = PhotoSizePreset.medium.size(for: preset, currentSize: dims)

        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let offset = CGFloat(cascadeIndex) * 26.0
        let rawOrigin = NSPoint(
            x: round(screenFrame.midX - size.width / 2.0 + offset),
            y: round(screenFrame.midY - size.height / 2.0 - offset)
        )
        let clampedOrigin = PositionManager.shared.clampToScreens(origin: rawOrigin, size: size)

        let item = PhotoWidgetItem(
            id: UUID(),
            imagePath: imageURL.path,
            x: Double(clampedOrigin.x),
            y: Double(clampedOrigin.y),
            width: Double(size.width),
            height: Double(size.height),
            aspectPreset: preset.rawValue,
            fillMode: "fill",
            showBorder: false,
            cornerStyle: PhotoCornerStyle.sharp.rawValue
        )
        PhotoWidgetStore.shared.add(item)
        spawnWindow(for: item, hidden: arePhotosHidden)
    }

    func promptChangeImage(for id: UUID) {
        guard !isPickerOpen else { return }
        isPickerOpen = true

        let panel = NSOpenPanel()
        panel.title = "Choose Image"
        panel.prompt = "Select"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]

        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard let self = self else { return }
            self.isPickerOpen = false
            guard response == .OK, let url = panel.url else { return }
            (self.photoWindows[id]?.contentView as? PhotoWidgetView)?.applyImageURL(url)
        }
    }

    func menu(for id: UUID) -> NSMenu? {
        (photoWindows[id]?.contentView as? PhotoWidgetView)?.buildContextMenu()
    }

    func duplicatePhotoWidget(from source: PhotoWidgetItem) {
        let size = source.frame.size
        let rawOrigin = NSPoint(x: source.frame.origin.x + 28, y: source.frame.origin.y - 28)
        let clampedOrigin = PositionManager.shared.clampToScreens(origin: rawOrigin, size: size)

        let copy = PhotoWidgetItem(
            id: UUID(),
            imagePath: source.imagePath,
            x: Double(clampedOrigin.x),
            y: Double(clampedOrigin.y),
            width: Double(size.width),
            height: Double(size.height),
            aspectPreset: source.aspectPreset,
            fillMode: source.fillMode,
            showBorder: source.showBorder,
            cornerStyle: source.cornerStyle
        )
        PhotoWidgetStore.shared.add(copy)
        spawnWindow(for: copy, hidden: arePhotosHidden)
    }

    func removePhotoWidget(id: UUID) {
        PhotoWidgetStore.shared.remove(id: id)
        if let win = photoWindows.removeValue(forKey: id) {
            (win.contentView as? PhotoWidgetView)?.releaseDecodedImage()
            win.isReleasedWhenClosed = false
            win.orderOut(nil)
            win.contentView = nil
            win.close()
        }
    }

    func hideAll() {
        arePhotosHidden = true
        for win in photoWindows.values {
            (win.contentView as? PhotoWidgetView)?.releaseDecodedImage()
            win.orderOut(nil)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: PhotoWidgetStore.photosChangedNotification, object: nil)
        }
    }

    func showAll() {
        arePhotosHidden = false
        for win in photoWindows.values {
            win.orderFrontRegardless()
            (win.contentView as? PhotoWidgetView)?.reloadImageIfNeeded()
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: PhotoWidgetStore.photosChangedNotification, object: nil)
        }
    }

    func toggleAll() -> Bool {
        if arePhotosHidden {
            showAll()
            return true
        } else {
            hideAll()
            return false
        }
    }

    func clampAllToScreens() {
        for (id, win) in photoWindows {
            let clamped = PositionManager.shared.clampToScreens(origin: win.frame.origin, size: win.frame.size)
            if clamped != win.frame.origin {
                win.setFrameOrigin(clamped)
                (win.contentView as? PhotoWidgetView)?.syncOrigin(clamped)
                if var item = PhotoWidgetStore.shared.item(for: id) {
                    item.x = Double(clamped.x)
                    item.y = Double(clamped.y)
                    PhotoWidgetStore.shared.update(item)
                }
            }
        }
    }

    private func spawnWindow(for item: PhotoWidgetItem, hidden: Bool) {
        if let existing = photoWindows[item.id] {
            if !hidden {
                existing.orderFrontRegardless()
                (existing.contentView as? PhotoWidgetView)?.reloadImageIfNeeded()
            }
            return
        }
        guard let factory = windowFactory else { return }
        let view = PhotoWidgetView(frame: NSRect(origin: .zero, size: item.frame.size), item: item, initiallyHidden: hidden)
        let win = factory(item.frame, view)
        if hidden {
            view.releaseDecodedImage()
            win.orderOut(nil)
        }
        photoWindows[item.id] = win
    }

    static func imageDimensions(at url: URL) -> CGSize? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let pxW = props[kCGImagePropertyPixelWidth] as? CGFloat,
                  let pxH = props[kCGImagePropertyPixelHeight] as? CGFloat,
                  pxW > 0, pxH > 0 else {
                return nil
            }
            // Orientations 5...8 swap pixel width and height
            if let orientation = props[kCGImagePropertyOrientation] as? Int, orientation >= 5 && orientation <= 8 {
                return CGSize(width: pxH, height: pxW)
            }
            return CGSize(width: pxW, height: pxH)
        }
    }

    static func isSupportedImageURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        if supportedImageExtensions.contains(ext) { return true }
        if let type = UTType(filenameExtension: ext), type.conforms(to: .image) { return true }
        return false
    }
}

// MARK: - Photo Widget View (Pure Borderless Image, Zero Hover Chrome)

class PhotoWidgetView: BaseWidgetView {
    private static let decodeQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.customER.photoDecode"
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .utility
        return queue
    }()

    let itemID: UUID
    private var item: PhotoWidgetItem
    private var loadGeneration: Int = 0
    private var hasDecodedImage: Bool = false
    private var didAttemptDecode: Bool = false
    private var lastDecodedScale: CGFloat = 0
    private weak var pendingDecodeOp: Operation?
    private weak var observedWindow: NSWindow?

    private let imageHostView = NSView()
    private let placeholderLabel = NSTextField()
    private let dropHighlightLayer = CALayer()

    private var isResizing = false
    private var didResizeDuringDrag = false
    private var didFreeResizeDuringDrag = false
    private var didMoveDuringDrag = false
    private var dragStartScreen: NSPoint = .zero
    private var initialWindowFrame: NSRect = .zero

    init(frame: NSRect, item: PhotoWidgetItem, initiallyHidden: Bool = false) {
        self.itemID = item.id
        self.item = item
        super.init(frame: frame, widgetKey: "photo_\(item.id.uuidString)")
        allowWindowDrag = false
        registerForDraggedTypes([.fileURL])
        build()
        applyVisualStyle()
        if !initiallyHidden {
            reloadImage()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        pendingDecodeOp?.cancel()
        removeWindowObservers()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        removeWindowObservers()
        if newWindow == nil {
            releaseDecodedImage()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let win = window else {
            releaseDecodedImage()
            return
        }
        registerWindowObservers(for: win)
        DispatchQueue.main.async { [weak self] in
            self?.syncVisibilityState()
        }
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if window?.isVisible == true && !didAttemptDecode {
            reloadImage()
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
        releaseDecodedImage()
    }

    @objc private func handleBackingPropertiesChanged() {
        guard window?.isVisible == true else { return }
        let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        if abs(scale - lastDecodedScale) > 0.01 {
            reloadImage()
        }
    }

    private func syncVisibilityState() {
        if window?.isVisible == true {
            reloadImageIfNeeded()
        } else {
            releaseDecodedImage()
        }
    }

    func syncOrigin(_ origin: NSPoint) {
        item.x = Double(origin.x)
        item.y = Double(origin.y)
    }

    func releaseDecodedImage() {
        loadGeneration += 1
        pendingDecodeOp?.cancel()
        pendingDecodeOp = nil
        hasDecodedImage = false
        didAttemptDecode = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageHostView.layer?.contents = nil
        CATransaction.commit()
    }

    func reloadImageIfNeeded() {
        guard !hasDecodedImage && !didAttemptDecode else { return }
        reloadImage()
    }

    private func build() {
        imageHostView.wantsLayer = true
        imageHostView.layer?.masksToBounds = true
        imageHostView.layer?.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        addSubview(imageHostView)

        placeholderLabel.stringValue = "Drop image or right-click"
        placeholderLabel.font = dynamicFont(size: 11, weight: .bold)
        placeholderLabel.textColor = kText
        placeholderLabel.alignment = .center
        placeholderLabel.isEditable = false
        placeholderLabel.isBordered = false
        placeholderLabel.backgroundColor = .clear
        placeholderLabel.isHidden = true
        placeholderLabel.tag = 100
        addSubview(placeholderLabel)

        dropHighlightLayer.borderColor = kAccent.cgColor
        dropHighlightLayer.borderWidth = 3.0
        dropHighlightLayer.isHidden = true
        layer?.addSublayer(dropHighlightLayer)
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let inset: CGFloat = item.showBorder ? 3.0 : 0.0

        imageHostView.frame = bounds.insetBy(dx: inset, dy: inset)
        dropHighlightLayer.frame = bounds
        dropHighlightLayer.cornerRadius = item.corner.radius
        placeholderLabel.frame = NSRect(x: 12, y: (h - 20) / 2.0, width: max(40, w - 24), height: 20)
    }

    override func applyTheme(preset: ThemePreset) {
        applyVisualStyle()
    }

    private func applyVisualStyle() {
        let inset: CGFloat = item.showBorder ? 3.0 : 0.0
        let cornerRadius = item.corner.radius

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        if item.showBorder {
            layer?.backgroundColor = kBg.cgColor
            layer?.borderColor = kBorder.cgColor
            layer?.borderWidth = max(kBorderWidth, 1.5)
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderColor = NSColor.clear.cgColor
            layer?.borderWidth = 0.0
        }

        imageHostView.layer?.cornerRadius = max(0.0, cornerRadius - inset)
        imageHostView.layer?.contentsGravity = item.isFill ? .resizeAspectFill : .resizeAspect
        imageHostView.layer?.backgroundColor = item.showBorder ? kSurface.cgColor : NSColor.clear.cgColor
        dropHighlightLayer.borderColor = kAccent.cgColor
        dropHighlightLayer.cornerRadius = cornerRadius
        CATransaction.commit()

        placeholderLabel.textColor = kText
        placeholderLabel.font = dynamicFont(size: 11, weight: .bold)
        needsLayout = true
    }

    private func reloadImage() {
        loadGeneration += 1
        let gen = loadGeneration
        didAttemptDecode = true
        pendingDecodeOp?.cancel()

        let path = item.imagePath
        let inset: CGFloat = item.showBorder ? 3.0 : 0.0
        let targetW = max(1.0, bounds.width - inset * 2.0)
        let targetH = max(1.0, bounds.height - inset * 2.0)
        let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        let maxPx = max(64.0, ceil(max(targetW, targetH) * scale))

        let op = BlockOperation()
        op.addExecutionBlock { [weak self, weak op] in
            guard let op = op, !op.isCancelled else { return }
            var decodedCGImage: CGImage?
            autoreleasepool {
                let url = URL(fileURLWithPath: path)
                if FileManager.default.fileExists(atPath: url.path),
                   let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
                    let options: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: maxPx
                    ]
                    decodedCGImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                }
            }
            guard !op.isCancelled else { return }

            DispatchQueue.main.async { [weak self] in
                guard let self = self, gen == self.loadGeneration else { return }
                guard self.window?.isVisible != false, !PhotoWidgetManager.shared.arePhotosHidden else {
                    self.hasDecodedImage = false
                    self.didAttemptDecode = false
                    return
                }
                self.lastDecodedScale = scale
                self.hasDecodedImage = (decodedCGImage != nil)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.imageHostView.layer?.contentsScale = scale
                self.imageHostView.layer?.contents = decodedCGImage
                CATransaction.commit()
                self.placeholderLabel.isHidden = (decodedCGImage != nil)
            }
        }
        pendingDecodeOp = op
        Self.decodeQueue.addOperation(op)
    }

    // MARK: - Mouse Move & Silent Corner Resize

    private func isInResizeZone(_ pt: NSPoint) -> Bool {
        pt.x >= bounds.width - 14.0 && pt.y <= 14.0
    }

    override func mouseDown(with event: NSEvent) {
        guard let w = window else { return }
        let pt = convert(event.locationInWindow, from: nil)
        dragStartScreen = NSEvent.mouseLocation
        initialWindowFrame = w.frame
        didMoveDuringDrag = false
        didResizeDuringDrag = false
        didFreeResizeDuringDrag = false
        isResizing = isInResizeZone(pt)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let w = window else { return }
        let cur = NSEvent.mouseLocation
        let dx = cur.x - dragStartScreen.x
        let dy = cur.y - dragStartScreen.y

        if isResizing {
            let fixedLeft = initialWindowFrame.minX
            let fixedTop = initialWindowFrame.maxY
            let rawW = initialWindowFrame.width + dx
            let rawH = initialWindowFrame.height - dy

            let shiftHeld = event.modifierFlags.contains(.shift)
            if shiftHeld { didFreeResizeDuringDrag = true }
            let freeMode = shiftHeld || item.preset == .free
            let activeRatio: CGFloat? = freeMode ? nil : item.preset.ratio

            let proposedSize: NSSize
            if let ratio = activeRatio, ratio > 0 {
                // Smooth orthogonal projection onto the aspect ratio line y = x / ratio
                let projectedH = (rawW * ratio + rawH) / (ratio * ratio + 1.0)
                let projectedW = projectedH * ratio
                proposedSize = NSSize(width: projectedW, height: projectedH)
            } else {
                proposedSize = NSSize(width: rawW, height: rawH)
            }

            let finalSize = PhotoSizePreset.clampSize(proposedSize, ratio: activeRatio, minSide: 90.0, maxSide: 960.0)
            let newFrame = NSRect(
                x: fixedLeft,
                y: fixedTop - finalSize.height,
                width: finalSize.width,
                height: finalSize.height
            )
            if newFrame != w.frame {
                didResizeDuringDrag = true
                w.setFrame(newFrame, display: true)
            }
            return
        }

        if abs(dx) > 2.0 || abs(dy) > 2.0 {
            didMoveDuringDrag = true
            w.setFrameOrigin(NSPoint(x: initialWindowFrame.origin.x + dx, y: initialWindowFrame.origin.y + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let w = window else { return }

        if isResizing {
            isResizing = false
            let resized = didResizeDuringDrag
            let usedFree = didFreeResizeDuringDrag || event.modifierFlags.contains(.shift)
            didResizeDuringDrag = false
            didFreeResizeDuringDrag = false
            guard resized else { return }
            if usedFree && item.preset != .free {
                item.aspectPreset = PhotoAspectPreset.free.rawValue
            }
            item.frame = w.frame
            PhotoWidgetStore.shared.update(item)
            reloadImage()
            return
        }

        if didMoveDuringDrag {
            didMoveDuringDrag = false
            item.frame = w.frame
            PhotoWidgetStore.shared.update(item)
        }
    }

    // MARK: - Context Menu & Quick Actions

    override func menu(for event: NSEvent) -> NSMenu? {
        buildContextMenu()
    }

    func buildContextMenu() -> NSMenu {
        let menu = NSMenu()

        let addItem = NSMenuItem(title: "Add New Photo Widget...", action: #selector(addNewPhoto), keyEquivalent: "")
        addItem.target = self
        menu.addItem(addItem)

        let changeItem = NSMenuItem(title: "Change Image...", action: #selector(promptChangeImage), keyEquivalent: "")
        changeItem.target = self
        menu.addItem(changeItem)

        let dupItem = NSMenuItem(title: "Duplicate Photo Widget", action: #selector(duplicateSelf), keyEquivalent: "")
        dupItem.target = self
        menu.addItem(dupItem)

        menu.addItem(.separator())

        let aspectMenu = NSMenu()
        for preset in PhotoAspectPreset.allCases {
            let entry = NSMenuItem(title: preset.menuTitle, action: #selector(selectAspectPreset(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = preset.rawValue
            entry.state = (item.preset == preset) ? .on : .off
            aspectMenu.addItem(entry)
        }
        let aspectRoot = NSMenuItem(title: "Aspect Ratio", action: nil, keyEquivalent: "")
        aspectRoot.submenu = aspectMenu
        menu.addItem(aspectRoot)

        let sizeMenu = NSMenu()
        for sizePreset in PhotoSizePreset.allCases {
            let entry = NSMenuItem(title: sizePreset.menuTitle, action: #selector(selectSizePreset(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = sizePreset.rawValue
            sizeMenu.addItem(entry)
        }
        sizeMenu.addItem(.separator())
        let smallerEntry = NSMenuItem(title: "Smaller (-15%)", action: #selector(scaleSmaller), keyEquivalent: "")
        smallerEntry.target = self
        sizeMenu.addItem(smallerEntry)
        let largerEntry = NSMenuItem(title: "Larger (+15%)", action: #selector(scaleLarger), keyEquivalent: "")
        largerEntry.target = self
        sizeMenu.addItem(largerEntry)
        let sizeRoot = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        sizeRoot.submenu = sizeMenu
        menu.addItem(sizeRoot)

        let cropMenu = NSMenu()
        let fillEntry = NSMenuItem(title: "Fill (Crop to Fit)", action: #selector(selectFillMode), keyEquivalent: "")
        fillEntry.target = self
        fillEntry.state = item.isFill ? .on : .off
        cropMenu.addItem(fillEntry)
        let fitEntry = NSMenuItem(title: "Fit (Show Whole Image)", action: #selector(selectFitMode), keyEquivalent: "")
        fitEntry.target = self
        fitEntry.state = item.isFill ? .off : .on
        cropMenu.addItem(fitEntry)
        let cropRoot = NSMenuItem(title: "Crop Mode", action: nil, keyEquivalent: "")
        cropRoot.submenu = cropMenu
        menu.addItem(cropRoot)

        let styleMenu = NSMenu()
        let borderEntry = NSMenuItem(title: "Show Border / Frame", action: #selector(toggleBorder), keyEquivalent: "")
        borderEntry.target = self
        borderEntry.state = item.showBorder ? .on : .off
        styleMenu.addItem(borderEntry)
        styleMenu.addItem(.separator())
        for corner in PhotoCornerStyle.allCases {
            let cornerEntry = NSMenuItem(title: corner.menuTitle, action: #selector(selectCornerStyle(_:)), keyEquivalent: "")
            cornerEntry.target = self
            cornerEntry.representedObject = corner.rawValue
            cornerEntry.state = (item.corner == corner) ? .on : .off
            styleMenu.addItem(cornerEntry)
        }
        let styleRoot = NSMenuItem(title: "Frame & Corners", action: nil, keyEquivalent: "")
        styleRoot.submenu = styleMenu
        menu.addItem(styleRoot)

        menu.addItem(.separator())

        let deleteItem = NSMenuItem(title: "Delete Photo Widget", action: #selector(deleteSelf), keyEquivalent: "")
        deleteItem.target = self
        menu.addItem(deleteItem)

        return menu
    }

    @objc private func addNewPhoto() {
        PhotoWidgetManager.shared.promptAddPhotoWidget()
    }

    @objc private func promptChangeImage() {
        PhotoWidgetManager.shared.promptChangeImage(for: itemID)
    }

    func applyImageURL(_ url: URL) {
        item.imagePath = url.path
        PhotoWidgetStore.shared.update(item)
        reloadImage()
    }

    @objc private func duplicateSelf() {
        PhotoWidgetManager.shared.duplicatePhotoWidget(from: item)
    }

    @objc private func deleteSelf() {
        PhotoWidgetManager.shared.removePhotoWidget(id: itemID)
    }

    @objc private func selectAspectPreset(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let newPreset = PhotoAspectPreset(rawValue: raw) else { return }

        let currentSize = window?.frame.size ?? item.frame.size
        let currentBaseSide = max(120.0, sqrt(currentSize.width * currentSize.height))
        item.aspectPreset = newPreset.rawValue

        if newPreset != .free {
            let newSize = PhotoSizePreset.size(baseSide: currentBaseSide, for: newPreset, currentSize: currentSize)
            applyNewSizePreservingCenter(newSize)
        } else {
            PhotoWidgetStore.shared.update(item)
        }
        applyVisualStyle()
    }

    @objc private func selectSizePreset(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let sizePreset = PhotoSizePreset(rawValue: raw) else { return }
        let currentSize = window?.frame.size ?? item.frame.size
        let newSize = sizePreset.size(for: item.preset, currentSize: currentSize)
        applyNewSizePreservingCenter(newSize)
    }

    @objc private func scaleSmaller() {
        scaleCurrentSize(by: 0.85)
    }

    @objc private func scaleLarger() {
        scaleCurrentSize(by: 1.15)
    }

    private func scaleCurrentSize(by factor: CGFloat) {
        let currentSize = window?.frame.size ?? item.frame.size
        let scaled = NSSize(width: currentSize.width * factor, height: currentSize.height * factor)
        let clamped = PhotoSizePreset.clampSize(scaled, ratio: item.preset.ratio, minSide: 90.0, maxSide: 960.0)
        applyNewSizePreservingCenter(clamped)
    }

    private func applyNewSizePreservingCenter(_ newSize: NSSize) {
        guard let w = window else { return }
        let oldFrame = w.frame
        let rawOrigin = NSPoint(
            x: round(oldFrame.midX - newSize.width / 2.0),
            y: round(oldFrame.midY - newSize.height / 2.0)
        )
        let clampedOrigin = PositionManager.shared.clampToScreens(origin: rawOrigin, size: newSize)
        let newFrame = NSRect(origin: clampedOrigin, size: newSize)
        w.setFrame(newFrame, display: true)
        item.frame = newFrame
        PhotoWidgetStore.shared.update(item)
        reloadImage()
    }

    @objc private func selectFillMode() {
        item.fillMode = "fill"
        PhotoWidgetStore.shared.update(item)
        applyVisualStyle()
    }

    @objc private func selectFitMode() {
        item.fillMode = "fit"
        PhotoWidgetStore.shared.update(item)
        applyVisualStyle()
    }

    @objc private func toggleBorder() {
        item.showBorder.toggle()
        PhotoWidgetStore.shared.update(item)
        applyVisualStyle()
    }

    @objc private func selectCornerStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = PhotoCornerStyle(rawValue: raw) else { return }
        item.cornerStyle = style.rawValue
        PhotoWidgetStore.shared.update(item)
        applyVisualStyle()
    }

    // MARK: - Drag-and-Drop Image Swap

    private func firstDraggedImageURL(from sender: NSDraggingInfo) -> URL? {
        let pb = sender.draggingPasteboard
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = pb.readObjects(forClasses: [NSURL.self], options: options) as? [URL] else {
            return nil
        }
        return urls.first { PhotoWidgetManager.isSupportedImageURL($0) }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard firstDraggedImageURL(from: sender) != nil else { return [] }
        dropHighlightLayer.isHidden = false
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropHighlightLayer.isHidden = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropHighlightLayer.isHidden = true
        guard let url = firstDraggedImageURL(from: sender) else { return false }
        applyImageURL(url)
        return true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        dropHighlightLayer.isHidden = true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        dropHighlightLayer.isHidden = true
    }
}

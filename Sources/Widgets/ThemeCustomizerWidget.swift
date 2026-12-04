import AppKit
import Foundation

// MARK: - Vertical Menu Helpers

private final class FlippedContentView: NSView {
    override var isFlipped: Bool { true }
}

private final class MenuRowView: NSView {
    static let rowHeight: CGFloat = 26.0

    private let titleLabel = NSTextField()
    private let detailLabel = NSTextField()
    private let swatchView = NSView()
    private let deleteBtn = NSButton()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private let hasDelete: Bool
    private let truncationMode: NSLineBreakMode

    var onClick: (() -> Void)?
    var onDelete: (() -> Void)?

    init(
        title: String,
        detail: String? = nil,
        swatchColor: NSColor? = nil,
        hasDelete: Bool = false,
        truncation: NSLineBreakMode = .byTruncatingTail
    ) {
        self.hasDelete = hasDelete
        self.truncationMode = truncation
        super.init(frame: NSRect(x: 0, y: 0, width: ThemeCustomizerView.menuWidth - 16, height: Self.rowHeight))
        wantsLayer = true
        layer?.cornerRadius = 4.0

        titleLabel.stringValue = title
        titleLabel.font = dynamicFont(size: 11.5, weight: .medium)
        titleLabel.textColor = kText
        titleLabel.isEditable = false
        titleLabel.isBordered = false
        titleLabel.backgroundColor = .clear
        titleLabel.cell?.usesSingleLineMode = true
        titleLabel.cell?.lineBreakMode = truncation
        addSubview(titleLabel)

        detailLabel.stringValue = detail ?? ""
        detailLabel.font = dynamicFont(size: 10, weight: .semibold)
        detailLabel.textColor = kDim
        detailLabel.alignment = .right
        detailLabel.isEditable = false
        detailLabel.isBordered = false
        detailLabel.backgroundColor = .clear
        detailLabel.isHidden = (detail == nil)
        detailLabel.tag = 99
        detailLabel.cell?.usesSingleLineMode = true
        addSubview(detailLabel)

        swatchView.wantsLayer = true
        swatchView.layer?.cornerRadius = 5.0
        swatchView.layer?.borderWidth = 1.0
        swatchView.layer?.borderColor = kBorder.withAlphaComponent(0.6).cgColor
        swatchView.layer?.backgroundColor = (swatchColor ?? .clear).cgColor
        swatchView.isHidden = (swatchColor == nil)
        addSubview(swatchView)

        if hasDelete {
            deleteBtn.title = "x"
            deleteBtn.font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
            deleteBtn.isBordered = false
            deleteBtn.wantsLayer = true
            deleteBtn.tag = 99
            deleteBtn.contentTintColor = kDim
            deleteBtn.target = self
            deleteBtn.action = #selector(handleDelete)
            addSubview(deleteBtn)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        onClick = nil
        onDelete = nil
    }

    func update(title: String? = nil, detail: String? = nil, swatchColor: NSColor? = nil) {
        var layoutChanged = false
        if let title = title, titleLabel.stringValue != title {
            titleLabel.stringValue = title
        }
        if let detail = detail {
            if detailLabel.stringValue != detail { detailLabel.stringValue = detail }
            if detailLabel.isHidden {
                detailLabel.isHidden = false
                layoutChanged = true
            }
        }
        if let swatchColor = swatchColor {
            swatchView.layer?.backgroundColor = swatchColor.cgColor
            if swatchView.isHidden {
                swatchView.isHidden = false
                layoutChanged = true
            }
        }
        if layoutChanged {
            needsLayout = true
        }
    }

    func clearHover() {
        guard isHovered else { return }
        isHovered = false
        updateHighlight()
    }

    func applyRowTheme() {
        titleLabel.textColor = kText
        titleLabel.font = dynamicFont(size: 11.5, weight: .medium)
        titleLabel.cell?.usesSingleLineMode = true
        titleLabel.cell?.lineBreakMode = truncationMode
        detailLabel.textColor = kDim
        detailLabel.font = dynamicFont(size: 10, weight: .semibold)
        swatchView.layer?.borderColor = kBorder.withAlphaComponent(0.6).cgColor
        if hasDelete {
            deleteBtn.contentTintColor = kDim
        }
        updateHighlight()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateHighlight()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateHighlight()
    }

    private func updateHighlight() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = isHovered ? kAccent.withAlphaComponent(0.18).cgColor : NSColor.clear.cgColor
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if hasDelete, deleteBtn.frame.contains(pt) {
            super.mouseDown(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if hasDelete, deleteBtn.frame.contains(pt) {
            return
        }
        if bounds.contains(pt) {
            onClick?()
        }
    }

    @objc private func handleDelete() {
        onDelete?()
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        var rightEdge = w - 6.0

        if hasDelete {
            deleteBtn.frame = NSRect(x: rightEdge - 16.0, y: (h - 18.0) / 2.0, width: 16.0, height: 18.0)
            rightEdge -= 20.0
        }

        if !swatchView.isHidden {
            swatchView.frame = NSRect(x: rightEdge - 10.0, y: (h - 10.0) / 2.0, width: 10.0, height: 10.0)
            rightEdge -= 16.0
        }

        if !detailLabel.isHidden {
            let detailW: CGFloat = 58.0
            detailLabel.frame = NSRect(x: rightEdge - detailW, y: (h - 14.0) / 2.0, width: detailW, height: 14.0)
            rightEdge -= (detailW + 6.0)
        }

        titleLabel.frame = NSRect(x: 8.0, y: (h - 16.0) / 2.0, width: max(40.0, rightEdge - 10.0), height: 16.0)
    }
}

// MARK: - 14. VERTICAL MENU CUSTOMIZER & PHOTO MANAGER (Option + E)

class ThemeCustomizerView: BaseWidgetView {
    static let menuWidth: CGFloat = 256.0

    private let headerTitleLabel = NSTextField()
    private let closeBtn = NSButton()
    private let themeSectionLabel = NSTextField()

    private let presetRow = MenuRowView(title: "Preset", detail: ThemeManager.shared.currentPreset.name)
    private let fontRow = MenuRowView(title: "Font...")
    private let textColorRow = MenuRowView(title: "Text Colour...", swatchColor: kText)
    private let bgColorRow = MenuRowView(title: "Widget Colour...", swatchColor: kBg)
    private let bwRow = MenuRowView(title: "Black & White")
    private let resetRow = MenuRowView(title: "Reset Styles")

    private let separatorLine = NSView()
    private let photosSectionLabel = NSTextField()
    private let photosCountLabel = NSTextField()
    private let addPhotoRow = MenuRowView(title: "+ Add Photo...", detail: "Opt+P")
    private let togglePhotosRow = MenuRowView(title: "Hide All Photos")

    private let photosScrollView = NSScrollView()
    private let photosListContainer = FlippedContentView()
    private var photoRows: [MenuRowView] = []
    private var needsPhotoRowsRefresh = true
    private var isDeferredPrepareScheduled = false
    private weak var observedWindow: NSWindow?

    init(frame: NSRect) {
        super.init(frame: frame, widgetKey: "theme_customizer")
        build()
        registerObservers()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        removeWindowObservers()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        removeWindowObservers()
        if newWindow == nil {
            releaseDynamicRowsForHiddenState()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let win = window else {
            releaseDynamicRowsForHiddenState()
            return
        }
        registerWindowObservers(for: win)
        DispatchQueue.main.async { [weak self] in
            self?.syncVisibilityState()
        }
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if window?.isVisible == true && needsPhotoRowsRefresh && !isDeferredPrepareScheduled {
            isDeferredPrepareScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.isDeferredPrepareScheduled = false
                if self.window?.isVisible == true && self.needsPhotoRowsRefresh {
                    self.prepareToShow()
                }
            }
        }
    }

    private func registerObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePhotosChanged),
            name: PhotoWidgetStore.photosChangedNotification,
            object: nil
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
        nc.addObserver(self, selector: #selector(handleWindowStateChange), name: NSWindow.didChangeOcclusionStateNotification, object: win)
        nc.addObserver(self, selector: #selector(handleWindowStateChangeDeferred), name: NSWindow.didResignKeyNotification, object: win)
        nc.addObserver(self, selector: #selector(handleWindowWillClose), name: NSWindow.willCloseNotification, object: win)
    }

    private func removeWindowObservers() {
        guard let win = observedWindow else { return }
        let nc = NotificationCenter.default
        nc.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: win)
        nc.removeObserver(self, name: NSWindow.didResignKeyNotification, object: win)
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
        releaseDynamicRowsForHiddenState()
    }

    private func syncVisibilityState() {
        if window?.isVisible == true {
            if needsPhotoRowsRefresh {
                prepareToShow()
            }
        } else {
            releaseDynamicRowsForHiddenState()
        }
    }

    private func clearHoverOnStaticRows() {
        for row in [presetRow, fontRow, textColorRow, bgColorRow, bwRow, resetRow, addPhotoRow, togglePhotosRow] {
            row.clearHover()
        }
    }

    private func releaseDynamicRowsForHiddenState() {
        clearHoverOnStaticRows()
        if !photoRows.isEmpty {
            photoRows.forEach { $0.removeFromSuperview() }
            photoRows.removeAll()
        }
        photosListContainer.frame = .zero
        needsPhotoRowsRefresh = true
        isDeferredPrepareScheduled = false
    }

    @objc private func handlePhotosChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            guard self.window?.isVisible == true else {
                self.needsPhotoRowsRefresh = true
                return
            }
            self.rebuildPhotoRows(resizeWindow: true)
        }
    }

    private func build() {
        layer?.cornerRadius = max(kRadius, 6.0)
        layer?.borderWidth = max(kBorderWidth, 1.0)
        layer?.borderColor = kBorder.cgColor
        layer?.backgroundColor = kBg.cgColor

        headerTitleLabel.stringValue = "CUSTOMIZE"
        headerTitleLabel.font = dynamicFont(size: 10, weight: .bold)
        headerTitleLabel.textColor = kDim
        headerTitleLabel.tag = 99
        headerTitleLabel.isEditable = false
        headerTitleLabel.isBordered = false
        headerTitleLabel.backgroundColor = .clear
        addSubview(headerTitleLabel)

        closeBtn.title = "x"
        closeBtn.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        closeBtn.isBordered = false
        closeBtn.wantsLayer = true
        closeBtn.tag = 99
        closeBtn.contentTintColor = kDim
        closeBtn.target = self
        closeBtn.action = #selector(closeMenu)
        addSubview(closeBtn)

        themeSectionLabel.stringValue = "THEME"
        themeSectionLabel.font = dynamicFont(size: 9.5, weight: .bold)
        themeSectionLabel.textColor = kDim
        themeSectionLabel.tag = 99
        themeSectionLabel.isEditable = false
        themeSectionLabel.isBordered = false
        themeSectionLabel.backgroundColor = .clear
        addSubview(themeSectionLabel)

        presetRow.onClick = { ThemeManager.shared.cyclePreset() }
        fontRow.onClick = { FontPanelDelegate.shared.openFontPicker() }
        textColorRow.onClick = { ColorPanelDelegate.shared.openColorWheel(for: .text, initialColor: kText) }
        bgColorRow.onClick = { ColorPanelDelegate.shared.openColorWheel(for: .bg, initialColor: kBg) }
        bwRow.onClick = {
            ThemeManager.shared.customTextColor = .white
            ThemeManager.shared.customBgColor = .black
        }
        resetRow.onClick = { ThemeManager.shared.resetCustomStyles() }

        for row in [presetRow, fontRow, textColorRow, bgColorRow, bwRow, resetRow] {
            addSubview(row)
        }

        separatorLine.wantsLayer = true
        separatorLine.layer?.backgroundColor = kBorder.withAlphaComponent(0.22).cgColor
        addSubview(separatorLine)

        photosSectionLabel.stringValue = "PHOTOS"
        photosSectionLabel.font = dynamicFont(size: 9.5, weight: .bold)
        photosSectionLabel.textColor = kDim
        photosSectionLabel.tag = 99
        photosSectionLabel.isEditable = false
        photosSectionLabel.isBordered = false
        photosSectionLabel.backgroundColor = .clear
        addSubview(photosSectionLabel)

        photosCountLabel.stringValue = "0"
        photosCountLabel.font = dynamicFont(size: 9.5, weight: .bold)
        photosCountLabel.textColor = kDim
        photosCountLabel.alignment = .right
        photosCountLabel.tag = 99
        photosCountLabel.isEditable = false
        photosCountLabel.isBordered = false
        photosCountLabel.backgroundColor = .clear
        addSubview(photosCountLabel)

        addPhotoRow.onClick = { [weak self] in
            self?.window?.orderOut(nil)
            self?.releaseDynamicRowsForHiddenState()
            PhotoWidgetManager.shared.promptAddPhotoWidget()
        }
        addSubview(addPhotoRow)

        togglePhotosRow.onClick = {
            _ = PhotoWidgetManager.shared.toggleAll()
        }
        addSubview(togglePhotosRow)

        photosScrollView.drawsBackground = false
        photosScrollView.borderType = .noBorder
        photosScrollView.scrollerStyle = .overlay
        photosScrollView.hasHorizontalScroller = false
        photosScrollView.autohidesScrollers = true
        photosScrollView.documentView = photosListContainer
        addSubview(photosScrollView)
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            closeMenu()
        } else {
            super.keyDown(with: event)
        }
    }

    @objc private func closeMenu() {
        window?.orderOut(nil)
        releaseDynamicRowsForHiddenState()
    }

    func prepareToShow() {
        isDeferredPrepareScheduled = false
        clearHoverOnStaticRows()
        refreshThemeRows()
        rebuildPhotoRows(resizeWindow: false)
        needsPhotoRowsRefresh = false
        resizeWindowToFitContent()
    }

    func preferredHeight() -> CGFloat {
        let count = PhotoWidgetStore.shared.items.count
        let topPad: CGFloat = 8
        let headerH: CGFloat = 24
        let sectionLabelH: CGFloat = 18
        let themeRowsH: CGFloat = 6.0 * MenuRowView.rowHeight
        let separatorBlockH: CGFloat = 11.0
        let addRowH: CGFloat = MenuRowView.rowHeight
        let toggleRowH: CGFloat = count > 0 ? MenuRowView.rowHeight : 0.0
        let visiblePhotoRows = min(count, 6)
        let photoScrollH: CGFloat = CGFloat(visiblePhotoRows) * MenuRowView.rowHeight + (visiblePhotoRows > 0 ? 4.0 : 0.0)
        let bottomPad: CGFloat = 8.0

        return topPad + headerH + sectionLabelH + themeRowsH + separatorBlockH + sectionLabelH + addRowH + toggleRowH + photoScrollH + bottomPad
    }

    private func resizeWindowToFitContent() {
        guard let win = window else { return }
        let targetSize = NSSize(width: Self.menuWidth, height: preferredHeight())
        let oldFrame = win.frame
        let rawOrigin = NSPoint(x: oldFrame.origin.x, y: oldFrame.maxY - targetSize.height)
        let clampedOrigin = PositionManager.shared.clampToScreens(origin: rawOrigin, size: targetSize)
        win.setFrame(NSRect(origin: clampedOrigin, size: targetSize), display: true)
        needsLayout = true
    }

    private func rebuildPhotoRows(resizeWindow: Bool) {
        photoRows.forEach { $0.removeFromSuperview() }
        photoRows.removeAll()

        let items = PhotoWidgetStore.shared.items
        photosCountLabel.stringValue = "\(items.count)"

        let hasPhotos = !items.isEmpty
        togglePhotosRow.isHidden = !hasPhotos
        photosScrollView.isHidden = !hasPhotos
        if hasPhotos {
            togglePhotosRow.update(title: PhotoWidgetManager.shared.arePhotosHidden ? "Show All Photos" : "Hide All Photos")
        }

        let rowW = Self.menuWidth - 16.0
        for (idx, item) in items.enumerated() {
            let fileName = URL(fileURLWithPath: item.imagePath).lastPathComponent
            let row = MenuRowView(
                title: fileName.isEmpty ? "Photo \(idx + 1)" : fileName,
                detail: "\(item.preset.badgeTitle) >",
                hasDelete: true,
                truncation: .byTruncatingMiddle
            )
            row.frame = NSRect(x: 0, y: CGFloat(idx) * MenuRowView.rowHeight, width: rowW, height: MenuRowView.rowHeight)
            let photoID = item.id
            row.onClick = { [weak row] in
                guard let row = row, let menu = PhotoWidgetManager.shared.menu(for: photoID) else { return }
                menu.popUp(positioning: nil, at: NSPoint(x: row.bounds.width + 6.0, y: row.bounds.height), in: row)
            }
            row.onDelete = {
                PhotoWidgetManager.shared.removePhotoWidget(id: photoID)
            }
            photosListContainer.addSubview(row)
            photoRows.append(row)
        }

        photosListContainer.frame = NSRect(x: 0, y: 0, width: rowW, height: CGFloat(items.count) * MenuRowView.rowHeight)
        photosScrollView.hasVerticalScroller = items.count > 6
        if items.count <= 6 {
            photosListContainer.scroll(.zero)
        }
        needsPhotoRowsRefresh = false
        needsLayout = true

        if resizeWindow {
            resizeWindowToFitContent()
        }
    }

    private func refreshThemeRows() {
        presetRow.update(detail: ThemeManager.shared.currentPreset.name)
        textColorRow.update(swatchColor: kText)
        bgColorRow.update(swatchColor: kBg)
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let sidePad: CGFloat = 8.0
        let contentW = w - sidePad * 2.0

        var cursorY = h - 8.0

        // Header
        cursorY -= 24.0
        headerTitleLabel.frame = NSRect(x: sidePad + 6.0, y: cursorY + 4.0, width: contentW - 28.0, height: 14.0)
        closeBtn.frame = NSRect(x: w - sidePad - 20.0, y: cursorY + 2.0, width: 18.0, height: 18.0)

        // Theme Section
        cursorY -= 18.0
        themeSectionLabel.frame = NSRect(x: sidePad + 6.0, y: cursorY + 2.0, width: contentW - 12.0, height: 13.0)

        for row in [presetRow, fontRow, textColorRow, bgColorRow, bwRow, resetRow] {
            cursorY -= MenuRowView.rowHeight
            row.frame = NSRect(x: sidePad, y: cursorY, width: contentW, height: MenuRowView.rowHeight)
        }

        // Separator
        cursorY -= 6.0
        separatorLine.frame = NSRect(x: sidePad + 4.0, y: cursorY, width: contentW - 8.0, height: 1.0)
        cursorY -= 5.0

        // Photos Section
        cursorY -= 18.0
        photosSectionLabel.frame = NSRect(x: sidePad + 6.0, y: cursorY + 2.0, width: contentW - 44.0, height: 13.0)
        photosCountLabel.frame = NSRect(x: w - sidePad - 36.0, y: cursorY + 2.0, width: 30.0, height: 13.0)

        cursorY -= MenuRowView.rowHeight
        addPhotoRow.frame = NSRect(x: sidePad, y: cursorY, width: contentW, height: MenuRowView.rowHeight)

        if !togglePhotosRow.isHidden {
            cursorY -= MenuRowView.rowHeight
            togglePhotosRow.frame = NSRect(x: sidePad, y: cursorY, width: contentW, height: MenuRowView.rowHeight)
        }

        if !photosScrollView.isHidden {
            let visibleCount = min(photoRows.count, 6)
            let scrollH = CGFloat(visibleCount) * MenuRowView.rowHeight
            cursorY -= (scrollH + 4.0)
            photosScrollView.frame = NSRect(x: sidePad, y: cursorY, width: contentW, height: scrollH)
        }
    }

    override func applyTheme(preset: ThemePreset) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = max(preset.cornerRadius, 6.0)
        layer?.backgroundColor = kBg.cgColor
        layer?.borderColor = kBorder.cgColor
        layer?.borderWidth = max(preset.borderWidth, 1.0)
        separatorLine.layer?.backgroundColor = kBorder.withAlphaComponent(0.22).cgColor
        CATransaction.commit()

        updateThemeRecursively(preset: preset)
        closeBtn.contentTintColor = kDim
        refreshThemeRows()

        for row in [presetRow, fontRow, textColorRow, bgColorRow, bwRow, resetRow, addPhotoRow, togglePhotosRow] {
            row.applyRowTheme()
        }
        for row in photoRows {
            row.applyRowTheme()
        }
    }
}

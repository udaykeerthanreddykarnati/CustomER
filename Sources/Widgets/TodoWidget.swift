import AppKit
import CoreImage
import Foundation

// MARK: - 1. REMINDERS WIDGET (tututodo)
struct Reminder: Codable, Equatable {
    var id: UUID
    var title: String
    var isCompleted: Bool
    var isStarred: Bool
    var createdAt: Date
    var updatedAt: Double
    var isDeleted: Bool

    init(title: String, isStarred: Bool = false) {
        self.id = UUID()
        self.title = title
        self.isCompleted = false
        self.isStarred = isStarred
        self.createdAt = Date()
        self.updatedAt = Date().timeIntervalSince1970
        self.isDeleted = false
    }

    enum CodingKeys: String, CodingKey {
        case id, title, isCompleted, isStarred, createdAt, updatedAt, isDeleted
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        isCompleted = try container.decode(Bool.self, forKey: .isCompleted)
        isStarred = try container.decodeIfPresent(Bool.self, forKey: .isStarred) ?? false
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try container.decodeIfPresent(Double.self, forKey: .updatedAt) ?? createdAt.timeIntervalSince1970
        isDeleted = try container.decodeIfPresent(Bool.self, forKey: .isDeleted) ?? false
    }

    func contentMatches(_ other: Reminder) -> Bool {
        title == other.title && isCompleted == other.isCompleted && isStarred == other.isStarred
    }
}

final class ReminderStore {
    static let shared = ReminderStore()
    private let url = AppPaths.file("reminders.json")
    private(set) var allRecords: [Reminder] = []

    var items: [Reminder] {
        allRecords.filter { !$0.isDeleted }
    }

    private init() { load() }

    func load() {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([Reminder].self, from: data) else { return }
        allRecords = decoded
        pruneOldTombstones()
    }

    func save(pushCloud: Bool = true) {
        pruneOldTombstones()
        if let data = try? JSONEncoder().encode(allRecords) {
            AppPaths.writeAtomically(data, to: url)
        }
        if pushCloud {
            TutuSyncServer.shared.markLocalChangeAndSync()
        }
    }

    var latestUpdatedAt: Double {
        allRecords.map(\.updatedAt).max() ?? 0
    }

    /// Per-task conflict-safe merge using `updatedAt` timestamps and soft-delete tombstones.
    func mergeFromRemote(_ remoteItems: [Reminder]) {
        var byID: [UUID: Reminder] = Dictionary(
            allRecords.map { ($0.id, $0) },
            uniquingKeysWith: { a, b in a.updatedAt >= b.updatedAt ? a : b }
        )
        for remote in remoteItems {
            if let local = byID[remote.id] {
                if remote.updatedAt > local.updatedAt {
                    byID[remote.id] = remote
                }
            } else if !remote.isDeleted {
                byID[remote.id] = remote
            }
        }
        allRecords = Array(byID.values).sorted { $0.createdAt < $1.createdAt }
        save(pushCloud: false)
    }

    /// Authoritative sync for legacy mobile clients (e.g. tututodo v1.0.1 APK) that omit deleted
    /// tasks from the array instead of sending `isDeleted` tombstones or per-task `updatedAt`.
    func replaceFromLegacyRemote(_ remoteItems: [Reminder]) {
        let localByID = Dictionary(
            items.map { ($0.id, $0) },
            uniquingKeysWith: { a, b in a.updatedAt >= b.updatedAt ? a : b }
        )
        let now = Date().timeIntervalSince1970
        var updated: [Reminder] = []
        updated.reserveCapacity(remoteItems.count)
        for var remote in remoteItems {
            remote.isDeleted = false
            if let existing = localByID[remote.id], existing.contentMatches(remote) {
                remote.updatedAt = existing.updatedAt
            } else {
                remote.updatedAt = now
            }
            updated.append(remote)
        }
        allRecords = updated.sorted { $0.createdAt < $1.createdAt }
        save(pushCloud: false)
    }

    /// Conflict-safe 3-way merge between last confirmed synced `baseline`, current active `items`
    /// (`local`), and an authoritative snapshot `remote` from a legacy mobile client.
    func threeWayMerge(baseline: [Reminder], remote: [Reminder], remoteUpdatedAt: Double) {
        let baseByID = Dictionary(
            baseline.filter { !$0.isDeleted }.map { ($0.id, $0) },
            uniquingKeysWith: { a, b in a.updatedAt >= b.updatedAt ? a : b }
        )
        let localByID = Dictionary(
            items.map { ($0.id, $0) },
            uniquingKeysWith: { a, b in a.updatedAt >= b.updatedAt ? a : b }
        )
        let remoteByID = Dictionary(
            remote.filter { !$0.isDeleted }.map { ($0.id, $0) },
            uniquingKeysWith: { a, b in a.updatedAt >= b.updatedAt ? a : b }
        )
        let allIDs = Set(baseByID.keys).union(localByID.keys).union(remoteByID.keys)
        var merged: [Reminder] = []
        merged.reserveCapacity(allIDs.count)

        for id in allIDs {
            let b = baseByID[id]
            let l = localByID[id]
            let r = remoteByID[id]

            switch (b, l, r) {
            case (nil, let local?, nil):
                merged.append(local)
            case (nil, nil, let rem?):
                merged.append(rem)
            case (nil, let local?, let rem?):
                merged.append(local.updatedAt >= remoteUpdatedAt ? local : rem)
            case (let base?, nil, let rem?):
                if !rem.contentMatches(base) {
                    merged.append(rem)
                }
            case (let base?, let local?, nil):
                if !local.contentMatches(base) {
                    merged.append(local)
                }
            case (let base?, let local?, let rem?):
                let localChanged = !local.contentMatches(base)
                let remoteChanged = !rem.contentMatches(base)
                if localChanged && !remoteChanged {
                    merged.append(local)
                } else if remoteChanged && !localChanged {
                    merged.append(rem)
                } else if !localChanged && !remoteChanged {
                    merged.append(local)
                } else {
                    merged.append(remoteUpdatedAt > local.updatedAt ? rem : local)
                }
            default:
                break
            }
        }

        allRecords = merged.sorted { $0.createdAt < $1.createdAt }
        save(pushCloud: false)
    }

    private func pruneOldTombstones() {
        let cutoff = Date().timeIntervalSince1970 - (7 * 24 * 3600)
        allRecords.removeAll { $0.isDeleted && $0.updatedAt < cutoff }
    }

    func add(_ r: Reminder) {
        allRecords.append(r)
        save()
    }

    func toggle(id: UUID) {
        if let i = allRecords.firstIndex(where: { $0.id == id }) {
            allRecords[i].isCompleted.toggle()
            allRecords[i].updatedAt = Date().timeIntervalSince1970
            save()
        }
    }

    func toggleStar(id: UUID) {
        if let i = allRecords.firstIndex(where: { $0.id == id }) {
            allRecords[i].isStarred.toggle()
            allRecords[i].updatedAt = Date().timeIntervalSince1970
            save()
        }
    }

    func delete(id: UUID) {
        if let i = allRecords.firstIndex(where: { $0.id == id }) {
            allRecords[i].isDeleted = true
            allRecords[i].updatedAt = Date().timeIntervalSince1970
            save()
        }
    }

    func clearCompleted() {
        let now = Date().timeIntervalSince1970
        var changed = false
        for i in allRecords.indices where allRecords[i].isCompleted && !allRecords[i].isDeleted {
            allRecords[i].isDeleted = true
            allRecords[i].updatedAt = now
            changed = true
        }
        if changed { save() }
    }

    func updateTitle(id: UUID, title: String) {
        if let i = allRecords.firstIndex(where: { $0.id == id }) {
            allRecords[i].title = title
            allRecords[i].updatedAt = Date().timeIntervalSince1970
            save()
        }
    }
}

class ReminderRowView: NSView {
    private static let starAmber = NSColor(hex: "#F59E0B") ?? .systemOrange
    private static let starAmberBorder = NSColor(hex: "#D97706") ?? .systemOrange

    var reminder: Reminder {
        didSet {
            if reminder != oldValue { updateUI() }
        }
    }
    var onToggle:     ((UUID) -> Void)?
    var onStarToggle: ((UUID) -> Void)?
    var onDelete:     ((UUID) -> Void)?
    var onEdit:       ((UUID, String) -> Void)?

    private let check   = NSButton()
    private let label   = NSTextField()
    private let starBtn = NSButton()
    private let del     = NSButton()

    init(_ reminder: Reminder) {
        self.reminder = reminder
        super.init(frame: .zero)
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        wantsLayer = true
        layer?.cornerRadius = kRadius / 2
        layer?.backgroundColor = kSurface.cgColor
        layer?.borderWidth = 0.0

        check.isBordered = false; check.bezelStyle = .regularSquare; check.setButtonType(.momentaryChange)
        check.wantsLayer = true; check.layer?.cornerRadius = 4; check.layer?.borderWidth = kBorderWidth; check.layer?.borderColor = kBorder.cgColor
        check.target = self; check.action = #selector(toggleTapped); addSubview(check)

        label.isBordered = false; label.drawsBackground = false; label.backgroundColor = .clear; label.isEditable = false
        label.lineBreakMode = .byTruncatingTail
        let dclick = NSClickGestureRecognizer(target: self, action: #selector(editTapped))
        dclick.numberOfClicksRequired = 2
        label.addGestureRecognizer(dclick)
        addSubview(label)

        starBtn.isBordered = false; starBtn.wantsLayer = true; starBtn.layer?.cornerRadius = 5
        starBtn.layer?.borderWidth = kBorderWidth; starBtn.layer?.borderColor = kBorder.cgColor
        starBtn.target = self; starBtn.action = #selector(starTapped)
        addSubview(starBtn)

        del.title = "✕"; del.font = dynamicFont(size: 10); del.isBordered = false
        del.contentTintColor = kDim; del.target = self; del.action = #selector(deleteTapped); del.alphaValue = 0
        addSubview(del)

        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)

        updateUI()
    }

    func updateUI() {
        layer?.cornerRadius = kRadius / 2
        layer?.backgroundColor = kSurface.cgColor
        check.layer?.borderWidth = kBorderWidth
        check.layer?.borderColor = kBorder.cgColor
        check.layer?.backgroundColor = reminder.isCompleted ? kBorder.cgColor : NSColor.clear.cgColor
        starBtn.layer?.borderWidth = kBorderWidth
        del.font = dynamicFont(size: 10)
        del.contentTintColor = kDim

        if reminder.isCompleted {
            check.attributedTitle = NSAttributedString(string: "✓", attributes: [.font: dynamicFont(size: 10, weight: .bold), .foregroundColor: NSColor.white])
        } else {
            check.title = ""
        }

        if reminder.isCompleted {
            let s = NSMutableAttributedString(string: reminder.title, attributes: [
                .font: dynamicFont(size: 13, weight: .medium),
                .foregroundColor: kDim,
                .strikethroughStyle: NSUnderlineStyle.single.rawValue
            ])
            label.attributedStringValue = s
            layer?.borderWidth = 0.0
            layer?.borderColor = NSColor.clear.cgColor
            starBtn.layer?.backgroundColor = NSColor.clear.cgColor
            starBtn.layer?.borderColor = kBorder.withAlphaComponent(0.3).cgColor
            starBtn.attributedTitle = NSAttributedString(string: "★", attributes: [.font: dynamicFont(size: 12, weight: .bold), .foregroundColor: kDim.withAlphaComponent(0.4)])
            starBtn.alphaValue = 0.4
        } else if reminder.isStarred {
            let starAmber = Self.starAmber
            label.stringValue = reminder.title
            label.textColor = starAmber
            label.font = dynamicFont(size: 13, weight: .bold)
            layer?.borderWidth = kBorderWidth + 0.5
            layer?.borderColor = starAmber.withAlphaComponent(0.6).cgColor
            starBtn.layer?.backgroundColor = starAmber.cgColor
            starBtn.layer?.borderColor = Self.starAmberBorder.cgColor
            starBtn.attributedTitle = NSAttributedString(string: "★", attributes: [.font: dynamicFont(size: 13, weight: .bold), .foregroundColor: NSColor.white])
            starBtn.alphaValue = 1.0
        } else {
            label.stringValue = reminder.title
            label.textColor = kText
            label.font = dynamicFont(size: 13, weight: .medium)
            layer?.borderWidth = 0.0
            layer?.borderColor = NSColor.clear.cgColor
            starBtn.layer?.backgroundColor = NSColor.clear.cgColor
            starBtn.layer?.borderColor = kBorder.cgColor
            starBtn.attributedTitle = NSAttributedString(string: "★", attributes: [.font: dynamicFont(size: 12, weight: .bold), .foregroundColor: kDim.withAlphaComponent(0.6)])
            starBtn.alphaValue = 0.6
        }
    }

    override func layout() {
        super.layout()
        let h = bounds.height, w = bounds.width
        check.frame   = NSRect(x: 10, y: (h - 18) / 2, width: 18, height: 18)
        starBtn.frame = NSRect(x: max(0, w - 52), y: (h - 24) / 2, width: 24, height: 24)
        del.frame     = NSRect(x: max(0, w - 24), y: (h - 18) / 2, width: 18, height: 18)
        label.frame   = NSRect(x: 34, y: (h - 18) / 2, width: max(0, w - 90), height: 18)
    }

    override func mouseEntered(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.10
            del.animator().alphaValue = 0.9
            if !reminder.isStarred && !reminder.isCompleted {
                starBtn.animator().alphaValue = 0.9
            }
            if !reminder.isStarred {
                layer?.borderWidth = kBorderWidth
                layer?.borderColor = kBorder.cgColor
            }
            layer?.backgroundColor = kSurface.withAlphaComponent(0.85).cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.10
            del.animator().alphaValue = 0
            if !reminder.isStarred && !reminder.isCompleted {
                starBtn.animator().alphaValue = 0.6
            }
            if !reminder.isStarred {
                layer?.borderWidth = 0.0
                layer?.borderColor = NSColor.clear.cgColor
            }
            layer?.backgroundColor = kSurface.cgColor
        }
    }

    @objc func toggleTapped() { onToggle?(reminder.id) }
    @objc func starTapped()   { onStarToggle?(reminder.id) }
    @objc func deleteTapped() { onDelete?(reminder.id) }
    @objc func editTapped() {
        guard let window = self.window else { return }
        let alert = NSAlert()
        alert.messageText = "Edit todo"
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        tf.stringValue = reminder.title
        alert.accessoryView = tf
        alert.window.initialFirstResponder = tf
        alert.beginSheetModal(for: window) { [weak self] r in
            guard let self = self else { return }
            if r == .alertFirstButtonReturn {
                let t = tf.stringValue.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { self.onEdit?(self.reminder.id, t) }
            }
        }
        DispatchQueue.main.async { alert.window.makeFirstResponder(tf) }
    }
}

class AddPanel: NSView, NSTextFieldDelegate {
    var onAdd:    ((Reminder) -> Void)?
    var onCancel: (() -> Void)?

    private let titleField = NSTextField()
    private let addBtn     = NSButton()
    private let cancelBtn  = NSButton()

    override init(frame: NSRect) { super.init(frame: frame); build() }
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        wantsLayer = true
        titleField.drawsBackground = true
        titleField.focusRingType = .none
        titleField.isBordered = true
        titleField.bezelStyle = .squareBezel
        titleField.wantsLayer = true
        titleField.delegate = self
        addSubview(titleField)

        addBtn.target = self; addBtn.action = #selector(addTapped); addBtn.keyEquivalent = "\r"; addSubview(addBtn)
        cancelBtn.target = self; cancelBtn.action = #selector(cancelTapped); cancelBtn.keyEquivalent = "\u{1b}"; addSubview(cancelBtn)

        refreshTheme()
    }

    func refreshTheme() {
        layer?.cornerRadius = kRadius
        layer?.backgroundColor = kBg.cgColor
        layer?.borderWidth = kBorderWidth
        layer?.borderColor = kBorder.cgColor

        titleField.backgroundColor = kSurface
        titleField.textColor = kText
        titleField.font = dynamicFont(size: 14, weight: .bold)
        titleField.layer?.cornerRadius = kRadius / 2
        titleField.layer?.borderWidth = kBorderWidth
        titleField.layer?.borderColor = kBorder.cgColor

        let pAttrs: [NSAttributedString.Key: Any] = [.foregroundColor: kDim, .font: dynamicFont(size: 13, weight: .medium)]
        titleField.placeholderAttributedString = NSAttributedString(string: "What to do? (Enter to add, Esc to cancel)", attributes: pAttrs)

        styleBtn(addBtn, primary: true, title: "Add")
        styleBtn(cancelBtn, primary: false, title: "Cancel")
    }

    private func styleBtn(_ b: NSButton, primary: Bool, title: String) {
        b.title = title; b.isBordered = false; b.wantsLayer = true; b.layer?.cornerRadius = kRadius / 2
        b.layer?.borderWidth = kBorderWidth; b.layer?.borderColor = kBorder.cgColor; b.font = dynamicFont(size: 12, weight: .bold)
        b.layer?.backgroundColor = primary ? kAddBg.cgColor : kSurface.cgColor
        b.contentTintColor = primary ? (ThemeManager.shared.currentPreset == .glass || ThemeManager.shared.currentPreset == .childish ? .white : kSurface) : kText
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let btnW = max(0, (w - 36) / 2)
        titleField.frame = NSRect(x: 14, y: h - 54, width: max(0, w - 28), height: 34)
        cancelBtn.frame  = NSRect(x: 14, y: 14, width: btnW, height: 32)
        addBtn.frame     = NSRect(x: 22 + btnW, y: 14, width: btnW, height: 32)
    }

    func focusField() {
        titleField.layer?.borderColor = kBorder.cgColor
        titleField.layer?.borderWidth = kBorderWidth
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isHidden else { return }
            self.window?.makeKey()
            self.window?.makeFirstResponder(self.titleField)
        }
    }

    func clear() { titleField.stringValue = "" }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            addTapped()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelTapped()
            return true
        }
        return false
    }

    @objc func addTapped() {
        let t = titleField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else {
            titleField.layer?.borderColor = NSColor.red.cgColor
            titleField.layer?.borderWidth = 2
            return
        }
        onAdd?(Reminder(title: t))
    }

    @objc func cancelTapped() { onCancel?() }
}

class PhoneQRPanel: NSView {
    var onClose: (() -> Void)?

    private let titleLabel = NSTextField()
    private let qrView     = NSImageView()
    private let urlLabel   = NSTextField()
    private let copyBtn    = NSButton()
    private let closeBtn   = NSButton()
    private var currentUrl = "http://127.0.0.1:4321/"
    private var copyResetWorkItem: DispatchWorkItem?

    override init(frame: NSRect) { super.init(frame: frame); build() }
    required init?(coder: NSCoder) { fatalError() }

    deinit { copyResetWorkItem?.cancel() }

    private func build() {
        wantsLayer = true
        titleLabel.stringValue = "MOBILE LIVE SYNC"
        titleLabel.alignment = .center
        titleLabel.isEditable = false; titleLabel.isBordered = false; titleLabel.drawsBackground = false; titleLabel.backgroundColor = .clear
        addSubview(titleLabel)

        qrView.wantsLayer = true
        qrView.layer?.backgroundColor = NSColor.white.cgColor
        qrView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(qrView)

        urlLabel.alignment = .center
        urlLabel.isEditable = false; urlLabel.isBordered = false; urlLabel.drawsBackground = false; urlLabel.backgroundColor = .clear
        addSubview(urlLabel)

        copyBtn.target = self; copyBtn.action = #selector(copyTapped); addSubview(copyBtn)
        closeBtn.target = self; closeBtn.action = #selector(closeTapped); addSubview(closeBtn)

        refreshTheme()
    }

    func styleBtn(_ b: NSButton, primary: Bool, title: String) {
        b.title = title; b.isBordered = false; b.wantsLayer = true
        b.layer?.cornerRadius = kRadius / 2
        b.layer?.borderWidth = kBorderWidth
        b.layer?.borderColor = kBorder.cgColor
        b.font = dynamicFont(size: 11, weight: .bold)
        b.layer?.backgroundColor = primary ? kAddBg.cgColor : kSurface.cgColor
        b.contentTintColor = primary ? (ThemeManager.shared.currentPreset == .glass || ThemeManager.shared.currentPreset == .childish ? .white : kSurface) : kText
    }

    func refreshTheme() {
        layer?.cornerRadius = kRadius
        layer?.backgroundColor = kBg.cgColor
        layer?.borderWidth = kBorderWidth + 1
        layer?.borderColor = kBorder.cgColor
        qrView.layer?.borderWidth = kBorderWidth
        qrView.layer?.borderColor = kBorder.cgColor

        titleLabel.textColor = kText
        titleLabel.font = dynamicFont(size: 11, weight: .bold)
        urlLabel.textColor = kDim
        urlLabel.font = dynamicFont(size: 9, weight: .bold)
        styleBtn(copyBtn, primary: false, title: "Copy URL")
        styleBtn(closeBtn, primary: true, title: "Done")
    }

    func refreshQR() {
        refreshTheme()
        currentUrl = TutuSyncServer.shared.pairingURL()
        let ip = TutuSyncServer.shared.getLanIP()
        urlLabel.stringValue = "http://\(ip):4321 (Token Protected)"

        autoreleasepool {
            if let data = currentUrl.data(using: .utf8),
               let filter = CIFilter(name: "CIQRCodeGenerator") {
                filter.setValue(data, forKey: "inputMessage")
                filter.setValue("M", forKey: "inputCorrectionLevel")
                if let output = filter.outputImage {
                    let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
                    let rep = NSCIImageRep(ciImage: scaled)
                    let img = NSImage(size: rep.size)
                    img.addRepresentation(rep)
                    qrView.image = img
                }
            }
        }
    }

    func clearQRImage() {
        copyResetWorkItem?.cancel()
        copyResetWorkItem = nil
        qrView.image = nil
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let btnW = max(0, (w - 32) / 2)
        titleLabel.frame = NSRect(x: 10, y: h - 26, width: max(0, w - 20), height: 18)
        let qrSize: CGFloat = 148
        qrView.frame     = NSRect(x: (w - qrSize) / 2, y: h - 32 - qrSize, width: qrSize, height: qrSize)
        urlLabel.frame   = NSRect(x: 8, y: 46, width: max(0, w - 16), height: 16)
        copyBtn.frame    = NSRect(x: 12, y: 12, width: btnW, height: 28)
        closeBtn.frame   = NSRect(x: 20 + btnW, y: 12, width: btnW, height: 28)
    }

    @objc private func copyTapped() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(currentUrl, forType: .string)
        copyBtn.title = "Copied!"
        copyResetWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.copyBtn.title = "Copy URL"
        }
        copyResetWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }

    @objc private func closeTapped() { onClose?() }
}

class TodoView: BaseWidgetView {
    private var rows: [UUID: ReminderRowView] = [:]
    private var displayedIDs: [UUID] = []
    private var filterIdx = 0
    private var panelShown = false
    private var qrShown = false
    private var needsReloadWhenVisible = true
    private var needsThemeRefreshWhenVisible = false

    private let scroll       = NSScrollView()
    private let list         = NSView()
    private let panel        = AddPanel()
    private let qrPanel      = PhoneQRPanel()
    private let header       = NSTextField()
    private let badge        = NSTextField()
    private let addBtn       = NSButton()
    private let clearBtn     = NSButton()
    private let syncBtn      = NSButton()
    private let activeTabBtn = NSButton()
    private let doneTabBtn   = NSButton()

    init(frame: NSRect) {
        super.init(frame: frame, widgetKey: "reminders")
        build()
        NotificationCenter.default.addObserver(self, selector: #selector(onInMemoryTodoSync), name: NSNotification.Name("com.user.tututodo.reload"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(onExternalTodoSync), name: NSNotification.Name("com.user.tututodo.reload"), object: nil)
        TutuSyncServer.shared.start()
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
        if (needsReloadWhenVisible || needsThemeRefreshWhenVisible) && window?.isVisible == true {
            DispatchQueue.main.async { [weak self] in
                self?.syncVisibilityState()
            }
        }
    }

    @objc private func onWindowOcclusionChanged() {
        syncVisibilityState()
    }

    private func syncVisibilityState() {
        guard let win = self.window else { return }
        if win.isVisible {
            if needsReloadWhenVisible || needsThemeRefreshWhenVisible {
                reload(forceTheme: needsThemeRefreshWhenVisible)
            }
        } else {
            if panelShown {
                panelShown = false
                window?.makeFirstResponder(nil)
                panel.alphaValue = 0
                panel.isHidden = true
            }
            if qrShown {
                qrShown = false
                qrPanel.alphaValue = 0
                qrPanel.isHidden = true
                qrPanel.clearQRImage()
            }
        }
    }

    private func build() {
        let headerCell = CenteredTextFieldCell(textCell: "tututodo")
        headerCell.alignment = .left; headerCell.font = dynamicFont(size: 17, weight: .bold); headerCell.textColor = kText
        header.cell = headerCell; header.stringValue = "tututodo"
        header.isEditable = false; header.isBordered = false; header.drawsBackground = false; header.backgroundColor = .clear
        addSubview(header)

        let badgeCell = CenteredTextFieldCell(textCell: "")
        badgeCell.alignment = .center; badgeCell.font = dynamicFont(size: 10, weight: .bold); badgeCell.textColor = kText
        badge.cell = badgeCell
        badge.isEditable = false; badge.isBordered = false; badge.drawsBackground = false; badge.backgroundColor = .clear; badge.wantsLayer = true
        badge.layer?.cornerRadius = kRadius / 2; badge.layer?.borderWidth = kBorderWidth; badge.layer?.borderColor = kBorder.cgColor
        badge.layer?.backgroundColor = kSurface.cgColor
        addSubview(badge)

        activeTabBtn.target = self; activeTabBtn.action = #selector(activeTabTapped); addSubview(activeTabBtn)
        doneTabBtn.target   = self; doneTabBtn.action   = #selector(doneTabTapped); addSubview(doneTabBtn)
        updateTabStyles()

        addBtn.title = "+ Add"; addBtn.font = dynamicFont(size: 12, weight: .bold); addBtn.isBordered = false
        addBtn.wantsLayer = true; addBtn.layer?.cornerRadius = kRadius / 2; addBtn.layer?.borderWidth = kBorderWidth; addBtn.layer?.borderColor = kBorder.cgColor
        addBtn.layer?.backgroundColor = kAddBg.cgColor; addBtn.tag = 100
        addBtn.contentTintColor = (ThemeManager.shared.currentPreset == .glass || ThemeManager.shared.currentPreset == .childish) ? .white : kSurface
        addBtn.target = self; addBtn.action = #selector(showPanel); addSubview(addBtn)

        clearBtn.title = "Clear Done"; clearBtn.font = dynamicFont(size: 11, weight: .medium)
        clearBtn.isBordered = false; clearBtn.contentTintColor = kText; clearBtn.target = self; clearBtn.action = #selector(clearDone); addSubview(clearBtn)

        syncBtn.title = "Sync"; syncBtn.font = dynamicFont(size: 10, weight: .bold)
        syncBtn.isBordered = false; syncBtn.wantsLayer = true
        syncBtn.layer?.cornerRadius = kRadius / 2; syncBtn.layer?.borderWidth = kBorderWidth; syncBtn.layer?.borderColor = kBorder.cgColor
        syncBtn.layer?.backgroundColor = kSurface.cgColor; syncBtn.contentTintColor = kText
        syncBtn.target = self; syncBtn.action = #selector(toggleQRPanel)
        addSubview(syncBtn)

        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false; scroll.documentView = list; addSubview(scroll)

        panel.isHidden = true; panel.alphaValue = 0
        panel.onAdd    = { [weak self] r in self?.doAdd(r) }
        panel.onCancel = { [weak self] in self?.hidePanel() }
        addSubview(panel)

        qrPanel.isHidden = true; qrPanel.alphaValue = 0
        qrPanel.onClose = { [weak self] in self?.hideQRPanel() }
        addSubview(qrPanel)
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        header.frame    = NSRect(x: 14, y: h - 40, width: 88, height: 24)
        badge.frame     = NSRect(x: 106, y: h - 38, width: 26, height: 20)
        addBtn.frame    = NSRect(x: max(0, w - 78), y: h - 40, width: 64, height: 24)

        let tabW = max(0, (w - 28) / 2)
        activeTabBtn.frame = NSRect(x: 14, y: h - 72, width: tabW, height: 24)
        doneTabBtn.frame   = NSRect(x: 14 + tabW, y: h - 72, width: tabW, height: 24)

        clearBtn.frame  = NSRect(x: 14, y: 10, width: 82, height: 18)
        syncBtn.frame   = NSRect(x: max(0, w - 84), y: 9, width: 70, height: 20)
        scroll.frame    = NSRect(x: 10, y: 34, width: max(0, w - 20), height: max(0, h - 112))
        panel.frame     = NSRect(x: 10, y: h / 2 - 78, width: max(0, w - 20), height: 156)
        qrPanel.frame   = NSRect(x: 12, y: h / 2 - 125, width: max(0, w - 24), height: 250)
        relayoutList()
    }

    @objc func activeTabTapped() { guard filterIdx != 0 else { return }; filterIdx = 0; updateTabStyles(); reload() }
    @objc func doneTabTapped()   { guard filterIdx != 1 else { return }; filterIdx = 1; updateTabStyles(); reload() }

    private func updateTabStyles() {
        styleTabButton(activeTabBtn, title: "Active", isActive: filterIdx == 0)
        styleTabButton(doneTabBtn, title: "Done", isActive: filterIdx == 1)
    }

    private func styleTabButton(_ btn: NSButton, title: String, isActive: Bool) {
        btn.isBordered = false; btn.wantsLayer = true; btn.layer?.cornerRadius = kRadius / 2
        btn.layer?.borderWidth = kBorderWidth
        btn.layer?.borderColor = kBorder.cgColor
        btn.layer?.backgroundColor = isActive ? kSurface.cgColor : NSColor.clear.cgColor
        btn.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: dynamicFont(size: 11, weight: isActive ? .bold : .medium),
            .foregroundColor: kText
        ])
    }

    private func filtered() -> [Reminder] {
        let raw = filterIdx == 1
            ? ReminderStore.shared.items.filter { $0.isCompleted }
            : ReminderStore.shared.items.filter { !$0.isCompleted }
        return raw.sorted { a, b in
            if a.isStarred != b.isStarred { return a.isStarred && !b.isStarred }
            return a.createdAt > b.createdAt
        }
    }

    func reload(forceTheme: Bool = false) {
        if let win = self.window, !win.isVisible {
            needsReloadWhenVisible = true
            if forceTheme { needsThemeRefreshWhenVisible = true }
            return
        }
        let applyThemeStyle = forceTheme || needsThemeRefreshWhenVisible
        needsReloadWhenVisible = false
        needsThemeRefreshWhenVisible = false

        let pending = ReminderStore.shared.items.filter { !$0.isCompleted }.count
        let pendingText = "\(pending)"
        if badge.stringValue != pendingText { badge.stringValue = pendingText }
        badge.isHidden = pending == 0

        let filterList = filtered()
        displayedIDs = filterList.map(\.id)
        let currentIDs = Set(displayedIDs)
        for (id, v) in rows where !currentIDs.contains(id) {
            v.removeFromSuperview()
            rows.removeValue(forKey: id)
        }

        for r in filterList {
            if let existing = rows[r.id] {
                if existing.reminder != r {
                    existing.reminder = r
                } else if applyThemeStyle {
                    existing.updateUI()
                }
            } else {
                let row = ReminderRowView(r)
                row.onToggle     = { [weak self] id in self?.doToggle(id) }
                row.onStarToggle = { [weak self] id in self?.doStarToggle(id) }
                row.onDelete     = { [weak self] id in self?.doDelete(id) }
                row.onEdit       = { [weak self] id, t in self?.doEdit(id, t) }
                list.addSubview(row)
                rows[r.id] = row
            }
        }
        relayoutList()
    }

    private func relayoutList() {
        let rowH: CGFloat = 34, gap: CGFloat = 4
        let totalH = CGFloat(displayedIDs.count) * (rowH + gap)
        let w = scroll.bounds.width
        let listH = max(totalH, scroll.bounds.height)
        let targetListFrame = NSRect(x: 0, y: 0, width: w, height: listH)
        if list.frame != targetListFrame {
            list.frame = targetListFrame
        }

        for (i, id) in displayedIDs.enumerated() {
            if let row = rows[id] {
                let y = listH - CGFloat(i + 1) * (rowH + gap)
                let targetRowFrame = NSRect(x: 0, y: y, width: w, height: rowH)
                if row.frame != targetRowFrame {
                    row.frame = targetRowFrame
                }
            }
        }
    }

    @objc func showPanel() {
        hideQRPanel()
        guard !panelShown else { return }
        panelShown = true; panel.clear(); panel.refreshTheme(); panel.isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18; panel.animator().alphaValue = 1
        }
        panel.focusField()
    }

    func hidePanel() {
        guard panelShown else { return }
        panelShown = false
        window?.makeFirstResponder(nil)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15; panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            if self?.panelShown == false { self?.panel.isHidden = true }
        })
    }

    @objc func toggleQRPanel() {
        if qrShown {
            hideQRPanel()
        } else {
            hidePanel()
            TutuSyncServer.shared.syncNow(force: true)
            qrShown = true
            qrPanel.refreshQR()
            qrPanel.isHidden = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18; qrPanel.animator().alphaValue = 1
            }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let syncNowItem = NSMenuItem(title: "Sync Now", action: #selector(syncNowTapped), keyEquivalent: "")
        syncNowItem.target = self
        menu.addItem(syncNowItem)

        let statusItem = NSMenuItem(title: TutuSyncServer.shared.cloudStatusSummary, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)
        return menu
    }

    @objc private func syncNowTapped() {
        TutuSyncServer.shared.syncNow(force: true)
    }

    func hideQRPanel() {
        guard qrShown else { return }
        qrShown = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15; qrPanel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self = self, !self.qrShown else { return }
            self.qrPanel.isHidden = true
            self.qrPanel.clearQRImage()
        })
    }

    private func doAdd(_ r: Reminder) { ReminderStore.shared.add(r); hidePanel(); reload() }
    private func doToggle(_ id: UUID) { ReminderStore.shared.toggle(id: id); reload() }
    private func doStarToggle(_ id: UUID) { ReminderStore.shared.toggleStar(id: id); reload() }
    private func doDelete(_ id: UUID) { ReminderStore.shared.delete(id: id); reload() }
    private func doEdit(_ id: UUID, _ title: String) { ReminderStore.shared.updateTitle(id: id, title: title); reload() }
    @objc func clearDone() { ReminderStore.shared.clearCompleted(); reload() }

    @objc private func onInMemoryTodoSync() {
        DispatchQueue.main.async { [weak self] in
            self?.reload()
        }
    }

    @objc private func onExternalTodoSync() {
        DispatchQueue.main.async { [weak self] in
            ReminderStore.shared.load()
            self?.reload()
        }
    }

    override func applyTheme(preset: ThemePreset) {
        badge.layer?.cornerRadius = kRadius / 2
        badge.layer?.backgroundColor = kSurface.cgColor
        badge.layer?.borderColor = kBorder.cgColor
        badge.layer?.borderWidth = kBorderWidth
        addBtn.layer?.cornerRadius = kRadius / 2
        addBtn.layer?.backgroundColor = kAddBg.cgColor
        addBtn.layer?.borderColor = kBorder.cgColor
        addBtn.layer?.borderWidth = kBorderWidth
        addBtn.contentTintColor = (preset == .glass || preset == .childish) ? .white : kSurface
        syncBtn.layer?.cornerRadius = kRadius / 2
        syncBtn.layer?.backgroundColor = kSurface.cgColor
        syncBtn.layer?.borderColor = kBorder.cgColor
        syncBtn.layer?.borderWidth = kBorderWidth
        syncBtn.contentTintColor = kText
        updateTabStyles()
        panel.refreshTheme()
        if qrShown {
            qrPanel.refreshQR()
        } else {
            qrPanel.refreshTheme()
        }
        updateThemeRecursively(preset: preset)
        reload(forceTheme: true)
    }
}

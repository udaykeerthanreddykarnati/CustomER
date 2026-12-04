import AppKit
import Carbon
import Darwin
import Foundation

// MARK: - Single-Instance Guard (Prevents Duplicate Widgets & Port 4321 Collisions)
final class SingleInstanceLock {
    private var fd: Int32 = -1

    func acquire(lockName: String = "com.customer.app.lock") -> Bool {
        guard fd < 0 else { return true }
        let path = "/tmp/\(lockName)"
        // O_CLOEXEC prevents child processes (osascript/zsh/defaults) from inheriting the flock FD.
        fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            fd = -1
            return false
        }
        return true
    }

    func release() {
        if fd >= 0 {
            flock(fd, LOCK_UN)
            close(fd)
            fd = -1
        }
    }

    deinit {
        release()
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    private struct WidgetSpec {
        let key: String
        let defaultRect: NSRect
        let defaultHidden: Bool
        let isPopup: Bool
        let makeView: (NSRect) -> NSView
        let configureWindow: ((NSWindow) -> Void)?
    }

    var windows: [NSWindow] = []
    var widgetWindows: [String: NSWindow] = [:]
    var wallpaperWindow: NSWindow?
    var themeCustomizerWindow: NSWindow?

    private var widgetSpecs: [String: WidgetSpec] = [:]
    private var desktopWidgetOrder: [String] = []
    private var hotKeyHandlerRef: EventHandlerRef?
    private var wallpaperHotKeyRef: EventHotKeyRef?
    private var themeHotKeyRef: EventHotKeyRef?
    private var desktopHotKeyRef: EventHotKeyRef?
    private var photoHotKeyRef: EventHotKeyRef?
    private var savedVisibility: [String: Bool] = [:]
    private let visibilityURL = AppPaths.file("widget_visibility.json")

    deinit {
        cleanupResources()
    }

    private func loadWidgetVisibility() {
        if let data = try? Data(contentsOf: visibilityURL),
           let dict = try? JSONDecoder().decode([String: Bool].self, from: data) {
            savedVisibility = dict
        }
    }

    private func setWidgetVisible(_ key: String, visible: Bool) {
        if savedVisibility[key] == visible { return }
        savedVisibility[key] = visible
        if let data = try? JSONEncoder().encode(savedVisibility) {
            AppPaths.writeAtomically(data, to: visibilityURL)
        }
    }

    private func registerWidgetSpecs() {
        let specs: [WidgetSpec] = [
            // 1. Reminders (tututodo)
            WidgetSpec(key: "reminders", defaultRect: NSRect(x: 5, y: 616, width: 280, height: 440), defaultHidden: false, isPopup: false, makeView: { TodoView(frame: $0) }, configureWindow: nil),
            // 1.5 Recurring Habits (Resets daily at 2:00 AM)
            WidgetSpec(key: "habits", defaultRect: NSRect(x: 580, y: 616, width: 280, height: 230), defaultHidden: false, isPopup: false, makeView: { HabitsView(frame: $0) }, configureWindow: nil),
            // 2. Calendar (with Month Navigation & Events)
            WidgetSpec(key: "calendar", defaultRect: NSRect(x: 294, y: 331, width: 280, height: 230), defaultHidden: false, isPopup: false, makeView: { CalendarView(frame: $0) }, configureWindow: nil),
            // 3. Battery & Bluetooth
            WidgetSpec(key: "battery", defaultRect: NSRect(x: 6, y: 331, width: 280, height: 280), defaultHidden: false, isPopup: false, makeView: { BatteryView(frame: $0) }, configureWindow: nil),
            // 4. Digital Clock
            WidgetSpec(key: "digital_clock", defaultRect: NSRect(x: 294, y: 695, width: 280, height: 110), defaultHidden: false, isPopup: false, makeView: { DigitalClockView(frame: $0) }, configureWindow: nil),
            // 7. Spotify Player
            WidgetSpec(key: "spotify", defaultRect: NSRect(x: 716, y: 782, width: 280, height: 130), defaultHidden: false, isPopup: false, makeView: { SpotifyView(frame: $0) }, configureWindow: nil),
            // 8. Transparent GIF Widget
            WidgetSpec(key: "gif", defaultRect: NSRect(x: 526, y: 861, width: 196, height: 196), defaultHidden: false, isPopup: false, makeView: { GifView(frame: $0) }, configureWindow: nil),
            // 10. Gmail Unread Widget
            WidgetSpec(key: "mail", defaultRect: NSRect(x: 293, y: 573, width: 280, height: 110), defaultHidden: false, isPopup: false, makeView: { MailView(frame: $0) }, configureWindow: nil),
            // 11. Timetable Vector Grid
            WidgetSpec(key: "timetable", defaultRect: NSRect(x: 4, y: 103, width: 520, height: 220), defaultHidden: false, isPopup: false, makeView: { TimetableWidgetView(frame: $0) }, configureWindow: { $0.setContentSize(NSSize(width: 520, height: 220)) }),
            // 13. Wallpaper Switcher (Option + W, lazily created on open)
            WidgetSpec(key: "wallpaper_switcher", defaultRect: NSRect(x: 269, y: 241, width: 680, height: 420), defaultHidden: true, isPopup: true, makeView: { WallpaperPickerView(frame: $0) }, configureWindow: nil),
            // 14. Theme & Style Customizer (Option + E, lazily created on open)
            WidgetSpec(key: "theme_customizer", defaultRect: NSRect(x: 612, y: 540, width: ThemeCustomizerView.menuWidth, height: 290), defaultHidden: true, isPopup: true, makeView: { ThemeCustomizerView(frame: $0) }, configureWindow: nil)
        ]

        widgetSpecs.removeAll(keepingCapacity: true)
        desktopWidgetOrder.removeAll(keepingCapacity: true)
        for spec in specs {
            widgetSpecs[spec.key] = spec
            if !spec.isPopup {
                desktopWidgetOrder.append(spec.key)
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Avoid retaining cached HTTP payloads (Gmail XML, album art, Gist JSON) in URLCache.shared.
        URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: nil)

        AppPaths.migrateLegacyDataIfNeeded()
        loadWidgetVisibility()
        registerWidgetSpecs()

        // Ensure LAN + optional Gist task sync starts even if the reminders widget is hidden at launch.
        TutuSyncServer.shared.start()

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleIPCControlNotification(_:)),
            name: Notification.Name("com.user.CustomERApp.control"),
            object: nil
        )

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeAppDidChange(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            FolderIconManager.updateDesktopFolderIcons(
                bgColor: ThemeManager.shared.currentBgColor,
                accentColor: ThemeManager.shared.currentAccentColor
            )
            FolderIconManager.startWatchingDesktop()
        }

        // Only instantiate visible desktop widgets at launch; hidden widgets & popups are lazily created on show.
        for key in desktopWidgetOrder {
            guard let spec = widgetSpecs[key] else { continue }
            let shouldHide = savedVisibility[key].map { !$0 } ?? spec.defaultHidden
            if !shouldHide {
                _ = ensureWidgetWindow(key: key, orderFront: true)
            }
        }

        // 14.5 Desktop Photo Widgets (Option + P, or + Photo in Option + E)
        PhotoWidgetManager.shared.configure { rect, view in
            AppDelegate.makeDesktopWindow(rect: rect, view: view, orderFront: true)
        }
        PhotoWidgetManager.shared.restoreAll(hidden: savedVisibility["photos"] == false)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(syncPhotoVisibilityFromManager),
            name: PhotoWidgetStore.photosChangedNotification,
            object: nil
        )

        // 15. BoringNotch-Style Themed Dynamic Notch (Enabled by default; toggle with `widgets hide notch`)
        let hideNotch = savedVisibility["notch"].map { !$0 } ?? false
        if !hideNotch {
            _ = ensureNotchWindow(orderFront: true)
        }

        setupHotkeys()
    }

    func applicationWillTerminate(_ notification: Notification) {
        cleanupResources()
        instanceLock.release()
    }

    private func cleanupResources() {
        for ref in [wallpaperHotKeyRef, themeHotKeyRef, desktopHotKeyRef, photoHotKeyRef] {
            if let r = ref { UnregisterEventHotKey(r) }
        }
        wallpaperHotKeyRef = nil
        themeHotKeyRef = nil
        desktopHotKeyRef = nil
        photoHotKeyRef = nil

        if let handler = hotKeyHandlerRef {
            RemoveEventHandler(handler)
            hotKeyHandlerRef = nil
        }

        FolderIconManager.stopWatchingDesktop()
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @discardableResult
    private func ensureWidgetWindow(key: String, orderFront: Bool) -> NSWindow? {
        if key == "notch" {
            return ensureNotchWindow(orderFront: orderFront)
        }
        if let existing = widgetWindows[key] {
            if orderFront { existing.orderFrontRegardless() }
            return existing
        }
        guard let spec = widgetSpecs[key] else { return nil }
        let origin = PositionManager.shared.getPosition(key: key, defaultOrigin: spec.defaultRect.origin, size: spec.defaultRect.size)
        let rect = NSRect(origin: origin, size: spec.defaultRect.size)
        let view = spec.makeView(NSRect(origin: .zero, size: rect.size))
        let win = Self.makeDesktopWindow(rect: rect, view: view, orderFront: orderFront)
        spec.configureWindow?(win)
        if spec.isPopup, let panel = win as? MasterWidgetWindow {
            panel.onOrderOut = { [weak self, weak panel] in
                DispatchQueue.main.async {
                    guard let self = self, let panel = panel, !panel.isVisible else { return }
                    if self.widgetWindows[key] === panel {
                        self.teardownWidgetWindow(key: key)
                    }
                }
            }
        }
        widgetWindows[key] = win
        windows.append(win)
        if key == "wallpaper_switcher" { wallpaperWindow = win }
        if key == "theme_customizer" { themeCustomizerWindow = win }
        return win
    }

    @discardableResult
    private func ensureNotchWindow(orderFront: Bool) -> NSWindow {
        if let existing = widgetWindows["notch"] {
            if orderFront {
                (existing.contentView as? NotchWidgetView)?.repositionWindowToTopCenter()
                existing.orderFrontRegardless()
            }
            return existing
        }
        let geom = NotchGeometry.current(for: NSScreen.main)
        let initialSize = NotchWidgetView.idleWindowSize(for: geom)
        let origin = NSPoint(
            x: geom.screenFrame.midX - initialSize.width / 2,
            y: geom.screenFrame.maxY - initialSize.height
        )
        let notchWin = NotchWidgetWindow(
            contentRect: NSRect(origin: origin, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        notchWin.isFloatingPanel = true
        notchWin.hidesOnDeactivate = false
        notchWin.isRestorable = false
        notchWin.isReleasedWhenClosed = false
        notchWin.isOpaque = false
        notchWin.backgroundColor = .clear
        notchWin.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        notchWin.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary, .fullScreenDisallowsTiling]
        notchWin.hasShadow = false
        notchWin.ignoresMouseEvents = false
        notchWin.contentView = NotchWidgetView(frame: NSRect(origin: .zero, size: initialSize))
        if orderFront {
            notchWin.orderFrontRegardless()
        }
        widgetWindows["notch"] = notchWin
        windows.append(notchWin)
        return notchWin
    }

    private func teardownWidgetWindow(key: String) {
        guard let win = widgetWindows.removeValue(forKey: key) else { return }
        (win as? MasterWidgetWindow)?.onOrderOut = nil
        win.orderOut(nil)
        win.contentView = nil
        windows.removeAll { $0 === win }
        if key == "wallpaper_switcher" { wallpaperWindow = nil }
        if key == "theme_customizer" { themeCustomizerWindow = nil }
    }

    private func hideWidgetWindow(key: String) {
        if key == "notch" {
            // Keep NotchWidgetView state (File Shelf & Pomodoro) across temporary hide/show;
            // it is only lazily skipped at launch if hidden in widget_visibility.json.
            widgetWindows["notch"]?.orderOut(nil)
        } else {
            teardownWidgetWindow(key: key)
        }
    }

    private func showWidgetWindow(key: String) {
        if key == "wallpaper_switcher" {
            guard let win = ensureWidgetWindow(key: key, orderFront: false) else { return }
            win.level = .floating
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else if key == "theme_customizer" {
            guard let win = ensureWidgetWindow(key: key, orderFront: false) else { return }
            (win.contentView as? ThemeCustomizerView)?.prepareToShow()
            win.level = .floating
            win.makeKeyAndOrderFront(nil)
            if let view = win.contentView { win.makeFirstResponder(view) }
            NSApp.activate(ignoringOtherApps: true)
        } else if key == "notch" {
            let win = ensureNotchWindow(orderFront: false)
            (win.contentView as? NotchWidgetView)?.repositionWindowToTopCenter()
            win.orderFrontRegardless()
        } else {
            _ = ensureWidgetWindow(key: key, orderFront: true)
        }
    }

    private func hideAllWidgets() {
        for key in Array(widgetWindows.keys) {
            hideWidgetWindow(key: key)
        }
    }

    private func showAllWidgets(includeNotch: Bool) {
        for key in desktopWidgetOrder {
            _ = ensureWidgetWindow(key: key, orderFront: true)
        }
        if includeNotch {
            showWidgetWindow(key: "notch")
        }
    }

    private func isKnownWidgetKey(_ key: String) -> Bool {
        key == "notch" || widgetSpecs[key] != nil
    }

    private func isPopupWidgetKey(_ key: String) -> Bool {
        widgetSpecs[key]?.isPopup == true
    }

    @objc private func screensDidChange() {
        for (key, win) in widgetWindows where key != "notch" {
            let clamped = PositionManager.shared.clampToScreens(origin: win.frame.origin, size: win.frame.size)
            if clamped != win.frame.origin {
                win.setFrameOrigin(clamped)
            }
        }
        PhotoWidgetManager.shared.clampAllToScreens()
    }

    // MARK: - DistributedNotificationCenter IPC
    @objc private func handleIPCControlNotification(_ notif: Notification) {
        guard let userInfo = notif.userInfo as? [String: String],
              let action = userInfo["action"] else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            switch action {
            case "kill_app":
                NSApp.terminate(nil); return
            case "add_photo":
                PhotoWidgetManager.shared.promptAddPhotoWidget(); return
            case "hide_all", "kill_all", "close_all":
                self.hideAllWidgets()
                PhotoWidgetManager.shared.hideAll()
                return
            case "show_all", "open_all":
                self.showAllWidgets(includeNotch: false)
                PhotoWidgetManager.shared.showAll()
                return
            case "set_font":
                if let fontName = userInfo["value"] { ThemeManager.shared.customFontName = fontName }; return
            case "set_text_color":
                if let val = userInfo["value"], let col = NSColor(hex: val) { ThemeManager.shared.customTextColor = col }; return
            case "set_bg_color":
                if let val = userInfo["value"], let col = NSColor(hex: val) { ThemeManager.shared.customBgColor = col }; return
            case "set_accent_color":
                if let val = userInfo["value"], let col = NSColor(hex: val) { ThemeManager.shared.customAccentColor = col }; return
            case "reset_styles":
                ThemeManager.shared.resetCustomStyles(); return
            case "set_bw", "black_and_white":
                ThemeManager.shared.customTextColor = .white
                ThemeManager.shared.customBgColor = .black; return
            case "open_color_picker":
                ColorPanelDelegate.shared.openColorWheel(for: .text, initialColor: kText); return
            case "open_font_picker":
                FontPanelDelegate.shared.openFontPicker(); return
            default:
                break
            }

            let rawWidgetKey = userInfo["widget"] ?? ""
            if rawWidgetKey.isEmpty || rawWidgetKey == "all" {
                if ["hide", "kill", "close"].contains(action) {
                    self.hideAllWidgets()
                    PhotoWidgetManager.shared.hideAll()
                } else if ["show", "open"].contains(action) {
                    self.showAllWidgets(includeNotch: true)
                    PhotoWidgetManager.shared.showAll()
                }
                return
            }

            let widgetKey = self.canonicalWidgetKey(rawWidgetKey)
            if widgetKey == "photos" {
                switch action {
                case "add", "new", "create":
                    PhotoWidgetManager.shared.promptAddPhotoWidget()
                case "hide", "kill", "close":
                    PhotoWidgetManager.shared.hideAll()
                    self.setWidgetVisible("photos", visible: false)
                case "show", "open":
                    PhotoWidgetManager.shared.showAll()
                    self.setWidgetVisible("photos", visible: true)
                case "toggle":
                    let nextVisible = PhotoWidgetManager.shared.toggleAll()
                    self.setWidgetVisible("photos", visible: nextVisible)
                default: break
                }
                return
            }

            guard self.isKnownWidgetKey(widgetKey) else { return }
            let persistVisibility = !self.isPopupWidgetKey(widgetKey)

            switch action {
            case "hide", "kill", "close":
                self.hideWidgetWindow(key: widgetKey)
                if persistVisibility { self.setWidgetVisible(widgetKey, visible: false) }
            case "show", "open":
                self.showWidgetWindow(key: widgetKey)
                if persistVisibility { self.setWidgetVisible(widgetKey, visible: true) }
            case "toggle":
                let currentlyVisible = self.widgetWindows[widgetKey]?.isVisible == true
                let nextVisible = !currentlyVisible
                if nextVisible {
                    self.showWidgetWindow(key: widgetKey)
                } else {
                    self.hideWidgetWindow(key: widgetKey)
                }
                if persistVisibility { self.setWidgetVisible(widgetKey, visible: nextVisible) }
            default: break
            }
        }
    }

    private func canonicalWidgetKey(_ input: String) -> String {
        let key = input.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        switch key {
        case "todo", "reminders", "reminder": return "reminders"
        case "habits", "habit", "recurring", "daily", "dailytasks", "tutuhabits": return "habits"
        case "calendar", "cal": return "calendar"
        case "battery", "bat": return "battery"
        case "clock", "digital", "digital_clock": return "digital_clock"
        case "spotify", "music": return "spotify"
        case "gif": return "gif"
        case "mail", "email", "gmail": return "mail"
        case "timetable", "schedule": return "timetable"
        case "wallpaper", "switcher", "wallpaper_switcher": return "wallpaper_switcher"
        case "theme", "styles", "style", "theme_customizer": return "theme_customizer"
        case "notch", "dynamic_island", "pill", "notch_widget": return "notch"
        case "photo", "photos", "image", "images", "pic", "pics": return "photos"
        default: return key
        }
    }

    // MARK: - Global Carbon Hotkeys
    private func setupHotkeys() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { (_, eventRef, userPtr) -> OSStatus in
            guard let ptr = userPtr, let event = eventRef else { return noErr }
            var hkID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hkID
            )
            guard status == noErr else { return noErr }
            let appDelegate = Unmanaged<AppDelegate>.fromOpaque(ptr).takeUnretainedValue()
            DispatchQueue.main.async {
                switch hkID.id {
                case 1: appDelegate.toggleWallpaperWindow()
                case 2: appDelegate.toggleThemeCustomizerWindow()
                case 3: appDelegate.toggleDesktopIcons()
                case 4: appDelegate.promptAddPhotoWidget()
                default: break
                }
            }
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &hotKeyHandlerRef)

        RegisterEventHotKey(13, UInt32(optionKey), EventHotKeyID(signature: OSType(0x57414C4C), id: 1), GetApplicationEventTarget(), 0, &wallpaperHotKeyRef)
        RegisterEventHotKey(14, UInt32(optionKey), EventHotKeyID(signature: OSType(0x5448454D), id: 2), GetApplicationEventTarget(), 0, &themeHotKeyRef)
        RegisterEventHotKey(2,  UInt32(optionKey), EventHotKeyID(signature: OSType(0x4445534B), id: 3), GetApplicationEventTarget(), 0, &desktopHotKeyRef)
        RegisterEventHotKey(35, UInt32(optionKey), EventHotKeyID(signature: OSType(0x50484F54), id: 4), GetApplicationEventTarget(), 0, &photoHotKeyRef)
    }

    @objc func toggleDesktopIcons() {
        let finderDefaults = UserDefaults(suiteName: "com.apple.finder")
        let current = (finderDefaults?.object(forKey: "CreateDesktop") == nil)
            ? true
            : (finderDefaults?.bool(forKey: "CreateDesktop") ?? true)
        let nextVal = !current
        DispatchQueue.global(qos: .userInitiated).async {
            autoreleasepool {
                let p1 = Process()
                p1.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
                p1.arguments = ["write", "com.apple.finder", "CreateDesktop", "-bool", nextVal ? "true" : "false"]
                p1.standardInput = FileHandle.nullDevice
                p1.standardOutput = FileHandle.nullDevice
                p1.standardError = FileHandle.nullDevice
                try? p1.run()
                p1.waitUntilExit()

                let p2 = Process()
                p2.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
                p2.arguments = ["Finder"]
                p2.standardInput = FileHandle.nullDevice
                p2.standardOutput = FileHandle.nullDevice
                p2.standardError = FileHandle.nullDevice
                try? p2.run()
                p2.waitUntilExit()
            }
        }
    }

    private func isSystemStylePanelVisible() -> Bool {
        // Check shared*PanelExists first so switching apps never lazily instantiates
        // AppKit's heavy color/font picker panels into RAM when unused.
        (NSColorPanel.sharedColorPanelExists && NSColorPanel.shared.isVisible)
            || (NSFontPanel.sharedFontPanelExists && NSFontPanel.shared.isVisible)
    }

    func isDesktopOrAppFrontmost() -> Bool {
        if isSystemStylePanelVisible() { return true }
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        let bundleID = app.bundleIdentifier ?? ""
        return bundleID == "com.apple.finder" || bundleID == "com.user.CustomERApp" || app.processIdentifier == ProcessInfo.processInfo.processIdentifier
    }

    func toggleWallpaperWindow() {
        guard isDesktopOrAppFrontmost() else { return }
        if let win = wallpaperWindow, win.isVisible {
            teardownWidgetWindow(key: "wallpaper_switcher")
        } else {
            showWidgetWindow(key: "wallpaper_switcher")
        }
    }

    func toggleThemeCustomizerWindow() {
        guard isDesktopOrAppFrontmost() else { return }
        if let win = themeCustomizerWindow, win.isVisible {
            teardownWidgetWindow(key: "theme_customizer")
        } else {
            showWidgetWindow(key: "theme_customizer")
        }
    }

    @objc private func syncPhotoVisibilityFromManager() {
        let shouldBeVisible = !PhotoWidgetManager.shared.arePhotosHidden
        if savedVisibility["photos"] != shouldBeVisible {
            setWidgetVisible("photos", visible: shouldBeVisible)
        }
    }

    func promptAddPhotoWidget() {
        guard isDesktopOrAppFrontmost() else { return }
        PhotoWidgetManager.shared.promptAddPhotoWidget()
    }

    @objc private func activeAppDidChange(_ notif: Notification) {
        guard wallpaperWindow != nil || themeCustomizerWindow != nil else { return }
        if isSystemStylePanelVisible()
            || PhotoWidgetManager.shared.isPickerOpen
            || NSApp.windows.contains(where: { $0 is NSOpenPanel && $0.isVisible }) {
            return
        }
        if !isDesktopOrAppFrontmost() {
            teardownWidgetWindow(key: "wallpaper_switcher")
            teardownWidgetWindow(key: "theme_customizer")
        }
    }

    @discardableResult
    private static func makeDesktopWindow(rect: NSRect, view: NSView, orderFront: Bool) -> NSWindow {
        let win = MasterWidgetWindow(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        win.isFloatingPanel = false
        win.hidesOnDeactivate = false
        win.becomesKeyOnlyIfNeeded = true
        win.isRestorable = false
        win.isReleasedWhenClosed = false
        win.isOpaque = false
        win.backgroundColor = .clear
        win.level = NSWindow.Level(rawValue: -1)
        win.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenNone, .fullScreenDisallowsTiling]
        win.isMovableByWindowBackground = false
        win.hasShadow = false
        win.contentView = view
        if orderFront {
            win.orderFrontRegardless()
        }
        return win
    }
}

let instanceLock = SingleInstanceLock()
guard instanceLock.acquire() else {
    fputs("CustomERApp is already running.\n", stderr)
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()

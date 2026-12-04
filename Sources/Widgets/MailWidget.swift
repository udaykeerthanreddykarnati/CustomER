import AppKit
import Foundation

// MARK: - 10. GMAIL UNREAD WIDGET (Keychain-Backed Credentials & Sleep-Aware Polling)
struct GmailEntry {
    var title: String = ""
    var summary: String = ""
    var authorName: String = ""
    var authorEmail: String = ""
}

class GmailAtomParser: NSObject, XMLParserDelegate {
    var fullCount: Int = 0
    var entries: [GmailEntry] = []

    private var currentElement = ""
    private var currentFullCountString = ""
    private var currentTitle = ""
    private var currentSummary = ""
    private var currentAuthorName = ""
    private var currentAuthorEmail = ""
    private var inEntry = false
    private var inAuthor = false

    @discardableResult
    func parse(xmlData: Data) -> Bool {
        let parser = XMLParser(data: xmlData)
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        return parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        currentElement = elementName
        if !inEntry && elementName == "fullcount" {
            currentFullCountString = ""
        } else if elementName == "entry" {
            inEntry = true; currentTitle = ""; currentSummary = ""; currentAuthorName = ""; currentAuthorEmail = ""
        } else if elementName == "author" {
            inAuthor = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !inEntry && currentElement == "fullcount" {
            currentFullCountString += string
        } else if inEntry {
            if currentElement == "title" {
                currentTitle += string
            } else if currentElement == "summary" {
                currentSummary += string
            } else if inAuthor {
                if currentElement == "name" { currentAuthorName += string }
                else if currentElement == "email" { currentAuthorEmail += string }
            }
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if !inEntry && elementName == "fullcount" {
            fullCount = Int(currentFullCountString.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        } else if elementName == "entry" {
            inEntry = false
            entries.append(GmailEntry(
                title: currentTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                summary: currentSummary.trimmingCharacters(in: .whitespacesAndNewlines),
                authorName: currentAuthorName.trimmingCharacters(in: .whitespacesAndNewlines),
                authorEmail: currentAuthorEmail.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        } else if elementName == "author" {
            inAuthor = false
        }
        currentElement = ""
    }
}

class MailView: BaseWidgetView {
    private struct DisplayState: Equatable {
        let countText: String
        let numSize: CGFloat
        let badge: String
        let sender: String
        let subject: String
    }

    private let titleLabel    = NSTextField()
    private let badgeLabel    = NSTextField()
    private let cardView      = NSView()
    private let countNumLabel = NSTextField()
    private let senderLabel   = NSTextField()
    private let subjectLabel  = NSTextField()

    private var timer: Timer?
    private var activeTask: URLSessionDataTask?
    private var fetchGeneration: UInt64 = 0
    private var isSleeping = false
    private var lastFetchTime: Date = .distantPast
    private var didCheckLegacyMigration = false
    private var lastDisplayState: DisplayState?

    private static let emailAccount = "gmail.email"
    private static let passAccount  = "gmail.app_password"

    init(frame: NSRect) {
        super.init(frame: frame, widgetKey: "mail")
        build()
        setupObservers()
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        timer?.invalidate()
        activeTask?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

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
        if window?.isVisible == true && !isSleeping && timer == nil {
            startPollingTimer()
            if Date().timeIntervalSince(lastFetchTime) >= 5.0 {
                updateMail(force: false)
            }
        }
    }

    @objc private func onWindowOcclusionChanged() {
        syncVisibilityState()
    }

    private func syncVisibilityState() {
        guard let win = self.window else { return }
        if win.isVisible && !isSleeping {
            let wasStopped = (timer == nil)
            startPollingTimer()
            if wasStopped && Date().timeIntervalSince(lastFetchTime) >= 5.0 {
                updateMail(force: false)
            }
        } else {
            stopPollingTimer()
        }
    }

    private func build() {
        titleLabel.stringValue = "GMAIL"
        titleLabel.font = dynamicFont(size: 13, weight: .bold); titleLabel.textColor = kText
        titleLabel.isEditable = false; titleLabel.isBordered = false; titleLabel.drawsBackground = false; titleLabel.backgroundColor = .clear
        addSubview(titleLabel)

        badgeLabel.stringValue = "0 UNREAD"
        badgeLabel.font = dynamicFont(size: 10, weight: .bold); badgeLabel.textColor = kDim; badgeLabel.alignment = .right; badgeLabel.tag = 99
        badgeLabel.isEditable = false; badgeLabel.isBordered = false; badgeLabel.drawsBackground = false; badgeLabel.backgroundColor = .clear
        addSubview(badgeLabel)

        cardView.wantsLayer = true; cardView.layer?.cornerRadius = kRadius / 2; cardView.layer?.backgroundColor = kSurface.cgColor
        cardView.layer?.borderWidth = kBorderWidth; cardView.layer?.borderColor = kBorder.cgColor
        addSubview(cardView)

        let countCell = CenteredTextFieldCell(textCell: "0")
        countCell.alignment = .center
        countCell.font = dynamicFont(size: 22, weight: .bold)
        countNumLabel.cell = countCell
        countNumLabel.stringValue = "0"
        countNumLabel.font = dynamicFont(size: 22, weight: .bold); countNumLabel.textColor = kText; countNumLabel.alignment = .center
        countNumLabel.isEditable = false; countNumLabel.isBordered = false; countNumLabel.drawsBackground = false; countNumLabel.backgroundColor = .clear
        cardView.addSubview(countNumLabel)

        senderLabel.stringValue = "Double-click to set Gmail"
        senderLabel.font = dynamicFont(size: 11, weight: .bold); senderLabel.textColor = kText; senderLabel.lineBreakMode = .byTruncatingTail
        senderLabel.isEditable = false; senderLabel.isBordered = false; senderLabel.drawsBackground = false; senderLabel.backgroundColor = .clear
        cardView.addSubview(senderLabel)

        subjectLabel.stringValue = KeychainHelper.usesSystemKeychain ? "Stored securely in Keychain" : "Stored privately on disk (0600)"
        subjectLabel.font = dynamicFont(size: 10, weight: .medium); subjectLabel.textColor = kDim; subjectLabel.lineBreakMode = .byTruncatingTail; subjectLabel.tag = 99
        subjectLabel.isEditable = false; subjectLabel.isBordered = false; subjectLabel.drawsBackground = false; subjectLabel.backgroundColor = .clear
        cardView.addSubview(subjectLabel)
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        titleLabel.frame    = NSRect(x: 12, y: h - 28, width: 100, height: 18)
        badgeLabel.frame    = NSRect(x: max(0, w - 120), y: h - 28, width: 108, height: 18)
        cardView.frame      = NSRect(x: 12, y: 12, width: max(0, w - 24), height: 58)
        countNumLabel.frame = NSRect(x: 6, y: 4, width: 48, height: 50)
        senderLabel.frame   = NSRect(x: 58, y: 30, width: max(0, w - 90), height: 16)
        subjectLabel.frame  = NSRect(x: 58, y: 12, width: max(0, w - 90), height: 16)
    }

    private func setupObservers() {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(onSleep), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(onWake), name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(onActiveAppChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    private func startPollingTimer() {
        guard timer == nil, window?.isVisible == true, !isSleeping else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            guard let self = self, !self.isSleeping else { return }
            guard self.window?.isVisible == true else {
                self.stopPollingTimer()
                return
            }
            self.updateMail(force: false)
        }
        t.tolerance = 3.0
        timer = t
    }

    private func stopPollingTimer() {
        timer?.invalidate()
        timer = nil
        fetchGeneration &+= 1
        activeTask?.cancel()
        activeTask = nil
    }

    @objc private func onSleep() {
        isSleeping = true
        stopPollingTimer()
    }

    @objc private func onWake() {
        isSleeping = false
        guard window?.isVisible == true else { return }
        startPollingTimer()
        updateMail(force: true)
    }

    @objc private func onActiveAppChanged(_ notif: Notification) {
        guard !isSleeping else { return }
        guard window?.isVisible == true else {
            stopPollingTimer()
            return
        }
        if timer == nil { startPollingTimer() }
        guard let app = notif.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let bid = app.bundleIdentifier ?? ""
        // Refresh immediately when returning to Desktop/Finder or CustomER (throttled to 5s)
        if (bid == "com.apple.finder" || app.processIdentifier == ProcessInfo.processInfo.processIdentifier),
           Date().timeIntervalSince(lastFetchTime) >= 5.0 {
            updateMail(force: false)
        }
    }

    private func getGmailCredentials() -> (email: String, pass: String)? {
        // 1. Primary: macOS Keychain / private .secrets.json bundle
        if let u = KeychainHelper.load(account: Self.emailAccount), !u.isEmpty,
           let p = KeychainHelper.load(account: Self.passAccount), !p.isEmpty {
            return (u, p)
        }
        // 2. Seamless one-time migration from legacy plaintext `gmail.json`
        guard !didCheckLegacyMigration else { return nil }
        didCheckLegacyMigration = true
        let legacyPath = AppPaths.file("gmail.json")
        if let data = try? Data(contentsOf: legacyPath),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: String],
           let u = json["email"], !u.isEmpty,
           let p = json["app_password"], !p.isEmpty {
            if KeychainHelper.save(u, account: Self.emailAccount),
               KeychainHelper.save(p, account: Self.passAccount) {
                try? FileManager.default.removeItem(at: legacyPath)
            }
            return (u, p)
        }
        return nil
    }

    private func applyDisplayState(_ state: DisplayState, force: Bool = false) {
        guard force || state != lastDisplayState else { return }
        let fontChanged = force || lastDisplayState?.numSize != state.numSize
        lastDisplayState = state
        if countNumLabel.stringValue != state.countText { countNumLabel.stringValue = state.countText }
        if fontChanged { countNumLabel.font = dynamicFont(size: state.numSize, weight: .bold) }
        if badgeLabel.stringValue != state.badge { badgeLabel.stringValue = state.badge }
        if senderLabel.stringValue != state.sender { senderLabel.stringValue = state.sender }
        if subjectLabel.stringValue != state.subject { subjectLabel.stringValue = state.subject }
    }

    private func promptConfigureGmail() {
        guard let window = self.window else { return }
        let alert = NSAlert()
        alert.messageText = "Connect Gmail (Stored Privately Locally)"
        alert.informativeText = "Enter your Gmail address and a 16-character Google App Password."
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")

        let stack = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 58))
        let emailField = NSTextField(frame: NSRect(x: 0, y: 32, width: 280, height: 24))
        emailField.placeholderString = "you@gmail.com"
        if let savedEmail = KeychainHelper.load(account: Self.emailAccount), !savedEmail.isEmpty {
            emailField.stringValue = savedEmail
        }
        let passField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        passField.placeholderString = "16-char Google App Password"
        stack.addSubview(emailField)
        stack.addSubview(passField)
        alert.accessoryView = stack
        alert.window.initialFirstResponder = emailField

        alert.beginSheetModal(for: window) { [weak self] resp in
            guard resp == .alertFirstButtonReturn else { return }
            let email = emailField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let pass = passField.stringValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: " ", with: "")
            if !email.isEmpty && !pass.isEmpty {
                _ = KeychainHelper.save(email, account: Self.emailAccount)
                _ = KeychainHelper.save(pass, account: Self.passAccount)
                self?.updateMail(force: true)
            }
        }
        DispatchQueue.main.async { alert.window.makeFirstResponder(emailField) }
    }

    private func updateMail(force: Bool = false) {
        guard let creds = getGmailCredentials() else {
            let subtitle = KeychainHelper.usesSystemKeychain ? "Stored securely in Keychain" : "Stored privately on disk (0600)"
            applyDisplayState(DisplayState(
                countText: "0",
                numSize: 22,
                badge: "0 UNREAD",
                sender: "Double-click to set Gmail",
                subject: subtitle
            ))
            return
        }
        fetchGmailOnline(user: creds.email, pass: creds.pass, force: force)
    }

    private func fetchGmailOnline(user: String, pass: String, force: Bool) {
        if let existing = activeTask {
            if force {
                existing.cancel()
                activeTask = nil
            } else {
                return
            }
        }
        guard let url = URL(string: "https://mail.google.com/mail/feed/atom"),
              let loginData = "\(user):\(pass)".data(using: .utf8) else { return }
        lastFetchTime = Date()

        fetchGeneration &+= 1
        let gen = fetchGeneration

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10.0)
        req.setValue("Basic \(loginData.base64EncodedString())", forHTTPHeaderField: "Authorization")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        let task = URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            defer {
                DispatchQueue.main.async { [weak self] in
                    if let self = self, self.fetchGeneration == gen {
                        self.activeTask = nil
                    }
                }
            }
            guard error == nil, let http = response as? HTTPURLResponse else { return }

            if http.statusCode == 401 || http.statusCode == 403 {
                let authErrState = DisplayState(
                    countText: "!",
                    numSize: 22,
                    badge: "AUTH ERROR",
                    sender: "Gmail login rejected",
                    subject: "Option+double-click to update"
                )
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.fetchGeneration == gen else { return }
                    self.applyDisplayState(authErrState)
                }
                return
            }

            guard http.statusCode == 200, let data = data else { return }
            let parser = GmailAtomParser()
            guard parser.parse(xmlData: data) else { return }

            let count = parser.fullCount
            let numSize: CGFloat = count >= 1000 ? 13 : (count >= 100 ? 16 : 22)
            let sender: String
            let subject: String
            if let first = parser.entries.first {
                sender = first.authorName.isEmpty ? (first.authorEmail.isEmpty ? "Gmail Sender" : first.authorEmail) : first.authorName
                subject = !first.title.isEmpty ? first.title : (!first.summary.isEmpty ? first.summary : "(No Subject)")
            } else if count > 0 {
                sender = "Unread Email"
                subject = "Check Gmail Inbox"
            } else {
                sender = "No unread mail"
                subject = "All caught up!"
            }

            let nextState = DisplayState(
                countText: "\(count)",
                numSize: numSize,
                badge: "\(count) UNREAD",
                sender: sender,
                subject: subject
            )
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.fetchGeneration == gen else { return }
                self.applyDisplayState(nextState)
            }
        }
        activeTask = task
        task.resume()
    }

    override func applyTheme(preset: ThemePreset) {
        cardView.layer?.cornerRadius = preset.cornerRadius / 2
        cardView.layer?.backgroundColor = preset.surfaceColor.cgColor
        cardView.layer?.borderColor = preset.borderColor.cgColor
        cardView.layer?.borderWidth = preset.borderWidth
        updateThemeRecursively(preset: preset)
        if let state = lastDisplayState {
            applyDisplayState(state, force: true)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            if event.modifierFlags.contains(.option) || getGmailCredentials() == nil {
                promptConfigureGmail()
            } else if let url = URL(string: "https://mail.google.com") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: "Refresh Gmail", action: #selector(menuRefresh), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Gmail in Browser", action: #selector(menuOpenBrowser), keyEquivalent: "").target = self
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Configure Gmail Credentials...", action: #selector(menuConfigure), keyEquivalent: "").target = self
        return menu
    }

    @objc private func menuRefresh() { updateMail(force: true) }
    @objc private func menuOpenBrowser() {
        if let url = URL(string: "https://mail.google.com") { NSWorkspace.shared.open(url) }
    }
    @objc private func menuConfigure() { promptConfigureGmail() }
}

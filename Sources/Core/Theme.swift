import AppKit
import Darwin
import Foundation

// MARK: - Global Theme Presets (Dynamic Colors, Fonts & Shapes)
private struct ThemePalette {
    let bgColor: NSColor
    let surfaceColor: NSColor
    let textColor: NSColor
    let accentColor: NSColor
    let addBgColor: NSColor
    let borderColor: NSColor
    let dimColor: NSColor

    static let minimal = ThemePalette(
        bgColor: NSColor(hex: "#FEF9C3")!,      // Pastel Butter
        surfaceColor: NSColor(hex: "#FEFCE8")!, // Soft Cream
        textColor: NSColor(hex: "#800020")!,    // Rich Burgundy
        accentColor: NSColor(hex: "#800020")!,  // Rich Burgundy
        addBgColor: NSColor(hex: "#800020")!,   // Rich Burgundy
        borderColor: NSColor.black,
        dimColor: NSColor(hex: "#595940")!      // Muted Olive
    )

    static let glass = ThemePalette(
        bgColor: NSColor(hex: "#090D16")!,      // Deep Midnight
        surfaceColor: NSColor(hex: "#151D2A")!, // Frosted Dark Glass Card Surface
        textColor: NSColor(hex: "#F1F5F9")!,    // Crystal White
        accentColor: NSColor(hex: "#6366F1")!,  // Electric Indigo
        addBgColor: NSColor(hex: "#10B981")!,   // Emerald Green
        borderColor: NSColor(hex: "#263346")!,  // Slate Glass Border
        dimColor: NSColor(hex: "#64748B")!      // Steel Slate
    )

    static let childish = ThemePalette(
        bgColor: NSColor(hex: "#FFE3F1")!,      // Cotton Candy Pink
        surfaceColor: NSColor(hex: "#FFF6FA")!, // Marshmallow Cream
        textColor: NSColor(hex: "#FF4FA0")!,    // Bubblegum Pink
        accentColor: NSColor(hex: "#FF4FA0")!,  // Bubblegum Pink
        addBgColor: NSColor(hex: "#FF4FA0")!,   // Bubblegum Pink
        borderColor: NSColor.black,
        dimColor: NSColor(hex: "#8C6B9E")!      // Dusty Lavender
    )
}

enum ThemePreset: String, CaseIterable {
    case minimal
    case glass
    case childish

    var name: String { rawValue.uppercased() }

    private var palette: ThemePalette {
        switch self {
        case .minimal:  return .minimal
        case .glass:    return .glass
        case .childish: return .childish
        }
    }

    var bgColor: NSColor      { palette.bgColor }
    var surfaceColor: NSColor { palette.surfaceColor }
    var textColor: NSColor    { palette.textColor }
    var accentColor: NSColor  { palette.accentColor }
    var addBgColor: NSColor   { palette.addBgColor }
    var borderColor: NSColor  { palette.borderColor }
    var dimColor: NSColor     { palette.dimColor }

    var borderWidth: CGFloat {
        switch self {
        case .minimal:  return 1.0
        case .glass:    return 1.0
        case .childish: return 2.0
        }
    }

    var cornerRadius: CGFloat { 0.0 }

    var fontDesign: NSFontDescriptor.SystemDesign {
        switch self {
        case .minimal:  return .default
        case .glass:    return .monospaced
        case .childish: return .rounded
        }
    }

    func font(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        if let descriptor = base.fontDescriptor.withDesign(fontDesign) {
            return NSFont(descriptor: descriptor, size: size) ?? base
        }
        return base
    }
}

var kBg: NSColor          { ThemeManager.shared.currentBgColor }
var kSurface: NSColor     { ThemeManager.shared.currentPreset.surfaceColor }
var kText: NSColor        { ThemeManager.shared.currentTextColor }
var kBlue: NSColor        { ThemeManager.shared.currentAccentColor }
var kAccent: NSColor      { ThemeManager.shared.currentAccentColor }
var kAddBg: NSColor       { ThemeManager.shared.currentPreset.addBgColor }
var kDim: NSColor         { ThemeManager.shared.currentPreset.dimColor }
var kBorder: NSColor      { ThemeManager.shared.currentPreset.borderColor }
var kRadius: CGFloat      { ThemeManager.shared.currentPreset.cornerRadius }
var kBorderWidth: CGFloat { ThemeManager.shared.currentPreset.borderWidth }

func dynamicFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
    ThemeManager.shared.resolveFont(size: size, weight: weight)
}

extension NSColor {
    convenience init?(hex: String) {
        var str = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if str.hasPrefix("#") { str.removeFirst() }
        guard str.count == 6, let val = UInt64(str, radix: 16) else { return nil }
        let r = CGFloat((val & 0xFF0000) >> 16) / 255.0
        let g = CGFloat((val & 0x00FF00) >> 8) / 255.0
        let b = CGFloat(val & 0x0000FF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: 1.0)
    }

    func toHex() -> String {
        guard let rgb = usingColorSpace(.sRGB) else { return "#FEF9C3" }
        let r = max(0, min(255, Int(round(rgb.redComponent * 255.0))))
        let g = max(0, min(255, Int(round(rgb.greenComponent * 255.0))))
        let b = max(0, min(255, Int(round(rgb.blueComponent * 255.0))))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

extension NSView {
    func updateThemeRecursively(preset: ThemePreset) {
        updateThemeRecursively(
            preset: preset,
            activeText: ThemeManager.shared.currentTextColor,
            dimColor: preset.dimColor
        )
    }

    private func updateThemeRecursively(preset: ThemePreset, activeText: NSColor, dimColor: NSColor) {
        if let tf = self as? NSTextField {
            if tf.tag == 99 {
                if tf.textColor != dimColor { tf.textColor = dimColor }
            } else if tf.tag == 100 {
                // Keep custom badge/card text color intact
            } else if tf.backgroundColor == .clear || tf.backgroundColor == nil {
                if tf.textColor != activeText { tf.textColor = activeText }
            }
            if let currentFont = tf.font {
                let name = currentFont.fontName.lowercased()
                let isBold = currentFont.fontDescriptor.symbolicTraits.contains(.bold)
                    || name.contains("bold") || name.contains("heavy") || name.contains("black")
                let weight: NSFont.Weight = isBold ? .bold : .regular
                let nextFont = dynamicFont(size: currentFont.pointSize, weight: weight)
                if tf.font != nextFont { tf.font = nextFont }
            }
            tf.cell?.usesSingleLineMode = true
            if let cell = tf.cell,
               cell.lineBreakMode != .byTruncatingHead && cell.lineBreakMode != .byTruncatingMiddle {
                cell.lineBreakMode = .byTruncatingTail
            }
        } else if let btn = self as? NSButton {
            if btn.tag != 100 && btn.contentTintColor != activeText {
                btn.contentTintColor = activeText
            }
            if let currentFont = btn.font {
                let name = currentFont.fontName.lowercased()
                let isBold = currentFont.fontDescriptor.symbolicTraits.contains(.bold) || name.contains("bold")
                let nextFont = dynamicFont(size: currentFont.pointSize, weight: isBold ? .bold : .medium)
                if btn.font != nextFont { btn.font = nextFont }
            }
        }
        for sub in subviews {
            sub.updateThemeRecursively(preset: preset, activeText: activeText, dimColor: dimColor)
        }
    }
}

extension NSImage {
    static func downsampledImage(at url: URL, targetSize: NSSize) -> NSImage? {
        guard targetSize.width > 0 && targetSize.height > 0 else { return nil }
        return autoreleasepool {
            let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let imageSource = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else {
                return nil
            }
            let maxDimension = max(1.0, ceil(max(targetSize.width, targetSize.height) * 2.0))
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDimension
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else {
                return nil
            }
            return NSImage(cgImage: thumbnail, size: targetSize)
        }
    }
}

class CenteredTextFieldCell: NSTextFieldCell {
    var opticalCapCenter: Bool = true

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        let raw = attributedStringValue
        guard raw.length > 0 else { return }

        let font = (raw.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
            ?? self.font
            ?? NSFont.systemFont(ofSize: 12)
        let color = (raw.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
            ?? self.textColor
            ?? .labelColor

        let para = NSMutableParagraphStyle()
        para.alignment = alignment
        para.lineBreakMode = lineBreakMode

        let styled = NSMutableAttributedString(attributedString: raw)
        let fullRange = NSRange(location: 0, length: styled.length)
        styled.addAttribute(.paragraphStyle, value: para, range: fullRange)
        styled.addAttribute(.foregroundColor, value: color, range: fullRange)
        styled.addAttribute(.font, value: font, range: fullRange)

        let textSize = styled.size()
        let y: CGFloat
        if opticalCapCenter {
            // Position uppercase/digit visual cap-height center directly on cellFrame.midY
            let visualMidFromTop = (font.ascender - font.capHeight) + (font.capHeight / 2.0)
            y = cellFrame.minY + (cellFrame.height / 2.0) - visualMidFromTop
        } else {
            y = cellFrame.minY + (cellFrame.height - textSize.height) / 2.0
        }

        let drawRect = NSRect(
            x: cellFrame.minX,
            y: round(y * 2.0) / 2.0,
            width: cellFrame.width,
            height: ceil(textSize.height) + 2.0
        )
        styled.draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

class MasterWidgetWindow: NSPanel {
    override var canBecomeKey: Bool  { true }
    override var canBecomeMain: Bool { false }
    var onOrderOut: (() -> Void)?

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        onOrderOut?()
    }
}

// MARK: - Color & Font Panel Delegates
class ColorPanelDelegate: NSObject {
    static let shared = ColorPanelDelegate()
    enum TargetColor { case text, bg, accent }
    private var currentTarget: TargetColor = .text

    func openColorWheel(for target: TargetColor, initialColor: NSColor) {
        currentTarget = target
        let panel = NSColorPanel.shared
        panel.color = initialColor
        panel.setTarget(self)
        panel.setAction(#selector(colorDidChange(_:)))
        panel.isContinuous = false
        panel.orderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func colorDidChange(_ sender: NSColorPanel) {
        let selectedColor = sender.color
        switch currentTarget {
        case .text:   ThemeManager.shared.customTextColor = selectedColor
        case .bg:     ThemeManager.shared.customBgColor = selectedColor
        case .accent: ThemeManager.shared.customAccentColor = selectedColor
        }
    }
}

class FontPanelDelegate: NSObject {
    static let shared = FontPanelDelegate()

    func openFontPicker() {
        let fontManager = NSFontManager.shared
        fontManager.target = self
        fontManager.action = #selector(changeFont(_:))
        let panel = fontManager.fontPanel(true)
        panel?.orderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func changeFont(_ sender: Any?) {
        guard let fontManager = sender as? NSFontManager else { return }
        let currentFont = dynamicFont(size: 12, weight: .regular)
        let selectedFont = fontManager.convert(currentFont)
        let fontName = selectedFont.fontName
        let familyName = selectedFont.familyName ?? fontName

        if !fontName.hasPrefix(".") && fontName != "System Font" && !familyName.hasPrefix(".") {
            ThemeManager.shared.customFontName = fontName
        }
    }
}

// MARK: - ThemeManager
final class ThemeManager {
    static let shared = ThemeManager()
    static let notifName = NSNotification.Name("com.user.CustomER.themeChanged")
    static let processOriginTag = String(ProcessInfo.processInfo.processIdentifier)

    private struct FontCacheKey: Hashable {
        let size: CGFloat
        let weight: CGFloat
    }

    private var _customTextColorHex: String?
    private var _customBgColorHex: String?
    private var _customAccentColorHex: String?
    private var _customTextColor: NSColor?
    private var _customBgColor: NSColor?
    private var _customAccentColor: NSColor?
    private var _customFontName: String?
    private var fontCache: [FontCacheKey: NSFont] = [:]
    private var lastFolderIconSignature: String?

    var currentPreset: ThemePreset = .minimal {
        didSet {
            guard currentPreset != oldValue else { return }
            fontCache.removeAll(keepingCapacity: true)
            UserDefaults.standard.set(currentPreset.rawValue, forKey: "current_theme_preset")
            notifyThemeChange()
        }
    }

    func cyclePreset() {
        let all = ThemePreset.allCases
        if let idx = all.firstIndex(of: currentPreset) {
            currentPreset = all[(idx + 1) % all.count]
        }
    }

    var customTextColor: NSColor? {
        get { _customTextColor }
        set {
            let hex = newValue?.toHex()
            guard hex != _customTextColorHex else { return }
            _customTextColorHex = hex
            _customTextColor = hex.flatMap { NSColor(hex: $0) }
            UserDefaults.standard.set(_customTextColorHex, forKey: "custom_text_color_hex")
            notifyThemeChange()
        }
    }

    var customBgColor: NSColor? {
        get { _customBgColor }
        set {
            let hex = newValue?.toHex()
            guard hex != _customBgColorHex else { return }
            _customBgColorHex = hex
            _customBgColor = hex.flatMap { NSColor(hex: $0) }
            UserDefaults.standard.set(_customBgColorHex, forKey: "custom_bg_color_hex")
            notifyThemeChange()
        }
    }

    var customAccentColor: NSColor? {
        get { _customAccentColor }
        set {
            let hex = newValue?.toHex()
            guard hex != _customAccentColorHex else { return }
            _customAccentColorHex = hex
            _customAccentColor = hex.flatMap { NSColor(hex: $0) }
            UserDefaults.standard.set(_customAccentColorHex, forKey: "custom_accent_color_hex")
            notifyThemeChange()
        }
    }

    var customFontName: String? {
        get { _customFontName }
        set {
            guard newValue != _customFontName else { return }
            _customFontName = newValue
            fontCache.removeAll(keepingCapacity: true)
            UserDefaults.standard.set(_customFontName, forKey: "custom_font_name")
            notifyThemeChange()
        }
    }

    var currentTextColor: NSColor   { _customTextColor ?? currentPreset.textColor }
    var currentBgColor: NSColor     { _customBgColor ?? currentPreset.bgColor }
    var currentAccentColor: NSColor { _customAccentColor ?? currentPreset.accentColor }

    private init() {
        if let raw = UserDefaults.standard.string(forKey: "current_theme_preset"), let p = ThemePreset(rawValue: raw) {
            currentPreset = p
        }
        _customTextColorHex = UserDefaults.standard.string(forKey: "custom_text_color_hex")
        _customBgColorHex = UserDefaults.standard.string(forKey: "custom_bg_color_hex")
        _customAccentColorHex = UserDefaults.standard.string(forKey: "custom_accent_color_hex")
        _customTextColor = _customTextColorHex.flatMap { NSColor(hex: $0) }
        _customBgColor = _customBgColorHex.flatMap { NSColor(hex: $0) }
        _customAccentColor = _customAccentColorHex.flatMap { NSColor(hex: $0) }
        _customFontName = UserDefaults.standard.string(forKey: "custom_font_name")
        lastFolderIconSignature = "\(currentBgColor.toHex())|\(currentAccentColor.toHex())"
    }

    func resolveFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let key = FontCacheKey(size: size, weight: weight.rawValue)
        if Thread.isMainThread, let cached = fontCache[key] {
            return cached
        }
        let resolved: NSFont
        if let customName = _customFontName,
           !customName.isEmpty,
           !customName.hasPrefix("."),
           !customName.contains("System Font") {
            let isBold = (weight == .bold || weight == .heavy || weight == .black || weight == .semibold)
            let fontTraits: NSFontTraitMask = isBold ? .boldFontMask : []

            if let font = NSFont(name: customName, size: size) {
                resolved = isBold ? NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) : font
            } else if let font = NSFontManager.shared.font(withFamily: customName, traits: fontTraits, weight: isBold ? 9 : 5, size: size) {
                resolved = font
            } else if let members = NSFontManager.shared.availableMembers(ofFontFamily: customName),
                      let firstMember = members.first,
                      let psName = firstMember[0] as? String,
                      let font = NSFont(name: psName, size: size) {
                resolved = isBold ? NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) : font
            } else {
                resolved = currentPreset.font(size: size, weight: weight)
            }
        } else {
            resolved = currentPreset.font(size: size, weight: weight)
        }
        if Thread.isMainThread {
            if fontCache.count > 96 { fontCache.removeAll(keepingCapacity: true) }
            fontCache[key] = resolved
        }
        return resolved
    }

    private var notifyDebounceWorkItem: DispatchWorkItem?
    private var folderIconDebounceWorkItem: DispatchWorkItem?

    func notifyThemeChange() {
        notifyDebounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard self != nil else { return }
            NotificationCenter.default.post(name: ThemeManager.notifName, object: nil)
            DistributedNotificationCenter.default().postNotificationName(
                ThemeManager.notifName,
                object: ThemeManager.processOriginTag,
                userInfo: nil,
                deliverImmediately: true
            )
        }
        notifyDebounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: item)

        let bg = currentBgColor
        let accent = currentAccentColor
        let signature = "\(bg.toHex())|\(accent.toHex())"
        guard signature != lastFolderIconSignature else { return }
        lastFolderIconSignature = signature

        folderIconDebounceWorkItem?.cancel()
        let iconItem = DispatchWorkItem {
            FolderIconManager.updateDesktopFolderIcons(bgColor: bg, accentColor: accent)
        }
        folderIconDebounceWorkItem = iconItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: iconItem)
    }

    func resetCustomStyles() {
        let hadCustom = _customTextColorHex != nil || _customBgColorHex != nil || _customAccentColorHex != nil || _customFontName != nil
        _customTextColorHex = nil
        _customBgColorHex = nil
        _customAccentColorHex = nil
        _customTextColor = nil
        _customBgColor = nil
        _customAccentColor = nil
        _customFontName = nil
        fontCache.removeAll(keepingCapacity: true)
        UserDefaults.standard.removeObject(forKey: "custom_text_color_hex")
        UserDefaults.standard.removeObject(forKey: "custom_bg_color_hex")
        UserDefaults.standard.removeObject(forKey: "custom_accent_color_hex")
        UserDefaults.standard.removeObject(forKey: "custom_font_name")
        if hadCustom {
            notifyThemeChange()
        }
    }
}

// MARK: - Desktop Folder Icon Tinter (Strictly Serialized on Main Thread + Zero-Overhead kqueue Watcher)
enum FolderIconManager {
    private static let appliedSignaturesKey = "folder_icon_applied_signatures"
    private static let iconPixelSize = 256 // Crisp 2x Retina at max Finder 128pt icon size; 16x less RAM than 1024px
    private static let drawScale: CGFloat = CGFloat(iconPixelSize) / 512.0

    private static var generation: Int = 0
    private static var isApplying: Bool = false
    private static var pendingQueue: [URL] = []
    private static var activeBg: NSColor = ThemeManager.shared.currentBgColor
    private static var activeAccent: NSColor = ThemeManager.shared.currentAccentColor
    private static var activeSignature: String = ""
    private static var knownFolderNames: Set<String> = []
    private static var appliedSignatures: [String: String] = {
        UserDefaults.standard.dictionary(forKey: appliedSignaturesKey) as? [String: String] ?? [:]
    }()
    private static var signaturesDirty: Bool = false

    // Shared template (tab + body + banner) rendered once per color batch and freed immediately on completion.
    private static var cachedTemplateSignature: String = ""
    private static var cachedTemplateImage: CGImage?

    private static let labelAttributes: [NSAttributedString.Key: Any] = {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        return [
            .font: NSFont.systemFont(ofSize: 42.0 * drawScale, weight: .black),
            .foregroundColor: NSColor.black,
            .paragraphStyle: paragraph
        ]
    }()

    private static var desktopWatchFD: Int32 = -1
    private static var desktopWatchSource: DispatchSourceFileSystemObject?
    private static var desktopWatchDebounce: DispatchWorkItem?

    private static func themeSignature(bgColor: NSColor, accentColor: NSColor) -> String {
        "\(bgColor.toHex())|\(accentColor.toHex())"
    }

    private static func hasCustomIconFile(at folderURL: URL) -> Bool {
        FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("Icon\r").path)
    }

    private static func listDesktopFolders() -> [URL] {
        let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        let keySet = Set(keys)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: desktop,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return files.filter { url in
            guard url.pathExtension.lowercased() != "app",
                  let vals = try? url.resourceValues(forKeys: keySet) else { return false }
            return vals.isDirectory == true && vals.isPackage != true && vals.isSymbolicLink != true
        }
    }

    private static func pruneSignatures(keeping currentNames: Set<String>) {
        let before = appliedSignatures.count
        appliedSignatures = appliedSignatures.filter { currentNames.contains($0.key) }
        if appliedSignatures.count != before {
            signaturesDirty = true
        }
    }

    private static func flushSignaturesIfNeeded() {
        guard signaturesDirty else { return }
        signaturesDirty = false
        UserDefaults.standard.set(appliedSignatures, forKey: appliedSignaturesKey)
    }

    static func updateDesktopFolderIcons(bgColor: NSColor, accentColor: NSColor = ThemeManager.shared.currentAccentColor) {
        DispatchQueue.main.async {
            generation += 1
            let myGen = generation
            activeBg = bgColor
            activeAccent = accentColor
            let sig = themeSignature(bgColor: bgColor, accentColor: accentColor)
            activeSignature = sig

            let folders = listDesktopFolders()
            let currentNames = Set(folders.map(\.lastPathComponent))
            knownFolderNames = currentNames
            pruneSignatures(keeping: currentNames)

            // Skip folders whose custom icon already matches the current theme signature.
            let staleFolders = folders.filter { url in
                appliedSignatures[url.lastPathComponent] != sig || !hasCustomIconFile(at: url)
            }

            pendingQueue = staleFolders
            isApplying = false
            if staleFolders.isEmpty {
                cachedTemplateImage = nil
                cachedTemplateSignature = ""
                flushSignaturesIfNeeded()
                return
            }
            drainNext(myGen: myGen)
        }
    }

    static func startWatchingDesktop() {
        DispatchQueue.main.async {
            guard desktopWatchSource == nil else { return }
            if knownFolderNames.isEmpty {
                knownFolderNames = Set(listDesktopFolders().map(\.lastPathComponent))
            }
            let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
            let fd = open(desktop.path, O_EVTONLY | O_CLOEXEC)
            guard fd >= 0 else { return }

            desktopWatchFD = fd
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            source.setEventHandler {
                scheduleDesktopDiffCheck()
            }
            source.setCancelHandler {
                close(fd)
                if desktopWatchFD == fd {
                    desktopWatchFD = -1
                }
            }
            desktopWatchSource = source
            source.resume()
        }
    }

    static func stopWatchingDesktop() {
        desktopWatchDebounce?.cancel()
        desktopWatchDebounce = nil
        desktopWatchSource?.cancel()
        desktopWatchSource = nil
        cachedTemplateImage = nil
        cachedTemplateSignature = ""
        flushSignaturesIfNeeded()
    }

    private static func scheduleDesktopDiffCheck() {
        desktopWatchDebounce?.cancel()
        let work = DispatchWorkItem {
            handleDesktopChange()
        }
        desktopWatchDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private static func handleDesktopChange() {
        let folders = listDesktopFolders()
        let currentNames = Set(folders.map(\.lastPathComponent))
        let added = folders.filter { !knownFolderNames.contains($0.lastPathComponent) }
        knownFolderNames = currentNames
        pruneSignatures(keeping: currentNames)

        guard !added.isEmpty else {
            flushSignaturesIfNeeded()
            return
        }

        if !isApplying {
            activeBg = ThemeManager.shared.currentBgColor
            activeAccent = ThemeManager.shared.currentAccentColor
            activeSignature = themeSignature(bgColor: activeBg, accentColor: activeAccent)
        }
        let existingPaths = Set(pendingQueue.map(\.path))
        for url in added where !existingPaths.contains(url.path) {
            if appliedSignatures[url.lastPathComponent] != activeSignature || !hasCustomIconFile(at: url) {
                pendingQueue.append(url)
            }
        }
        if !isApplying {
            if pendingQueue.isEmpty {
                flushSignaturesIfNeeded()
            } else {
                drainNext(myGen: generation)
            }
        }
    }

    // Apply one folder per run-loop hop on main thread inside autoreleasepool so
    // NSWorkspace.setIcon (Carbon Resource Manager) never races and temporary bitmaps free immediately.
    private static func drainNext(myGen: Int) {
        guard myGen == generation else { return }
        guard !pendingQueue.isEmpty else {
            isApplying = false
            cachedTemplateImage = nil
            cachedTemplateSignature = ""
            flushSignaturesIfNeeded()
            return
        }
        isApplying = true
        let url = pendingQueue.removeFirst()
        autoreleasepool {
            if FileManager.default.fileExists(atPath: url.path) {
                if let icon = generateFolderIcon(
                    folderName: url.lastPathComponent,
                    bgColor: activeBg,
                    accentColor: activeAccent,
                    signature: activeSignature
                ), NSWorkspace.shared.setIcon(icon, forFile: url.path, options: []) {
                    appliedSignatures[url.lastPathComponent] = activeSignature
                    signaturesDirty = true
                }
            }
        }
        if pendingQueue.isEmpty {
            isApplying = false
            cachedTemplateImage = nil
            cachedTemplateSignature = ""
            flushSignaturesIfNeeded()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                drainNext(myGen: myGen)
            }
        }
    }

    private static func makeBitmapRep() -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: iconPixelSize,
            pixelsHigh: iconPixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: iconPixelSize, height: iconPixelSize)
        return rep
    }

    private static func folderTemplateImage(bgColor: NSColor, accentColor: NSColor, signature: String) -> CGImage? {
        if cachedTemplateSignature == signature, let existing = cachedTemplateImage {
            return existing
        }
        guard let rep = makeBitmapRep(),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let s = drawScale

        let tabPath = NSBezierPath(
            roundedRect: NSRect(x: 72 * s, y: 310 * s, width: 180 * s, height: 90 * s),
            xRadius: 18 * s,
            yRadius: 18 * s
        )
        bgColor.setFill(); tabPath.fill()
        NSColor.black.setStroke(); tabPath.lineWidth = 10 * s; tabPath.stroke()

        let bodyPath = NSBezierPath(
            roundedRect: NSRect(x: 56 * s, y: 96 * s, width: 400 * s, height: 260 * s),
            xRadius: 28 * s,
            yRadius: 28 * s
        )
        bgColor.setFill(); bodyPath.fill()
        NSColor.black.setStroke(); bodyPath.lineWidth = 10 * s; bodyPath.stroke()

        let bannerPath = NSBezierPath(
            roundedRect: NSRect(x: 56 * s, y: 300 * s, width: 400 * s, height: 56 * s),
            xRadius: 14 * s,
            yRadius: 14 * s
        )
        accentColor.setFill(); bannerPath.fill()
        NSColor.black.setStroke(); bannerPath.lineWidth = 8 * s; bannerPath.stroke()

        NSGraphicsContext.restoreGraphicsState()
        let cg = rep.cgImage
        cachedTemplateImage = cg
        cachedTemplateSignature = signature
        return cg
    }

    private static func generateFolderIcon(
        folderName: String,
        bgColor: NSColor,
        accentColor: NSColor,
        signature: String
    ) -> NSImage? {
        guard let template = folderTemplateImage(bgColor: bgColor, accentColor: accentColor, signature: signature),
              let rep = makeBitmapRep(),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let fullRect = CGRect(x: 0, y: 0, width: iconPixelSize, height: iconPixelSize)
        ctx.cgContext.draw(template, in: fullRect)

        let s = drawScale
        folderName.draw(
            in: NSRect(x: 72 * s, y: 180 * s, width: 368 * s, height: 60 * s),
            withAttributes: labelAttributes
        )
        NSGraphicsContext.restoreGraphicsState()

        let img = NSImage(size: NSSize(width: iconPixelSize, height: iconPixelSize))
        img.addRepresentation(rep)
        return img
    }
}

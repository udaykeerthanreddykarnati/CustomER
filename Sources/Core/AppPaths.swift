import Darwin
import Foundation

// MARK: - Unified Application Storage & Atomic Writes
enum AppPaths {
    private static func baseAppSupportDir() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    static let appSupportDir: URL = {
        let dir = baseAppSupportDir().appendingPathComponent("CustomER", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static let legacyDir: URL = {
        baseAppSupportDir().appendingPathComponent("tututodoWidget", isDirectory: true)
    }()

    static func file(_ name: String) -> URL {
        appSupportDir.appendingPathComponent(name)
    }

    static func writeAtomically(_ data: Data, to url: URL, privatePermissions: Bool = false) {
        _ = tryWriteAtomically(data, to: url, privatePermissions: privatePermissions)
    }

    /// Writes `data` atomically and returns whether persistence succeeded.
    /// When `privatePermissions` is true, the staging file is created directly with mode 0600
    /// prior to atomic rename so secrets are never world-readable even briefly.
    static func tryWriteAtomically(_ data: Data, to url: URL, privatePermissions: Bool = false) -> Bool {
        let parent = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        } catch {
            return false
        }

        if !privatePermissions {
            do {
                try data.write(to: url, options: [.atomic])
                return true
            } catch {
                return false
            }
        }

        let tmpURL = parent.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = open(tmpURL.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }

        var writeOK = true
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var remaining = rawBuf.count
            var offset = 0
            while remaining > 0 {
                let written = write(fd, base.advanced(by: offset), remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    writeOK = false
                    break
                }
                offset += written
                remaining -= written
            }
        }

        let closeOK = (close(fd) == 0)
        guard writeOK && closeOK else {
            unlink(tmpURL.path)
            return false
        }

        if rename(tmpURL.path, url.path) != 0 {
            unlink(tmpURL.path)
            return false
        }
        return true
    }

    /// One-time seamless migration of data files from the legacy `tututodoWidget` folder.
    /// Copies missing files or newer versions without deleting the legacy backup.
    static func migrateLegacyDataIfNeeded() {
        let marker = appSupportDir.appendingPathComponent(".migrated_v2")
        let fm = FileManager.default
        guard !fm.fileExists(atPath: marker.path), fm.fileExists(atPath: legacyDir.path) else { return }

        let knownFiles = [
            "reminders.json",
            "recurring_habits.json",
            "calendar_events.json",
            "positions.json"
        ]

        for name in knownFiles {
            let src = legacyDir.appendingPathComponent(name)
            let dst = appSupportDir.appendingPathComponent(name)
            guard fm.fileExists(atPath: src.path) else { continue }

            var shouldCopy = !fm.fileExists(atPath: dst.path)
            if !shouldCopy,
               let srcAttr = try? fm.attributesOfItem(atPath: src.path),
               let dstAttr = try? fm.attributesOfItem(atPath: dst.path),
               let srcDate = srcAttr[.modificationDate] as? Date,
               let dstDate = dstAttr[.modificationDate] as? Date,
               srcDate > dstDate {
                shouldCopy = true
            }

            if shouldCopy, let data = try? Data(contentsOf: src) {
                writeAtomically(data, to: dst)
            }
        }

        writeAtomically(Data("ok".utf8), to: marker)
    }
}

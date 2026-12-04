import AppKit
import Foundation

// MARK: - Guarded Media App Scripting (Never Relaunches a Quit App)
/// True only if the app is currently running and not already terminated.
func isAppRunning(_ bundleID: String) -> Bool {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains { !$0.isTerminated }
}

/// Runs AppleScript against a media app ONLY if it is running.
/// A plain `tell application "X"` silently relaunches X if it has quit (or is in the middle of quitting),
/// which made Spotify / Music impossible to close. The `is running` check happens inside the same
/// script, right before the Apple Event is sent, so the race window is effectively closed.
func runGuardedAppScript(bundleID: String, appName: String, body: String, fallback: String = "OFFLINE") -> String {
    guard isAppRunning(bundleID) else { return fallback }
    let sc = """
    if application id "\(bundleID)" is running then
        tell application "\(appName)"
            \(body)
        end tell
    end if
    return "\(fallback)"
    """
    return runScript(sc)
}

// MARK: - Spotify Artwork Resolver (Public oEmbed, Zero AppleScript)
enum SpotifyArtworkResolver {
    private static let stateQueue = DispatchQueue(label: "com.customER.spotify.oembed")
    private static let maxCacheEntries = 128
    private static var cache: [String: String] = [:]
    private static var cacheOrder: [String] = []
    private static var inFlight: [String: [(String?) -> Void]] = [:]

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 8.0
        cfg.timeoutIntervalForResource = 10.0
        return URLSession(configuration: cfg)
    }()

    /// Resolves album art for a `spotify:track:<id>` URI without talking to the Spotify app.
    static func resolve(trackURI: String, completion: @escaping (String?) -> Void) {
        let parts = trackURI.split(separator: ":")
        guard parts.count >= 3, parts[1] == "track" else {
            deliver(nil, to: completion)
            return
        }
        let rawId = parts[2].split(separator: "?").first.map(String.init) ?? ""
        guard !rawId.isEmpty, rawId.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            deliver(nil, to: completion)
            return
        }

        enum LookupResult {
            case cached(String)
            case joinedInFlight
            case startFetch
        }

        let lookup: LookupResult = stateQueue.sync {
            if let hit = cache[rawId] {
                return .cached(hit)
            }
            if inFlight[rawId] != nil {
                inFlight[rawId]?.append(completion)
                return .joinedInFlight
            }
            inFlight[rawId] = [completion]
            return .startFetch
        }

        switch lookup {
        case .cached(let thumb):
            deliver(thumb, to: completion)
            return
        case .joinedInFlight:
            return
        case .startFetch:
            break
        }

        guard let url = URL(string: "https://open.spotify.com/oembed?url=https://open.spotify.com/track/\(rawId)") else {
            finish(id: rawId, thumb: nil)
            return
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8.0)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        session.dataTask(with: req) { data, response, error in
            var thumb: String?
            if error == nil,
               let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let data = data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                thumb = obj["thumbnail_url"] as? String
            }
            finish(id: rawId, thumb: thumb)
        }.resume()
    }

    private static func finish(id: String, thumb: String?) {
        let callbacks: [(String?) -> Void] = stateQueue.sync {
            if let t = thumb {
                if cache[id] == nil {
                    cacheOrder.append(id)
                }
                cache[id] = t
                while cacheOrder.count > maxCacheEntries {
                    let oldest = cacheOrder.removeFirst()
                    cache.removeValue(forKey: oldest)
                }
            }
            return inFlight.removeValue(forKey: id) ?? []
        }
        DispatchQueue.main.async {
            for cb in callbacks { cb(thumb) }
        }
    }

    private static func deliver(_ value: String?, to completion: @escaping (String?) -> Void) {
        if Thread.isMainThread {
            completion(value)
        } else {
            DispatchQueue.main.async { completion(value) }
        }
    }
}

// MARK: - AppleScript, Shell & Safe KVC Helpers
func runScript(_ code: String) -> String {
    autoreleasepool {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", code]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        defer { try? pipe.fileHandleForReading.close() }
        do {
            try proc.run()
            let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        } catch {
            return ""
        }
    }
}

func shellRun(_ command: String) -> String {
    autoreleasepool {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-c", "export PATH=\"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH\"; \(command)"]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = pipe
        proc.standardError = pipe
        defer { try? pipe.fileHandleForReading.close() }
        do {
            try proc.run()
            let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }
}

extension NSObject {
    func safeValue(forKey key: String) -> Any? {
        guard class_getProperty(type(of: self), key) != nil else { return nil }
        return self.value(forKey: key)
    }
}

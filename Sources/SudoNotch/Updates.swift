import AppKit
import Combine

/// Asks GitHub whether there is a newer release and, unless that's switched off, installs it in the background.
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum State: Equatable {
        case idle, checking, upToDate
        case available(String)   // the newer version number
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/HenryDaSaviour/SudoNotch/releases/latest")!
    /// Fixed address: nothing from the server's answer is ever opened.
    static let downloadPage = URL(string: "https://github.com/HenryDaSaviour/SudoNotch/releases/latest")!

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var availableVersion: String? {
        if case .available(let v) = state { return v }
        return nil
    }

    /// Says whether now is a good moment to restart (nothing open, nothing running that a restart would cut short).
    var canRestart: () -> Bool = { false }

    private var timer: Timer?
    private var announced: String?
    private var onNew: (String) -> Void = { _ in }
    private var preparing = false
    private var staged: (app: URL, version: String)?
    private var restartTimer: Timer?

    /// Compares dotted version numbers part by part, so 1.10.0 is newer than 1.9.0.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.drop(while: { $0 == "v" }).split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        }
        var a = parts(candidate), b = parts(current)
        while a.count < b.count { a.append(0) }
        while b.count < a.count { b.append(0) }
        return b.lexicographicallyPrecedes(a)
    }

    /// Checks shortly after launch and then every few hours. `onNew` runs once per new version,
    /// and only when the app can't install that version by itself.
    func startAutomatic(onNew: @escaping (String) -> Void) {
        self.onNew = onNew
        let run = { [weak self] in
            guard let self, AppSettings.shared.checkForUpdates else { return }
            check { [weak self] in
                guard let self, let v = availableVersion else { return }
                if canSelfInstall { prepare(v) } else { announce(v) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: run)
        let t = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in run() }
        t.tolerance = 600
        timer = t
    }

    private func announce(_ version: String) {
        guard version != announced else { return }
        announced = version
        onNew(version)
    }

    // MARK: Installing

    /// Only an installed copy in a folder we may write to. Anything else gets the Download button.
    private var canSelfInstall: Bool {
        let bundle = Bundle.main.bundleURL
        let fm = FileManager.default
        return LoginItem.runsFromInstalledLocation && bundle.pathExtension == "app"
            && fm.isWritableFile(atPath: bundle.path)
            && fm.isWritableFile(atPath: bundle.deletingLastPathComponent().path)
    }

    private func prepare(_ version: String) {
        guard !preparing, staged?.version != version else { return }
        preparing = true
        let target = Bundle.main.bundleURL
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Result { try SelfUpdate.prepare(version: version, replacing: target) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.preparing = false
                switch result {
                case .success(let app):
                    if let old = self.staged { SelfUpdate.discard(old.app) }
                    self.staged = (app, version)
                    self.waitForQuietMoment()
                case .failure(let error):
                    NSLog("SudoNotch: couldn't install update \(version): \(error)")
                    self.announce(version)
                }
            }
        }
    }

    private func waitForQuietMoment() {
        guard restartTimer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.installIfQuiet() }
        t.tolerance = 5
        restartTimer = t
    }

    private func installIfQuiet() {
        guard let staged, AppSettings.shared.checkForUpdates, canRestart() else { return }
        restartTimer?.invalidate(); restartTimer = nil
        self.staged = nil
        let target = Bundle.main.bundleURL
        do {
            // Someone may have updated by hand while we waited; never put an older version over a newer one.
            guard let onDisk = SelfUpdate.versionOf(target), Self.isNewer(staged.version, than: onDisk) else {
                SelfUpdate.discard(staged.app); return
            }
            try SelfUpdate.verify(staged.app, version: staged.version)
            try SelfUpdate.swap(staged.app, into: target)
        } catch {
            NSLog("SudoNotch: couldn't install update \(staged.version): \(error)")
            SelfUpdate.discard(staged.app)
            announce(staged.version)
            return
        }
        NSLog("SudoNotch: updated to \(staged.version), restarting")
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", #"while /bin/kill -0 "$1" 2>/dev/null; do sleep 0.2; done; /usr/bin/open "$2""#,
                              "sh", String(getpid()), target.path]
        relaunch.standardOutput = FileHandle.nullDevice; relaunch.standardError = FileHandle.nullDevice
        do { try relaunch.run() } catch { NSLog("SudoNotch: couldn't schedule the restart: \(error)"); return }
        NSApp.terminate(nil)
    }

    // MARK: Checking

    /// Call on the main thread; `state` and `done` are delivered there too.
    func check(current: String = UpdateChecker.currentVersion, from url: URL = UpdateChecker.latestReleaseAPI,
               done: @escaping () -> Void = {}) {
        guard state != .checking else { return }
        state = .checking
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SudoNotch", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let result = Self.evaluate(data: data, status: (response as? HTTPURLResponse)?.statusCode, error: error, current: current)
            DispatchQueue.main.async { self?.state = result; done() }
        }.resume()
    }

    /// The "Check now" button: checks, and starts the background install if there is something to install.
    func checkNow() {
        check { [weak self] in
            guard let self, let v = availableVersion, AppSettings.shared.checkForUpdates, canSelfInstall else { return }
            prepare(v)
        }
    }

    static func evaluate(data: Data?, status: Int?, error: Error?, current: String) -> State {
        if let error { return .failed(error.localizedDescription) }
        guard status == 200, let data else { return .failed("GitHub answered \(status.map(String.init) ?? "nothing")") }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else { return .failed("GitHub's answer had no version number") }
        let latest = String(tag.drop(while: { $0 == "v" }))
        return isNewer(latest, than: current) ? .available(latest) : .upToDate
    }
}

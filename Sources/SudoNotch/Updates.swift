import AppKit
import Combine

/// Asks GitHub whether there is a newer release. It only tells you; downloading and installing stay in your hands.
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

    private var timer: Timer?
    private var announced: String?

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

    /// Checks shortly after launch and then every few hours. `onNew` runs once per new version.
    func startAutomatic(onNew: @escaping (String) -> Void) {
        let run = { [weak self] in
            guard let self, AppSettings.shared.checkForUpdates else { return }
            check { [weak self] in
                guard let self, let v = availableVersion, v != announced else { return }
                announced = v
                onNew(v)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: run)
        let t = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in run() }
        t.tolerance = 600
        timer = t
    }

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

    static func evaluate(data: Data?, status: Int?, error: Error?, current: String) -> State {
        if let error { return .failed(error.localizedDescription) }
        guard status == 200, let data else { return .failed("GitHub answered \(status.map(String.init) ?? "nothing")") }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else { return .failed("GitHub's answer had no version number") }
        let latest = String(tag.drop(while: { $0 == "v" }))
        return isNewer(latest, than: current) ? .available(latest) : .upToDate
    }
}

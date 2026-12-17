import Foundation
import Security

/// Downloads a release, checks that it really is SudoNotch from us, and swaps it in for the installed app.
/// Nothing here touches the UI; `UpdateChecker` decides when to call it.
enum SelfUpdate {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ d: String) { description = d }
    }

    static let bundleID = "dev.anvay.sudonotch"
    static let teamID = "422YM3X2RJ"

    /// Built from the version number alone: no address from the server's answer is ever downloaded from.
    static func dmgURL(for version: String) throws -> URL {
        guard version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else {
            throw Failure("\(version) isn't a version number")
        }
        return URL(string: "https://github.com/HenryDaSaviour/SudoNotch/releases/download/v\(version)/SudoNotch.dmg")!
    }

    /// Downloads `version` and leaves a verified copy of the app in a temporary folder on the same disk as `target`.
    /// Blocks, so call it off the main thread.
    static func prepare(version: String, replacing target: URL) throws -> URL {
        let fm = FileManager.default
        let url = try dmgURL(for: version)
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        do {
            let dmg = work.appendingPathComponent("SudoNotch.dmg")
            try download(url, to: dmg)
            let mount = work.appendingPathComponent("mount", isDirectory: true)
            try fm.createDirectory(at: mount, withIntermediateDirectories: false)
            try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
            let staged = work.appendingPathComponent("SudoNotch.app", isDirectory: true)
            do {
                defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
                try run("/usr/bin/ditto", [mount.appendingPathComponent("SudoNotch.app").path, staged.path])
            }
            try? fm.removeItem(at: dmg)
            try verify(staged, version: version)
            return staged
        } catch {
            try? fm.removeItem(at: work)
            throw error
        }
    }

    /// Throws unless `app` is an intact, notarized SudoNotch of exactly `version`, signed with our Developer ID.
    static func verify(_ app: URL, version: String) throws {
        var code: SecStaticCode?
        var status = SecStaticCodeCreateWithPath(app as CFURL, [], &code)
        guard status == errSecSuccess, let code else { throw Failure("can't read the app's signature (\(status))") }
        let rule = """
        anchor apple generic and identifier "\(bundleID)" \
        and certificate 1[field.1.2.840.113635.100.6.2.6] exists \
        and certificate leaf[field.1.2.840.113635.100.6.1.13] exists \
        and certificate leaf[subject.OU] = "\(teamID)"
        """
        var requirement: SecRequirement?
        status = SecRequirementCreateWithString(rule as CFString, [], &requirement)
        guard status == errSecSuccess, let requirement else { throw Failure("bad signing rule (\(status))") }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        status = SecStaticCodeCheckValidity(code, flags, requirement)
        guard status == errSecSuccess else { throw Failure("not signed by us, or changed after signing (\(status))") }
        do { try run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path]) }
        catch { throw Failure("Gatekeeper doesn't accept it: \(error)") }
        let found = versionOf(app)
        guard found == version else { throw Failure("expected version \(version), the app says \(found ?? "nothing")") }
    }

    static func versionOf(_ app: URL) -> String? {
        // Read from disk each time: `Bundle` caches, and this path's contents change under it.
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return plist["CFBundleShortVersionString"] as? String
    }

    /// Puts the verified app where the old one is, in one step.
    static func swap(_ staged: URL, into target: URL) throws {
        _ = try FileManager.default.replaceItemAt(target, withItemAt: staged)
        discard(staged)
    }

    static func discard(_ staged: URL) {
        try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
    }

    private static func download(_ url: URL, to file: URL) throws {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("SudoNotch", forHTTPHeaderField: "User-Agent")
        let done = DispatchSemaphore(value: 0)
        var failure: Error?
        URLSession.shared.downloadTask(with: request) { temp, response, error in
            defer { done.signal() }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error { failure = error }
            else if code != 200 { failure = Failure("download answered \(code)") }
            else if let temp {
                do { try FileManager.default.moveItem(at: temp, to: file) } catch { failure = error }
            }
        }.resume()
        done.wait()
        if let failure { throw failure }
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Failure("\(URL(fileURLWithPath: tool).lastPathComponent) exited with \(p.terminationStatus)") }
        return 0
    }
}

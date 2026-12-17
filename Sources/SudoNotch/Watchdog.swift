import Foundation

/// Restarts SudoNotch if its main thread stops responding (macOS lists menu-bar-only apps in neither the Dock nor the
/// Force Quit window, so a frozen notch would otherwise have to be killed from Activity Monitor).
/// Before it exits it saves a stack sample of itself to ~/Library/Application Support/SudoNotch/hang-sample.txt,
/// so the cause of the freeze can be found afterwards.
enum Watchdog {
    private static let lock = NSLock()
    private static var pongs = 0
    private static let launched = ProcessInfo.processInfo.systemUptime
    /// How long the main thread may stay stuck before we give up on it.
    static var limit: TimeInterval = 20

    static func start() {
        _ = launched   // static lets are lazy: read it now so it records the launch time, not the time of the freeze
        let t = Thread {
            let ping = { DispatchQueue.main.async { lock.lock(); pongs += 1; lock.unlock() } }
            var seen = 0
            var stalled: TimeInterval = 0
            var last = ProcessInfo.processInfo.systemUptime
            ping()
            while true {
                Thread.sleep(forTimeInterval: 2)
                let now = ProcessInfo.processInfo.systemUptime
                lock.lock(); let answered = pongs != seen; seen = pongs; lock.unlock()
                if answered {
                    stalled = 0
                    ping()
                } else {
                    // Never count more than one round at a time. If the Mac slept, hibernated or paused the app, this thread
                    // wasn't running either, and that gap says nothing about whether the main thread is stuck.
                    stalled += min(now - last, 3)
                }
                last = now
                if stalled > limit { recover(stalledFor: stalled) }
            }
        }
        t.name = "sudonotch.watchdog"
        t.qualityOfService = .utility
        t.start()
    }

    private static func recover(stalledFor: TimeInterval) {
        NSLog("SudoNotch: main thread stuck for \(Int(stalledFor))s, restarting")
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SudoNotch")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sample = Process()
        sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        sample.arguments = [String(getpid()), "2", "-file", dir.appendingPathComponent("hang-sample.txt").path]
        sample.standardOutput = FileHandle.nullDevice; sample.standardError = FileHandle.nullDevice
        if (try? sample.run()) != nil { sample.waitUntilExit() }
        // Start again a moment after we're gone (not if we froze right at startup, to avoid a restart loop).
        if ProcessInfo.processInfo.systemUptime - launched > 60 {
            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.arguments = ["-c", "sleep 2; /usr/bin/open \"\(Bundle.main.bundlePath)\""]
            relaunch.standardOutput = FileHandle.nullDevice; relaunch.standardError = FileHandle.nullDevice
            try? relaunch.run()
        }
        exit(0)
    }
}

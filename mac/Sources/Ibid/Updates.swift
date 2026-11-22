import AppKit

/// New versions (Settings → Updates). The server asks GitHub; what happens next is the setting:
/// ask (a note with Update Now), download (fetched first, then Restart to Update), auto (fetched, then installed
/// once Ibid. has sat in the background with nothing running for 10 minutes, or as it quits).
extension AppModel {
    static let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

    /// The check that runs when Ibid. opens and every few hours (it asks GitHub at most once a day unless `manual`).
    func watchUpdates() {
        Task {
            try? await Task.sleep(for: .seconds(20))   // let the window and the server settle first
            while !Task.isCancelled {
                let last = UserDefaults.standard.double(forKey: "lastUpdateCheck")
                if Date().timeIntervalSince1970 - last > 23 * 3600 { await checkUpdates(manual: false) }
                await installIfIdle()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// Help → Check for Updates… (manual: always asks GitHub and always answers) or the daily check.
    func checkUpdates(manual: Bool) async {
        guard let api else { return }
        guard let u = try? await api.json("/api/update?force=\(manual)&app=\(Self.appVersion)") as? [String: Any] else {
            if manual { notify("Couldn't reach Ibid.'s server to check for updates.", .warn) }
            return
        }
        if !manual && (u["check_daily"] as? Bool) == false { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")
        if let err = u["error"] as? String {
            if manual { notify(err, .warn) }
            return
        }
        let latest = u["latest"] as? String ?? "", current = u["current"] as? String ?? Self.appVersion
        guard u["newer"] as? Bool == true, !latest.isEmpty else {
            if manual { notify("Ibid. \(current) is up to date.", .ok) }
            return
        }
        if !manual && announcedUpdate == latest { return }   // one note per version, unless asked
        announcedUpdate = latest
        let mode = u["mode"] as? String ?? "ask"
        if mode == "ask" {
            notify("Ibid. \(latest) is out (you have \(current)).", .info,
                   action: ("Update Now", { Task { await self.installUpdate() } }), sticky: true)
            return
        }
        // download / auto: fetch first, quietly.
        guard (try? await api.call("/api/update/download", body: ["version": latest])) != nil else {
            notify("Ibid. \(latest) is out, but the download failed: see Settings → Activity.", .warn,
                   action: ("Update Now", { Task { await self.installUpdate() } }), sticky: true)
            return
        }
        if mode == "auto" {
            updateReady = latest
            if manual { notify("Ibid. \(latest) is downloaded. It installs when Ibid. is idle or when you quit.", .ok,
                               action: ("Restart Now", { Task { await self.installUpdate() } })) }
        } else {
            notify("Ibid. \(latest) is downloaded.", .info,
                   action: ("Restart to Update", { Task { await self.installUpdate() } }), sticky: true)
        }
    }

    /// Hands over to `ibid update`, which quits Ibid., installs the new version and opens it again.
    func installUpdate(reopen: Bool = true, background: Bool = false) async {
        guard let api else { return }
        if unsavedSettings > 0 {   // the update quits Ibid.: settle unsaved settings first
            leaveSettings(then: { Task { await self.installUpdate(reopen: reopen, background: background) } })
            return
        }
        savePads()
        do {
            _ = try await api.call("/api/update/install", body: ["version": updateReady ?? announcedUpdate ?? "", "reopen": reopen, "background": background])
            updateReady = nil
            if reopen { notify("Updating Ibid.: it closes and opens again by itself in a minute or two.", .info, action: nil, sticky: true) }
        } catch { fail(error) }
    }

    /// Install it by itself: true when a downloaded update should be installed as Ibid. quits.
    var installOnQuit: Bool { updateReady != nil }

    /// Install it by itself, while Ibid. is in the background: after 10 quiet minutes with nothing running.
    func installIfIdle() async {
        guard updateReady != nil else { return }
        if NSApp.isActive || busy || jobRunning || unsavedSettings > 0 { backgroundSince = nil; return }
        let since = backgroundSince ?? Date()
        backgroundSince = since
        if Date().timeIntervalSince(since) >= 600 { await installUpdate(reopen: true, background: true) }
    }
}

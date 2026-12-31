import AppKit

/// New versions: the server asks GitHub, and a newer one is a note with Update. Nothing installs by itself (0.44.80).
extension AppModel {
    static let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

    /// The check that runs when Hoopoe opens and every few hours (it asks GitHub at most once a day unless `manual`).
    func watchUpdates() {
        Task {
            try? await Task.sleep(for: .seconds(20))   // let the window and the server settle first
            while !Task.isCancelled {
                let last = UserDefaults.standard.double(forKey: "lastUpdateCheck")
                if Date().timeIntervalSince1970 - last > 23 * 3600 { await checkUpdates(manual: false) }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// Help → Check for Updates… (manual: always asks GitHub and always answers) or the daily check.
    func checkUpdates(manual: Bool) async {
        guard let api else { return }
        guard let u = try? await api.json("/api/update?force=\(manual)&app=\(Self.appVersion)") as? [String: Any] else {
            if manual { notify("Can't reach Hoopoe's server", .warn) }
            return
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")
        if u["error"] is String {   // what GitHub said is in Help → Activity Log
            if manual { notify("Can't check for updates", .warn, action: ("Show Log", { [weak self] in self?.showActivityLog() })) }
            return
        }
        let latest = u["latest"] as? String ?? "", current = u["current"] as? String ?? Self.appVersion
        guard u["newer"] as? Bool == true, !latest.isEmpty else {
            if manual { notify("Hoopoe \(current) is up to date", .ok) }
            return
        }
        if !manual && announcedUpdate == latest { return }   // one note per version, unless asked
        announcedUpdate = latest
        notify("Hoopoe \(latest) is out", .info, action: ("Update", { Task { await self.installUpdate() } }), sticky: true)
    }

    /// Hands over to `hoopoe update`, which quits Hoopoe, installs the new version and opens it again.
    func installUpdate() async {
        guard let api else { return }
        // `hoopoe update` won't cut a Corpus update short: it would stop there, saying so only in its log.
        if jobRunning { notify("The Corpus is updating: update Hoopoe after it", .warn); return }
        do {
            _ = try await api.call("/api/update/install", body: ["version": announcedUpdate ?? ""])
            notify("Updating: Hoopoe reopens in a minute or two", .info, action: nil, sticky: true)
        } catch { fail(error) }
    }
}

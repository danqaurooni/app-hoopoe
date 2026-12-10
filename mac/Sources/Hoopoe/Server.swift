import Foundation

/// Where the running server is: `hoopoe serve` writes this file (port and key) when it starts.
struct ServerInfo: Decodable {
    let port: Int
    let token: String
    let pid: Int?
}

enum HoopoeError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let m): return m }
    }
}

/// Finds Hoopoe's local server, or starts one, and stops it on quit if this app started it.
@MainActor
final class ServerManager {
    static let shared = ServerManager()
    static let infoURL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/hoopoe/server.json")
    private var process: Process?

    func connect() async throws -> ServerInfo {
        if let info = readInfo(), await alive(info) { return info }
        try launch()
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(500))
            if let info = readInfo(), await alive(info) { return info }
            if let p = process, !p.isRunning {
                throw HoopoeError.message("Hoopoe's server stopped while starting. Its log is in ~/Library/Logs/Hoopoe-server.log.")
            }
        }
        throw HoopoeError.message("Hoopoe's server didn't start. Run `hoopoe serve` in Terminal to see why.")
    }

    func readInfo() -> ServerInfo? {
        // A server still running earlier code wrote it under its own name: Hodhod's (0.28–0.32) or Ibid.'s.
        let home = FileManager.default.homeDirectoryForCurrentUser
        let olds = [".config/hodhod/server.json", ".config/ibid/server.json"].map { home.appending(path: $0) }
        guard let data = ([Self.infoURL] + olds).lazy.compactMap({ try? Data(contentsOf: $0) }).first else { return nil }
        return try? JSONDecoder().decode(ServerInfo.self, from: data)
    }

    func alive(_ info: ServerInfo) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(info.port)/api/status") else { return false }
        var req = URLRequest(url: url)
        req.setValue(info.token, forHTTPHeaderField: "X-Hoopoe-Token")
        req.setValue(info.token, forHTTPHeaderField: "X-Hodhod-Token")   // a server still running Hodhod's code
        req.timeoutInterval = 4
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }

    private func launch() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        // hoopoe, or its earlier names (installed beside it): hodhod, ibid
        let candidates = ["\(home)/.local/bin/hoopoe", "\(home)/.local/bin/hodhod", "\(home)/.local/bin/ibid", "/opt/homebrew/bin/ibid", "/usr/local/bin/ibid"]
        guard let exe = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw HoopoeError.message("Couldn't find the hoopoe command. Run Hoopoe's install.sh first.")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = ["serve", "--no-browser"]
        // An app started from the Dock has a bare PATH; Claude Code, uv and Homebrew tools live here.
        var env = ProcessInfo.processInfo.environment
        let extra = ["\(home)/.local/bin", "\(home)/.claude/local", "\(home)/.npm-global/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        env["PATH"] = (extra + [env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
        p.environment = env
        let log = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Hoopoe-server.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: log) {
            p.standardOutput = handle
            p.standardError = handle
        }
        try p.run()
        process = p
    }

    func stopIfOurs() {
        if let p = process, p.isRunning { p.terminate() }
    }
}

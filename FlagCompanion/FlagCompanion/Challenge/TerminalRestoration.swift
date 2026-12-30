import Foundation
import LogStore

/// Only layout and references live in preferences. Recorded content stays in JSONL.
nonisolated struct TerminalLayout: Codable, Sendable {
    struct Tab: Codable, Sendable {
        let name: String
        let paused: Bool
        let logs: [String]
        let directory: URL?
    }

    let tabs: [Tab]
    let selected: Int

    static func key(_ folder: URL) -> String {
        "terminal.layout.v1." + folder.standardizedFileURL.path
    }

    static func load(_ folder: URL, from defaults: UserDefaults) -> Self? {
        guard let data = defaults.data(forKey: key(folder)) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save(_ folder: URL, to defaults: UserDefaults) {
        if tabs.isEmpty {
            defaults.removeObject(forKey: Self.key(folder))
        } else if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.key(folder))
        }
    }

    static func localDirectory(_ url: URL?, under root: URL) -> URL? {
        guard let url, url.isFileURL else { return nil }
        let path = url.standardizedFileURL.resolvingSymlinksInPath()
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        guard path.path.hasPrefix(base.path + "/"),
              (try? path.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        else { return nil }
        return path
    }
}

nonisolated struct RestoredTerminals: Sendable {
    let layout: TerminalLayout
    let history: [String]

    init(layout: TerminalLayout, folder: URL) {
        self.layout = layout
        let logs = folder.appending(path: "logs", directoryHint: .isDirectory)
        history = layout.tabs.map { Self.transcript($0.logs, in: logs) }
    }

    // Bound both disk reads and the text sent to each emulator, even for long sessions.
    private static func transcript(_ names: [String], in folder: URL) -> String {
        var remaining = 512 * 1024
        var parts: [String] = []
        let limit = 64 * 1024
        var count = 0
        for name in names.suffix(32).reversed() {
            guard remaining > 0, count < limit else { break }
            guard name.hasPrefix("t"), name.hasSuffix(".jsonl"), !name.contains("/") else { continue }
            let file = folder.appending(path: name)
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let handle = try? FileHandle(forReadingFrom: file) else { continue }
            defer { try? handle.close() }
            guard let size = try? handle.seekToEnd() else { continue }
            let length = min(UInt64(remaining), size)
            guard length > 0, (try? handle.seek(toOffset: size - length)) != nil,
                  let data = try? handle.read(upToCount: Int(length)) else { continue }
            remaining -= data.count
            var text = ""
            for row in data.split(separator: 10) {
                guard let line = try? LogLine.decode(String(decoding: row, as: UTF8.self)) else { continue }
                switch line.event {
                case .commandStart(_, let command, _):
                    if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
                    text += "$ " + command + "\n"
                case .rawChunk(_, let output), .commandEnd(_, _, let output, _, _, _):
                    text += output
                case .outputOmitted: text += "\n[output omitted]\n"
                case .untracked: text += "\n[alternate screen not recorded]\n"
                default: break
                }
            }
            if !text.isEmpty {
                parts.append(text)
                count += text.utf8.count
            }
        }
        return String(decoding: parts.reversed().joined(separator: "\n").utf8.suffix(limit), as: UTF8.self)
    }
}

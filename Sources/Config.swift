import Foundation

/// Configuration lue dans ~/.config/dactylo/config.json :
/// { "api_key": "sk-ant-...", "model": "claude-haiku-5-5", "log_text": false }
struct Config {
    static let shared = Config.load()

    let apiKey: String?
    let model: String
    /// Si vrai, le texte tapé et corrigé est écrit dans le log (utile pour régler le prompt).
    let logText: Bool
    /// Délai max d'attente de la correction avant d'insérer le texte brut.
    let timeout: TimeInterval
    /// En dessous de ce nombre de caractères (espaces de bord exclus), pas de correction.
    let minChars: Int
    /// Affiche la correction au fil de l'eau (streaming) au lieu d'attendre la réponse complète.
    let stream: Bool
    /// Délai sans frappe (ms) au bout duquel les mots terminés sont corrigés. 0 = désactivé.
    let pauseMs: Int

    static var path: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/dactylo/config.json")
    }

    static func load() -> Config {
        var json: [String: Any] = [:]
        if let data = try? Data(contentsOf: path),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            json = obj
        }
        let key = (json["api_key"] as? String) ?? ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"]
        return Config(
            apiKey: (key?.isEmpty ?? true) ? nil : key,
            model: json["model"] as? String ?? "claude-haiku-5-5",
            logText: json["log_text"] as? Bool ?? false,
            timeout: json["timeout"] as? Double ?? 8,
            minChars: json["min_chars"] as? Int ?? 10,
            stream: json["stream"] as? Bool ?? false,
            pauseMs: json["pause_ms"] as? Int ?? 0
        )
    }
}

enum Log {
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Dactylo.log")
    private static let queue = DispatchQueue(label: "dactylo.log")

    static func write(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        queue.async {
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(line.data(using: .utf8)!)
                try? handle.close()
            } else {
                try? line.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }
}

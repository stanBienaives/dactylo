import Foundation

/// Appelle l'API Claude pour remettre au propre un texte tapé approximativement.
/// En cas d'échec (pas de clé, réseau, refus, délai), renvoie nil : l'appelant
/// insère alors le texte brut, on ne perd jamais ce que l'utilisateur a tapé.
enum Corrector {
    static let systemPrompt = """
    Tu es un correcteur intégré au clavier. L'utilisateur tape vite et de façon très \
    approximative sur un clavier AZERTY : lettres voisines inversées ou remplacées, lettres \
    manquantes ou doublées, accents absents, mots collés, majuscules oubliées, fautes \
    d'orthographe et de grammaire.

    Ta tâche : renvoyer le texte qu'il voulait écrire, correctement orthographié et accordé.

    Règles :
    - Conserve la langue, le sens, le ton, le registre (tutoiement, familiarité) et la longueur.
    - N'ajoute rien, ne reformule pas, ne complète pas une phrase inachevée.
    - Garde les noms propres, termes techniques, URL, code et emoji tels quels s'ils sont plausibles.
    - Si le texte est déjà correct, renvoie-le à l'identique.
    - Le contexte précédent, s'il est fourni, sert seulement à comprendre : ne le renvoie pas.
    - Réponds uniquement avec le texte corrigé, sans guillemets, balises ni commentaire.
    """

    /// Corrige `text`. Si `onPartial` est fourni et `stream` activé dans la config,
    /// la réponse arrive en streaming et `onPartial` reçoit le texte corrigé au fil de l'eau.
    /// Les deux callbacks sont appelés sur le thread principal.
    static func correct(_ text: String, context: String,
                        onPartial: ((String) -> Void)? = nil,
                        completion: @escaping (String?) -> Void) {
        let config = Config.shared
        guard let request = makeRequest(text: text, context: context, stream: config.stream && onPartial != nil) else {
            Log.write("Aucune clé API : renseigner \(Config.path.path)")
            completion(nil)
            return
        }
        if config.stream, let onPartial {
            streaming(request, input: text, onPartial: onPartial, completion: completion)
        } else {
            oneShot(request, input: text, completion: completion)
        }
    }

    private static func makeRequest(text: String, context: String, stream: Bool) -> URLRequest? {
        let config = Config.shared
        guard let apiKey = config.apiKey else { return nil }

        var userContent = ""
        if !context.isEmpty {
            userContent += "<contexte_precedent>\(context)</contexte_precedent>\n"
        }
        userContent += "<texte>\(text)</texte>"

        var body: [String: Any] = [
            "model": config.model,
            "max_tokens": 1024,
            "system": systemPrompt,
            "thinking": ["type": "disabled"],
            "output_config": ["effort": "low"],
            "messages": [["role": "user", "content": userContent]],
        ]
        if stream { body["stream"] = true }

        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = config.timeout
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    // MARK: - Réponse en un bloc

    private static func oneShot(_ request: URLRequest, input: String, completion: @escaping (String?) -> Void) {
        let started = Date()
        URLSession.shared.dataTask(with: request) { data, response, error in
            let ms = elapsed(since: started)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0

            guard error == nil, let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                Log.write("Erreur réseau après \(ms) ms : \(error?.localizedDescription ?? "réponse illisible")")
                return DispatchQueue.main.async { completion(nil) }
            }
            guard status == 200 else {
                let message = (json["error"] as? [String: Any])?["message"] as? String ?? "?"
                Log.write("HTTP \(status) après \(ms) ms : \(message)")
                return DispatchQueue.main.async { completion(nil) }
            }
            let stopReason = json["stop_reason"] as? String
            guard stopReason == "end_turn" || stopReason == "stop_sequence" else {
                Log.write("Réponse ignorée (stop_reason=\(stopReason ?? "nil")) après \(ms) ms")
                return DispatchQueue.main.async { completion(nil) }
            }

            let blocks = json["content"] as? [[String: Any]] ?? []
            let output = blocks
                .filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }
                .joined()
            let cleaned = clean(output)
            logResult(input: input, output: cleaned, summary: "\(ms) ms")
            DispatchQueue.main.async { completion(cleaned) }
        }.resume()
    }

    // MARK: - Streaming (Server-Sent Events)

    private static func streaming(_ request: URLRequest, input: String,
                                  onPartial: @escaping (String) -> Void,
                                  completion: @escaping (String?) -> Void) {
        let started = Date()
        Task {
            var output = ""
            var firstTokenMs: Int?
            var stopReason: String?
            do {
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else {
                    var raw = ""
                    for try await line in bytes.lines { raw += line }
                    let json = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]
                    let message = (json?["error"] as? [String: Any])?["message"] as? String ?? "?"
                    Log.write("HTTP \(status) après \(elapsed(since: started)) ms (stream) : \(message)")
                    await MainActor.run { completion(nil) }
                    return
                }

                for try await line in bytes.lines {
                    guard line.hasPrefix("data:") else { continue }
                    let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    guard let event = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { continue }

                    switch event["type"] as? String {
                    case "content_block_delta":
                        guard let delta = event["delta"] as? [String: Any],
                              delta["type"] as? String == "text_delta",
                              let piece = delta["text"] as? String else { continue }
                        if firstTokenMs == nil { firstTokenMs = elapsed(since: started) }
                        output += piece
                        let partial = displayable(output)
                        await MainActor.run { onPartial(partial) }
                    case "message_delta":
                        stopReason = (event["delta"] as? [String: Any])?["stop_reason"] as? String ?? stopReason
                    case "error":
                        let message = (event["error"] as? [String: Any])?["message"] as? String ?? "?"
                        Log.write("Erreur en cours de stream : \(message)")
                        await MainActor.run { completion(nil) }
                        return
                    default:
                        continue
                    }
                }
            } catch {
                Log.write("Erreur réseau après \(elapsed(since: started)) ms (stream) : \(error.localizedDescription)")
                await MainActor.run { completion(nil) }
                return
            }

            let total = elapsed(since: started)
            guard stopReason == "end_turn" || stopReason == "stop_sequence" else {
                Log.write("Réponse ignorée (stop_reason=\(stopReason ?? "nil")) après \(total) ms (stream)")
                await MainActor.run { completion(nil) }
                return
            }
            let cleaned = clean(output)
            logResult(input: input, output: cleaned,
                      summary: "stream, 1er mot \(firstTokenMs.map(String.init) ?? "?") ms, total \(total) ms")
            await MainActor.run { completion(cleaned) }
        }
    }

    // MARK: - Utilitaires

    private static func elapsed(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }

    private static func logResult(input: String, output: String?, summary: String) {
        if Config.shared.logText {
            Log.write("\(summary) | « \(input) » -> « \(output ?? "∅") »")
        } else {
            Log.write("\(summary) | \(input.count) car. -> \(output?.count ?? 0) car.")
        }
    }

    /// Version affichable d'une réponse partielle : sans balise ni espace de tête.
    private static func displayable(_ partial: String) -> String {
        var s = partial.replacingOccurrences(of: "<texte>", with: "")
        if let range = s.range(of: "</texte>") { s = String(s[..<range.lowerBound]) }
        return String(s.drop(while: { $0.isWhitespace }))
    }

    /// Retire les éventuelles balises ou guillemets que le modèle aurait ajoutés.
    private static func clean(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for tag in ["<texte>", "</texte>"] { s = s.replacingOccurrences(of: tag, with: "") }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

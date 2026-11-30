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

    static func correct(_ text: String, context: String, completion: @escaping (String?) -> Void) {
        let config = Config.shared
        guard let apiKey = config.apiKey else {
            Log.write("Aucune clé API : renseigner \(Config.path.path)")
            completion(nil)
            return
        }

        var userContent = ""
        if !context.isEmpty {
            userContent += "<contexte_precedent>\(context)</contexte_precedent>\n"
        }
        userContent += "<texte>\(text)</texte>"

        let body: [String: Any] = [
            "model": config.model,
            "max_tokens": 1024,
            "system": systemPrompt,
            "thinking": ["type": "disabled"],
            "output_config": ["effort": "low"],
            "messages": [["role": "user", "content": userContent]],
        ]

        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = config.timeout
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let started = Date()
        URLSession.shared.dataTask(with: request) { data, response, error in
            let ms = Int(Date().timeIntervalSince(started) * 1000)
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

            if config.logText {
                Log.write("\(ms) ms | « \(text) » -> « \(cleaned ?? "∅") »")
            } else {
                Log.write("\(ms) ms | \(text.count) car. -> \(cleaned?.count ?? 0) car.")
            }
            DispatchQueue.main.async { completion(cleaned) }
        }.resume()
    }

    /// Retire les éventuelles balises ou guillemets que le modèle aurait ajoutés.
    private static func clean(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for tag in ["<texte>", "</texte>"] { s = s.replacingOccurrences(of: tag, with: "") }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

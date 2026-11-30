import Carbon
import Cocoa
import InputMethodKit

/// Reçoit chaque frappe de l'application active.
///
/// Le texte tapé reste en « zone de composition » (souligné, pas encore dans le document).
/// Quand une phrase se termine (« . », « ? », « ! » suivi d'une espace) ou sur Entrée,
/// le segment part chez Claude ; le texte corrigé remplace alors la zone de composition.
/// L'utilisateur peut continuer à taper pendant la correction : la suite reste composée.
///
/// - Entrée : corrige et valide (une seconde Entrée envoie le retour à la ligne à l'app).
/// - Échap : valide le texte tel quel, sans correction.
/// - Flèches, Tab, raccourcis ⌘/⌃, clic ailleurs : valide tel quel puis laisse passer.
@objc(DactyloInputController)
class DactyloInputController: IMKInputController {
    /// Segment envoyé à Claude, en attente de correction.
    private var pending = ""
    /// Ce qui a été tapé depuis l'envoi de `pending`.
    private var tail = ""
    private var inFlight = false
    private var flushOnArrival = false
    private var requestID = 0
    private var deadKeyState: UInt32 = 0
    /// Derniers textes validés dans ce champ, donnés à Claude comme contexte.
    private var history = ""

    /// En streaming : version affichée du segment en vol (début corrigé + reste du texte brut)
    /// et longueur UTF-16 de la partie déjà corrigée.
    private var pendingShown: String?
    private var pauseTimer: DispatchWorkItem?
    private var pendingShownCorrected = 0

    private var composed: String { pending + tail }
    private static let noRange = NSRange(location: NSNotFound, length: NSNotFound)

    override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask.keyDown.rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, event.type == .keyDown, let client = sender as? IMKTextInput else { return false }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) || flags.contains(.control) {
            commitRaw(client)
            return false
        }

        switch event.keyCode {
        case 36, 76: // Retour, Entrée du pavé
            if composed.isEmpty { return false }
            // Texte court, pas de correction : on valide et l'Entrée passe à l'app directement.
            if !inFlight, tail.trimmingCharacters(in: .whitespacesAndNewlines).count < Config.shared.minChars {
                commitRaw(client)
                return false
            }
            if inFlight {
                flushOnArrival = true
            } else {
                startCorrection(client)
            }
            return true
        case 53: // Échap
            if composed.isEmpty { return false }
            commitRaw(client)
            return true
        case 51: // Retour arrière
            deadKeyState = 0
            if !tail.isEmpty {
                tail.removeLast()
                updateMarked(client)
                schedulePause(client)
                return true
            }
            // Rien à effacer côté composition : on laisse l'app gérer,
            // sauf si une correction est en vol (on ne touche pas au segment envoyé).
            return inFlight
        case 48, 115, 116, 117, 119, 121, 123, 124, 125, 126: // Tab, Début, PgPréc, Suppr, Fin, PgSuiv, flèches
            commitRaw(client)
            return false
        default:
            break
        }

        guard let chars = translate(event) else { return false }
        if chars.isEmpty {
            // Touche morte (^, ¨) : on attend la touche suivante pour composer « ê ».
            return deadKeyState != 0
        }
        if chars.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            commitRaw(client)
            return false
        }

        tail += chars
        updateMarked(client)

        if !inFlight, chars == " ", endsSentence(tail.dropLast()) {
            startCorrection(client)
        } else {
            schedulePause(client)
        }
        return true
    }

    // MARK: - Cycle de correction

    /// Correction à la pause : après `pause_ms` sans frappe, corrige les mots terminés.
    private func schedulePause(_ client: IMKTextInput) {
        pauseTimer?.cancel()
        let delay = Config.shared.pauseMs
        guard delay > 0 else { return }
        let item = DispatchWorkItem { [weak self] in self?.pauseElapsed(client) }
        pauseTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay), execute: item)
    }

    private func pauseElapsed(_ client: IMKTextInput) {
        guard !inFlight, let last = tail.last else { return }
        // Le mot en cours de frappe reste composé : on ne corrige que jusqu'au dernier séparateur.
        let rest: String
        if last.isWhitespace || ",;:.!?…".contains(last) {
            rest = ""
        } else if let space = tail.lastIndex(where: { $0.isWhitespace }) {
            rest = String(tail[tail.index(after: space)...])
        } else {
            return
        }
        let segment = tail.dropLast(rest.count)
        guard segment.trimmingCharacters(in: .whitespacesAndNewlines).count >= Config.shared.minChars else { return }
        startCorrection(client, keeping: rest)
    }

    /// Envoie `tail` en correction, sauf son suffixe `keeping` qui reste en composition.
    private func startCorrection(_ client: IMKTextInput, keeping rest: String = "") {
        pauseTimer?.cancel()
        let segment = String(tail.dropLast(rest.count))
        // Texte trop court : la correction apporte peu et l'attente se sent, on valide tel quel.
        guard segment.trimmingCharacters(in: .whitespacesAndNewlines).count >= Config.shared.minChars else {
            commitRaw(client)
            return
        }
        pending = segment
        tail = rest
        inFlight = true
        requestID += 1
        let id = requestID
        updateMarked(client)

        let (lead, core, trail) = splitWhitespace(segment)
        let onPartial: (String) -> Void = { [weak self] partial in
            guard let self, id == self.requestID else { return }
            // Le texte corrigé recouvre le texte brut de gauche à droite.
            let rawRest = String(core.dropFirst(partial.count))
            let corrected = lead + partial
            self.pendingShown = corrected + rawRest + trail
            self.pendingShownCorrected = (corrected as NSString).length
            self.updateMarked(client)
        }
        Corrector.correct(core, context: history, onPartial: onPartial) { [weak self] corrected in
            guard let self, id == self.requestID else { return }
            self.inFlight = false
            self.pendingShown = nil
            let text = corrected.map { lead + $0 + trail } ?? segment
            self.pending = ""
            // insertText remplace toute la zone composée (pending + tail)…
            client.insertText(text, replacementRange: Self.noRange)
            self.remember(text)
            // … on recompose donc ce qui a été tapé entre-temps.
            if self.flushOnArrival {
                self.flushOnArrival = false
                if !self.tail.isEmpty { self.startCorrection(client) }
            } else if self.tail.hasSuffix(" "), self.endsSentence(self.tail.dropLast()) {
                self.startCorrection(client)
            } else {
                self.updateMarked(client)
                // Une pause a pu s'écouler pendant la correction : on relance le décompte.
                if !self.tail.isEmpty { self.schedulePause(client) }
            }
        }
    }

    /// Valide immédiatement la zone composée telle quelle, sans correction.
    private func commitRaw(_ client: IMKTextInput) {
        requestID += 1 // une correction en vol sera ignorée
        inFlight = false
        flushOnArrival = false
        deadKeyState = 0
        pendingShown = nil
        pauseTimer?.cancel()
        let text = composed
        pending = ""
        tail = ""
        guard !text.isEmpty else { return }
        client.insertText(text, replacementRange: Self.noRange)
        remember(text)
    }

    override func commitComposition(_ sender: Any!) {
        guard let client = sender as? IMKTextInput else { return }
        commitRaw(client)
    }

    override func deactivateServer(_ sender: Any!) {
        commitComposition(sender)
        super.deactivateServer(sender)
    }

    // MARK: - Affichage de la zone composée

    private func updateMarked(_ client: IMKTextInput) {
        let head = pending.isEmpty ? "" : (pendingShown ?? pending)
        let attributed = NSMutableAttributedString(string: head + tail)
        let pendingLength = (head as NSString).length
        if pendingLength > 0 {
            // Segment en cours de correction : souligné épais ; la partie pas encore corrigée est grisée.
            let correctedLength = pendingShown == nil ? 0 : min(pendingShownCorrected, pendingLength)
            attributed.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue,
                                    range: NSRange(location: 0, length: pendingLength))
            attributed.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor,
                                    range: NSRange(location: correctedLength, length: pendingLength - correctedLength))
        }
        if attributed.length > pendingLength {
            attributed.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue,
                                    range: NSRange(location: pendingLength, length: attributed.length - pendingLength))
        }
        client.setMarkedText(attributed,
                             selectionRange: NSRange(location: attributed.length, length: 0),
                             replacementRange: Self.noRange)
    }

    // MARK: - Utilitaires

    private func endsSentence(_ text: Substring) -> Bool {
        guard let last = text.last else { return false }
        return ".!?…".contains(last)
    }

    private func splitWhitespace(_ s: String) -> (String, String, String) {
        let leadCount = s.prefix(while: { $0.isWhitespace }).count
        let trailCount = s.reversed().prefix(while: { $0.isWhitespace }).count
        let lead = String(s.prefix(leadCount))
        let trail = String(s.suffix(trailCount))
        let core = String(s.dropFirst(leadCount).dropLast(trailCount))
        return (lead, core, trail)
    }

    private func remember(_ text: String) {
        history = String((history + text).suffix(400))
    }

    /// Traduit la touche selon la disposition clavier active (AZERTY), touches mortes comprises.
    private func translate(_ event: NSEvent) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return event.characters
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data

        var modifiers: UInt32 = 0
        let flags = event.modifierFlags
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.capsLock) { modifiers |= UInt32(alphaLock) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }

        var state = deadKeyState
        var length = 0
        var chars = [UniChar](repeating: 0, count: 8)
        let status = layoutData.withUnsafeBytes { buffer -> OSStatus in
            guard let base = buffer.baseAddress else { return -1 }
            return UCKeyTranslate(base.assumingMemoryBound(to: UCKeyboardLayout.self),
                                  event.keyCode,
                                  UInt16(kUCKeyActionDown),
                                  (modifiers >> 8) & 0xFF,
                                  UInt32(LMGetKbdType()),
                                  0,
                                  &state,
                                  chars.count,
                                  &length,
                                  &chars)
        }
        deadKeyState = state
        guard status == noErr else { return event.characters }
        return String(utf16CodeUnits: chars, count: length)
    }
}

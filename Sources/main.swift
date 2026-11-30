import Carbon
import Cocoa
import InputMethodKit

// `Dactylo --register` : déclare la méthode de saisie auprès de macOS et l'active
// dans la liste des sources, sans avoir à se déconnecter de la session.
// `Dactylo --select` : en plus, la sélectionne comme source de saisie courante.
func flag(_ source: TISInputSource, _ key: CFString) -> Bool {
    guard let raw = TISGetInputSourceProperty(source, key) else { return false }
    return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(raw).takeUnretainedValue())
}

if CommandLine.arguments.contains("--register") || CommandLine.arguments.contains("--select") {
    print("TISRegisterInputSource: \(TISRegisterInputSource(Bundle.main.bundleURL as CFURL))")
    let filter = [kTISPropertyInputSourceID as String: Bundle.main.bundleIdentifier!] as CFDictionary
    let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] ?? []
    if list.isEmpty { print("Source introuvable après enregistrement") }
    for source in list {
        if !flag(source, kTISPropertyInputSourceIsEnabled) {
            print("TISEnableInputSource: \(TISEnableInputSource(source))")
        }
        if CommandLine.arguments.contains("--select") {
            print("TISSelectInputSource: \(TISSelectInputSource(source))")
        }
        print("enabled=\(flag(source, kTISPropertyInputSourceIsEnabled)) selectable=\(flag(source, kTISPropertyInputSourceIsSelectCapable)) selected=\(flag(source, kTISPropertyInputSourceIsSelected))")
    }
    exit(0)
}

// Point d'entrée de la méthode de saisie : macOS lance ce process et lui
// envoie les frappes via le serveur IMK nommé dans Info.plist.
let connectionName = Bundle.main.infoDictionary?["InputMethodConnectionName"] as? String ?? "Dactylo_Connection"

guard let server = IMKServer(name: connectionName, bundleIdentifier: Bundle.main.bundleIdentifier) else {
    Log.write("Impossible de démarrer le serveur IMK")
    exit(1)
}
_ = server
Log.write("Dactylo démarré (modèle \(Config.shared.model), clé \(Config.shared.apiKey == nil ? "absente" : "présente"))")

NSApplication.shared.run()

# Dactylo

Méthode de saisie macOS qui corrige la frappe à la volée avec Claude. On tape vite et
approximativement, le texte arrive propre dans l'application.

> « bonjouor, je vousd écris pour vous dire que la reunon de demin est anulée. »
> devient « Bonjour, je vous écris pour vous dire que la réunion de demain est annulée. »

## Installer

1. Téléchargez `Dactylo.zip` depuis la page [Releases](../../releases/latest) et décompressez-le.
2. Dans le dossier, faites **clic droit > Ouvrir** sur `Installer Dactylo.command`, puis
   confirmez **Ouvrir** (l'app n'est pas notarisée par Apple, macOS demande une confirmation
   la première fois).
3. Collez votre clé API Anthropic quand le script la demande.

C'est tout : Dactylo est sélectionné, l'icône « D » apparaît en haut à droite près de l'horloge.

Prérequis : macOS 14 ou plus récent, Mac Apple Silicon ou Intel.

## Utiliser

- Le texte tapé reste souligné tant qu'il n'est pas validé.
- Fin de phrase (`.`, `?`, `!`, `…` suivi d'une espace) : la phrase est corrigée et remplace
  le souligné. Pendant la correction (1 à 2 s), elle est grisée et on peut continuer à taper.
- **Entrée** : corrige et valide. Une seconde Entrée envoie le message ou va à la ligne.
- **Échap** : valide tel quel, sans correction.
- Textes de moins de 10 caractères (« ok merci. ») : validés tels quels, sans attente,
  et une seule Entrée suffit.
- Flèches, Tab, raccourcis ⌘ ou ⌃, clic ailleurs : valide tel quel.
- En cas d'échec (réseau, clé invalide, délai dépassé), le texte brut est inséré : rien n'est perdu.

Pour revenir au clavier normal : icône « D » > **Français**. Pour basculer au clavier, activez
dans Réglages Système > Clavier « Appuyer sur 🌐 pour : Changer de source de saisie ».

## Confidentialité

Tout ce qui est tapé quand Dactylo est actif est envoyé à l'API Anthropic pour correction.
Repassez sur Français pour les contenus sensibles. Les champs mot de passe sont exclus
automatiquement par macOS. Rien n'est conservé localement, sauf si vous activez `log_text`.

## Configuration

`~/.config/dactylo/config.json` :

| Clé | Défaut | Rôle |
|---|---|---|
| `api_key` | `$ANTHROPIC_API_KEY` | Clé API Anthropic |
| `model` | `claude-haiku-5-5` | Modèle de correction |
| `log_text` | `false` | Écrit le texte avant/après dans le log (pour régler le prompt) |
| `timeout` | `8` | Délai max en secondes avant insertion du texte brut |
| `min_chars` | `10` | En dessous de ce nombre de caractères, le texte est validé sans correction |
| `pause_ms` | `0` | Expérimental : après ce délai sans frappe (ex. `1000`), les mots terminés sont corrigés sans attendre la fin de phrase. Le mot en cours reste intact. `0` désactive |
| `stream` | `false` | Expérimental : la correction s'affiche au fil de l'eau, en recouvrant le texte brut de gauche à droite |

Après une modification : `pkill -x Dactylo` (macOS le relance à la frappe suivante).
Log : `~/Library/Logs/Dactylo.log`.

## Désinstaller

```bash
pkill -x Dactylo; rm -rf ~/Library/Input\ Methods/Dactylo.app ~/.config/dactylo
```

Puis retirez Dactylo dans Réglages Système > Clavier > Sources de saisie.

## Développement

Il faut les Command Line Tools (`xcode-select --install`).

```bash
./build.sh --install   # compile, installe et sélectionne Dactylo
./package.sh           # produit dist/Dactylo.zip pour une release
```

- `Sources/InputController.swift` : réception des frappes, zone de composition, cycle de correction.
- `Sources/Corrector.swift` : appel à l'API Claude et prompt de correction.
- `Sources/Config.swift` : configuration et log.

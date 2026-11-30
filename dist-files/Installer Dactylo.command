#!/bin/bash
# Installe Dactylo pour l'utilisateur courant. À lancer depuis le dossier décompressé
# (clic droit > Ouvrir la première fois, pour passer l'avertissement de macOS).
set -euo pipefail
cd "$(dirname "$0")"

SRC="Dactylo.app"
DEST="$HOME/Library/Input Methods/Dactylo.app"
CONFIG_DIR="$HOME/.config/dactylo"
CONFIG="$CONFIG_DIR/config.json"

echo "=== Installation de Dactylo ==="
if [[ ! -d "$SRC" ]]; then
  echo "Dactylo.app introuvable à côté de ce script. Décompressez le zip puis relancez."
  exit 1
fi

pkill -x Dactylo 2>/dev/null || true
mkdir -p "$HOME/Library/Input Methods"
rm -rf "$DEST"
cp -R "$SRC" "$DEST"
# L'app n'est pas notarisée par Apple : on retire la quarantaine posée au téléchargement.
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

if [[ -f "$CONFIG" ]] && grep -q '"api_key": *"sk-' "$CONFIG"; then
  echo "Clé API déjà configurée, conservée."
else
  echo
  echo "Collez votre clé API Anthropic (elle ne s'affiche pas), puis Entrée :"
  read -rs KEY
  echo
  KEY="$(echo "$KEY" | tr -d '[:space:]')"
  mkdir -p "$CONFIG_DIR"
  umask 077
  cat > "$CONFIG" <<EOF
{
  "api_key": "$KEY",
  "model": "claude-haiku-5-5",
  "log_text": false,
  "timeout": 8
}
EOF
  chmod 600 "$CONFIG"
  echo "Clé enregistrée dans $CONFIG"
fi

"$DEST/Contents/MacOS/Dactylo" --select 2>/dev/null | tail -1
killall TextInputMenuAgent 2>/dev/null || true

echo
echo "Dactylo est installé et sélectionné (icône « D » en haut à droite, près de l'horloge)."
echo "Pour revenir au clavier normal : cliquez sur cette icône > Français."
echo "Vous pouvez fermer cette fenêtre."

#!/bin/bash
# Produit dist/Dactylo.zip : l'app + le script d'installation, prêt à partager.
set -euo pipefail
cd "$(dirname "$0")"

./build.sh
rm -rf dist
mkdir -p dist/Dactylo
cp -R build/Dactylo.app dist/Dactylo/
cp "dist-files/Installer Dactylo.command" dist/Dactylo/
chmod +x "dist/Dactylo/Installer Dactylo.command"
(cd dist && ditto -c -k --norsrc --keepParent Dactylo Dactylo.zip)
rm -rf dist/Dactylo
echo "Paquet : dist/Dactylo.zip"

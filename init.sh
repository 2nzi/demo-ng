#!/bin/bash
# ---------------------------------------------------------------------------
# init.sh — Configuration de l'environnement de travail (Onyxia / code-server)
#
#   1. Passe VS Code en thème clair
#   2. Ouvre directement dans le dossier du repo cloné au lieu de ~/work
# ---------------------------------------------------------------------------

set -uo pipefail

# ---------------------------------------------------------------------------
# 1. Détection du dossier du repo
#    On part du dossier contenant ce script, puis on remonte jusqu'au
#    dossier qui contient .git (la racine du repo).
# ---------------------------------------------------------------------------
SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || realpath "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(dirname "$SCRIPT_PATH")"

find_repo_root() {
    local dir="$1"
    while [ -n "$dir" ] && [ "$dir" != "/" ]; do
        if [ -d "$dir/.git" ]; then
            echo "$dir"
            return 0
        fi
        dir="$(dirname "$dir")"
    done
    return 1
}

REPO_DIR="$(find_repo_root "$SCRIPT_DIR" || true)"
# Si aucun .git n'est trouvé (script copié hors du repo), on retombe sur le
# dossier du script lui-même.
[ -z "${REPO_DIR:-}" ] && REPO_DIR="$SCRIPT_DIR"

echo "📂 Dossier du repo détecté : $REPO_DIR"

# ---------------------------------------------------------------------------
# 2. Thème clair de VS Code / code-server
# ---------------------------------------------------------------------------
echo "🎨 Configuration du thème VS Code en mode clair..."

VSCODE_SETTINGS_DIR="$HOME/.local/share/code-server/User"
mkdir -p "$VSCODE_SETTINGS_DIR"

cat << 'EOF' > "$VSCODE_SETTINGS_DIR/settings.json"
{
    "workbench.colorTheme": "Default Light+"
}
EOF

echo "✅ Thème clair configuré avec succès !"

# ---------------------------------------------------------------------------
# 3. Ouverture directe dans le dossier du repo
#    Bloc idempotent écrit dans ~/.bashrc entre marqueurs : ré-exécuter le
#    script écrase l'ancien bloc au lieu d'en empiler un nouveau.
# ---------------------------------------------------------------------------
BASHRC="$HOME/.bashrc"
MARK_START="# >>> demo-ng-repo-default >>>"
MARK_END="# <<< demo-ng-repo-default <<<"

touch "$BASHRC"

# Suppression d'un éventuel bloc précédent (idempotence)
sed -i "/^${MARK_START}\$/,/^${MARK_END}\$/d" "$BASHRC"

{
    echo ""
    echo "$MARK_START"
    echo "# Ajouté par demo-ng/init.sh : s'placer directement dans le repo cloné"
    echo "cd \"$REPO_DIR\""
    echo "$MARK_END"
} >> "$BASHRC"

echo "✅ Nouveaux terminals démarrés dans : $REPO_DIR"

# ---------------------------------------------------------------------------
# 4. Application immédiate
#      - script "sourcé" (source init.sh)  -> cd dans le shell courant
#      - script "exécuté"  (./init.sh)     -> le cd ne peut pas survivre au
#        sous-shell ; il suffira d'ouvrir un nouveau terminal ou de faire
#        `source ~/.bashrc`
# ---------------------------------------------------------------------------
if [ "${BASH_SOURCE[0]}" != "$0" ]; then
    cd "$REPO_DIR"
    echo "🚀 Tu es dans : $(pwd)"
else
    echo ""
    echo "👉 Applique tout de suite dans ce terminal :"
    echo "     source \"$BASHRC\""
    echo "   (ou ferme/réouvre le terminal : il s'ouvrira déjà dans $REPO_DIR)"
fi



ind_requirements() {
    local candidate
    for candidate in \
        "$REPO_DIR/requirements.txt" \
        "$SCRIPT_DIR/requirements.txt" \
        "$HOME/work/demo-ng/requirements.txt"; do
        [ -f "$candidate" ] && { echo "$candidate"; return 0; }
    done
    return 1
}

install_python_deps() {
    local req_file="$1"

    if ! command -v python >/dev/null 2>&1; then
        echo "
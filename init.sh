#!/bin/bash
# ---------------------------------------------------------------------------
# init.sh — Configuration de l'environnement de travail (Onyxia / code-server)
#
#   1. Détecte la racine du repo
#   2. Passe VS Code en thème clair
#   3. Installe les dépendances Python dans un .venv dédié au repo
#   4. Ouvre les nouveaux terminals directement dans le dossier du repo,
#      active le .venv s'il existe et affiche le lanceur de scripts
#      interactif (menu.sh : choix des scripts 02 → 6)
#
# Usage :
#   bash init.sh     → configuration + installation des dépendances
#   source init.sh   → idem, plus cd + activation du venv dans le shell courant
# ---------------------------------------------------------------------------

set -uo pipefail

# ---------------------------------------------------------------------------
# 1. Détection du dossier du repo — deux modes :
#
#    a) Mode "fichier" (bash init.sh / source init.sh) :
#       on part du dossier contenant ce script, puis on remonte jusqu'au
#       dossier qui contient .git (la racine du repo).
#
#    b) Mode "piped" (curl <url>/init.sh | bash) — c'est ainsi qu'Onyxia
#       exécute PERSONAL_INIT_SCRIPT (voir /opt/onyxia-init.sh). Lu depuis
#       stdin, BASH_SOURCE est vide : le script ne peut pas se localiser.
#       On cherche alors le repo qu'Onyxia a cloné dans le workspace, sinon
#       on utilise le workspace lui-même.
# ---------------------------------------------------------------------------
find_repo_root() {
    local dir="$1" parent
    while [ -n "$dir" ] && [ "$dir" != "/" ]; do
        if [ -d "$dir/.git" ]; then
            echo "$dir"
            return 0
        fi
        parent="$(dirname "$dir")"
        # Garde-fou : si dirname ne fait plus avancer le chemin (ex: "."),
        # on sort de la boucle au lieu de tourner à l'infini.
        [ "$parent" = "$dir" ] && break
        dir="$parent"
    done
    return 1
}

if [ -n "${BASH_SOURCE[0]:-}" ]; then
    # --- Mode "fichier" ---
    SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || realpath "${BASH_SOURCE[0]}" 2>/dev/null || true)"
    [ -z "$SCRIPT_PATH" ] && SCRIPT_PATH="${BASH_SOURCE[0]}"
    SCRIPT_DIR="$(dirname "$SCRIPT_PATH")"
    REPO_DIR="$(find_repo_root "$SCRIPT_DIR" || true)"
    # Si aucun .git n'est trouvé (script copié hors du repo), on retombe sur
    # le dossier du script lui-même.
    [ -z "${REPO_DIR:-}" ] && REPO_DIR="$SCRIPT_DIR"
else
    # --- Mode "piped" (Onyxia) ---
    WS="${WORKSPACE_DIR:-$HOME/work}"
    REPO_DIR=""
    for candidate in "$WS"/*/; do
        if [ -d "${candidate}.git" ]; then
            REPO_DIR="${candidate%/}"
            break
        fi
    done
    [ -z "$REPO_DIR" ] && REPO_DIR="$WS"
    [ -d "$REPO_DIR" ] || REPO_DIR="$HOME"
    # Pas de "dossier du script" en mode piped : on réutilise la racine du repo
    # pour les recherches posteriores (requirements.txt, etc.).
    SCRIPT_DIR="$REPO_DIR"
fi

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
# 3. Dépendances Python
#    Un .venv dédié est créé à la racine du repo, puis rempli depuis le
#    requirements.txt trouvé. uv est utilisé s'il est disponible, sinon
#    on retombe sur venv + pip.
# ---------------------------------------------------------------------------
find_requirements() {
    local candidate
    for candidate in "$REPO_DIR/requirements.txt" "$SCRIPT_DIR/requirements.txt"; do
        if [ -f "$candidate" ]; then
            echo "$candidate"
            return 0
        fi
    done
    return 1
}

install_python_deps() {
    local req_file="$1"
    local venv_dir="$REPO_DIR/.venv"

    if ! command -v python >/dev/null 2>&1; then
        echo "⚠️  Python introuvable : dépendances non installées."
        return 1
    fi

    # Création du virtualenv (une seule fois)
    if [ ! -x "$venv_dir/bin/python" ]; then
        echo "📦 Création du virtualenv : $venv_dir"
        if command -v uv >/dev/null 2>&1; then
            uv venv "$venv_dir" || return 1
        else
            python -m venv "$venv_dir" || return 1
        fi
    fi

    # Installation des dépendances
    echo "📦 Installation des dépendances depuis : $req_file"
    if command -v uv >/dev/null 2>&1; then
        uv pip install --python "$venv_dir/bin/python" -r "$req_file" || return 1
    else
        "$venv_dir/bin/python" -m pip install --upgrade pip -q &&
        "$venv_dir/bin/python" -m pip install -r "$req_file" || return 1
    fi
}

REQ_FILE="$(find_requirements || true)"
if [ -n "${REQ_FILE:-}" ]; then
    if install_python_deps "$REQ_FILE"; then
        echo "✅ Dépendances Python installées dans : $REPO_DIR/.venv"
    else
        echo "⚠️  L'installation des dépendances a échoué — le reste de la configuration est appliqué quand même."
    fi
else
    echo "ℹ️  Pas de requirements.txt trouvé : installation des dépendances ignorée."
fi

# ---------------------------------------------------------------------------
# 4. Ouverture directe dans le dossier du repo
#    Bloc idempotent écrit dans ~/.bashrc entre marqueurs : ré-exécuter le
#    script écrase l'ancien bloc au lieu d'en empiler un nouveau.
# ---------------------------------------------------------------------------
BASHRC="$HOME/.bashrc"
MARK_START="# >>> demo-ng-repo-default >>>"
MARK_END="# <<< demo-ng-repo-default <<<"

touch "$BASHRC"

# Suppression d'un éventuel bloc précédent (idempotence)
awk -v start_marker="$MARK_START" -v end_marker="$MARK_END" '
    $0 == start_marker { inside = 1; next }
    $0 == end_marker   { inside = 0; next }
    !inside            { print }
' "$BASHRC" > "$BASHRC.tmp" && mv "$BASHRC.tmp" "$BASHRC"

{
    echo ""
    echo "$MARK_START"
    echo "# Ajouté par demo-ng/init.sh : se placer dans le repo et activer son venv"
    echo "cd \"$REPO_DIR\""
    echo "if [ -f \"$REPO_DIR/.venv/bin/activate\" ]; then"
    echo "    source \"$REPO_DIR/.venv/bin/activate\""
    echo "fi"
    echo "# Lanceur interactif des scripts de démo (02 → 06) — 'q' pour quitter"
    echo "if [ -x \"$REPO_DIR/menu.sh\" ] && [ -t 1 ]; then"
    echo "    \"$REPO_DIR/menu.sh\""
    echo "fi"
    echo "$MARK_END"
} >> "$BASHRC"

echo "✅ Nouveaux terminals démarrés dans : $REPO_DIR"

# ---------------------------------------------------------------------------
# 5. Application immédiate
#      - script "sourcé" (source init.sh)  -> cd + venv dans le shell courant
#      - script "exécuté"  (bash init.sh)  -> le cd ne peut pas survivre au
#        sous-shell ; il suffira d'ouvrir un nouveau terminal ou de faire
#        `source ~/.bashrc`
# ---------------------------------------------------------------------------
if [ "${BASH_SOURCE[0]:-}" != "$0" ]; then
    cd "$REPO_DIR"
    [ -f "$REPO_DIR/.venv/bin/activate" ] && source "$REPO_DIR/.venv/bin/activate"
    echo "🚀 Tu es dans : $(pwd)"
else
    echo ""
    echo "👉 Applique tout de suite dans ce terminal :"
    echo "     source \"$BASHRC\""
    echo "   (ou ferme/réouvre le terminal : il s'ouvrira déjà dans $REPO_DIR)"
fi

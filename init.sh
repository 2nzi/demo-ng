#!/bin/bash
# ---------------------------------------------------------------------------
# init.sh — Configuration de l'environnement de travail (Onyxia / code-server)
#
#   1. Détecte la racine du repo
#   2. Passe VS Code en thème clair et désactive le workspace trust
#      (sinon l'invite « Trust » bloque l'ouverture auto du terminal)
#   3. Installe les dépendances Python dans un .venv dédié au repo,
#      en arrière-plan (code-server démarre sans attendre) avec le cache
#      uv sur le volume persistant
#   4. Ouvre les nouveaux terminals directement dans le dossier du repo,
#      active le .venv s'il existe et affiche le lanceur de scripts
#      interactif (menu.sh : choix des scripts 02 → 6)
#   5. Installe l'extension VS Code « Demo-ng Launcher » (vscode-extension/)
#      qui ouvre un terminal automatiquement au démarrage de l'instance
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
# 2. Thème clair + réglages VS Code / code-server
#    - thème clair pour la démo
#    - workspace trust DÉSACTIVÉ : sinon l'invite « Do you trust the authors? »
#      bloque l'activation des extensions (dont le Demo-ng Launcher qui ouvre
#      le terminal) tant qu'on n'a pas cliqué « Trust »
#    Fusion avec les réglages existants (si JSON valide) pour ne rien écraser.
# ---------------------------------------------------------------------------
echo "🎨 Configuration VS Code : thème clair + workspace trust off..."

VSCODE_SETTINGS_DIR="$HOME/.local/share/code-server/User"
mkdir -p "$VSCODE_SETTINGS_DIR"
VSCODE_SETTINGS="$VSCODE_SETTINGS_DIR/settings.json"

if command -v jq >/dev/null 2>&1 && [ -s "$VSCODE_SETTINGS" ] \
    && jq -e 'type == "object"' "$VSCODE_SETTINGS" >/dev/null 2>&1; then
    jq '. + {
        "workbench.colorTheme": "Default Light+",
        "security.workspace.trust.enabled": false
    }' "$VSCODE_SETTINGS" > "$VSCODE_SETTINGS.tmp" \
        && mv "$VSCODE_SETTINGS.tmp" "$VSCODE_SETTINGS"
else
    cat > "$VSCODE_SETTINGS" << 'EOF'
{
    "workbench.colorTheme": "Default Light+",
    "security.workspace.trust.enabled": false
}
EOF
fi

echo "✅ Réglages VS Code appliqués (thème clair, trust désactivé) !"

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
    # Cache uv placé sur le volume persistant (work/) : les démarrages
    # suivants réinstallent depuis le cache sans re-télécharger les paquets.
    export UV_CACHE_DIR="${WORKSPACE_DIR:-$REPO_DIR}/.uv-cache"

    INSTALL_MARK="$REPO_DIR/.deps-installing"   # contient le pid de l'install
    INSTALL_LOG="$REPO_DIR/.deps-install.log"

    start_bg_install() {
        : > "$INSTALL_LOG"
        # stdin à /dev/null : init.sh est exécuté via « curl | bash », un
        # processus d'arrière-plan qui lirait stdin avalerait le reste du
        # script. Le </dev/null écarte définitivement ce risque.
        (
            echo "=== Installation des dépendances ($REQ_FILE) — $(date) ==="
            if install_python_deps "$REQ_FILE"; then
                echo "✅ Dépendances installées dans $REPO_DIR/.venv"
            else
                echo "⚠️  Échec de l'installation des dépendances (voir ci-dessus)."
            fi
            rm -f "$INSTALL_MARK"
        ) > "$INSTALL_LOG" 2>&1 < /dev/null &
        echo $! > "$INSTALL_MARK"
        echo "📦 Installation des dépendances lancée en arrière-plan (pid $(cat "$INSTALL_MARK")) :"
        echo "   code-server démarre sans attendre — suivi dans $INSTALL_LOG"
    }

    if [ -f "$INSTALL_MARK" ]; then
        running_pid="$(cat "$INSTALL_MARK" 2>/dev/null || true)"
        if [ -n "${running_pid:-}" ] && kill -0 "$running_pid" 2>/dev/null; then
            echo "ℹ️  Installation des dépendances déjà en cours (pid $running_pid) — voir $INSTALL_LOG."
        else
            echo "ℹ️  Installation précédente interrompue — reprise en arrière-plan."
            rm -f "$INSTALL_MARK"
            start_bg_install
        fi
    else
        start_bg_install
    fi
else
    echo "ℹ️  Pas de requirements.txt trouvé : installation des dépendances ignorée."
fi

# ---------------------------------------------------------------------------
# 4. Extension VS Code « Demo-ng Launcher »
#    Ouvre un terminal automatiquement au démarrage de l'instance : le shell
#    qui démarre affiche alors le menu (voir le bloc ajouté dans ~/.bashrc).
#    Installation « à la volée » depuis vscode-extension/ : copie des fichiers
#    dans le dossier des extensions de code-server + entrée du registre
#    extensions.json (format minimal écrit par code-server lui-même).
#    Aucun appel au CLI code-server : ça marche aussi bien avant le démarrage
#    du serveur (nouveau pod) que depuis un terminal.
# ---------------------------------------------------------------------------
install_launcher_extension() {
    local ext_src="$REPO_DIR/vscode-extension"
    [ -f "$ext_src/package.json" ] || return 0
    command -v jq >/dev/null 2>&1 || return 0

    local version
    version="$(jq -r '.version // empty' "$ext_src/package.json")"
    [ -n "$version" ] || return 0

    local ext_root="$HOME/.local/share/code-server/extensions"
    local ext_dir="$ext_root/demo-ng.launcher-$version-universal"
    local registry="$ext_root/extensions.json"

    # Déjà installée ? (on vérifie les fichiers réellement présents, pas
    # seulement le registre, qui peut contenir des entrées orphelines)
    if [ -f "$ext_dir/extension.js" ] \
        && jq -e '[.[] | select(.identifier.id == "demo-ng.launcher")] | length > 0' "$registry" >/dev/null 2>&1; then
        echo "ℹ️  Extension « Demo-ng » déjà installée (v$version)."
        return 0
    fi

    # 1) Fichiers de l'extension
    mkdir -p "$ext_dir"
    cp "$ext_src/package.json" "$ext_src/extension.js" "$ext_dir/"

    # 2) Entrée du registre des extensions (remplace l'eventuelle version
    #    précédente, orpheline ou non)
    touch "$registry" 2>/dev/null || true
    jq -e 'type == "array"' "$registry" >/dev/null 2>&1 || echo "[]" > "$registry"
    local uuid now_ms
    uuid="$(cat /proc/sys/kernel/random/uuid 2>/dev/null || echo "demo-ng-launcher-$(date +%s)")"
    now_ms="$(date +%s)000"
    jq --arg id "demo-ng.launcher" \
       --arg uuid "$uuid" \
       --arg version "$version" \
       --arg path "$ext_dir" \
       --arg rel "demo-ng.launcher-$version-universal" \
       --argjson ts "$now_ms" \
       '[.[] | select(.identifier.id != $id)] + [{
            identifier: { id: $id, uuid: $uuid },
            version: $version,
            location: { "$mid": 1, fsPath: $path, external: ("file://" + $path), path: $path, scheme: "file" },
            relativeLocation: $rel,
            metadata: { installedTimestamp: $ts, pinned: false, source: "local", targetPlatform: "universal", updated: false, private: false, isPreReleaseVersion: false, hasPreReleaseVersion: false }
        }]' "$registry" > "$registry.tmp" && mv "$registry.tmp" "$registry"

    # 3) Nettoyage des dossiers d'anciennes versions
    find "$ext_root" -maxdepth 1 -name 'demo-ng.launcher-*' ! -name "demo-ng.launcher-$version-universal" \
        -exec rm -rf {} + 2>/dev/null || true

    echo "✅ Extension « Demo-ng » installée (v$version) : un terminal « Demo-ng » s'ouvrira automatiquement au démarrage de VS Code."
}

install_launcher_extension

# ---------------------------------------------------------------------------
# 5. Ouverture directe dans le dossier du repo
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
# 6. Application immédiate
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

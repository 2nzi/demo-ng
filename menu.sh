#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# menu.sh — Lanceur interactif des scripts de démo (02 → 06)
#
#   ↑ / ↓   : naviguer dans la liste
#   Entrée  : lancer le script sélectionné
#   1-5     : sélectionner directement un script
#   q ou 0  : quitter le menu
#
# Usage :
#   ./menu.sh               (ou simplement : ouvrir un nouveau terminal
#                            dans le repo — init.sh le lance tout seul)
#   MENU_FORCE=1 ./menu.sh  (force le lancement hors terminal, pour tests)
# ---------------------------------------------------------------------------

set -u

# Ne se lance que dans un vrai terminal (stdin + stdout = TTY).
# MENU_FORCE=1 contourne ce contrôle (tests).
if [ -z "${MENU_FORCE:-}" ] && { [ ! -t 0 ] || [ ! -t 1 ]; }; then
    echo "menu.sh : terminal interactif requis (lance ./menu.sh depuis un terminal)." >&2
    exit 0
fi

MENU_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
cd "$MENU_DIR" || exit 1

# --- Interprète : venv du repo en priorité, sinon python système -----------
if [ -f "$MENU_DIR/.venv/bin/activate" ]; then
    # shellcheck disable=SC1091
    source "$MENU_DIR/.venv/bin/activate"
fi
if command -v python >/dev/null 2>&1; then
    PY=python
else
    PY=python3
fi

# --- Scripts de démo (dans l'ordre d'exécution) ----------------------------
# format : "fichier|description"
SCRIPTS=(
    "02_etl_spark.py|ETL Spark : Postgres → nettoyage → S3 (Parquet DVF)"
    "03_train_model.py|Entraînement du modèle (sklearn) + tracking MLflow"
    "04_get_S3.py|Lecture directe d'un CSV depuis S3 (pandas)"
    "05_get_S3_s3fs.py|Exploration S3 via s3fs (bucket INSEE)"
    "06_call_llm.py|Appel au LLM SSPCloud (clé LLM_API_KEY requise)"
)

n=${#SCRIPTS[@]}    # nombre de scripts
quit_idx=$n         # index de l'entrée « Quitter »

# Restaure le curseur à la sortie (même sur Ctrl+C).
trap 'printf "\e[?25h\n"' EXIT

draw() {
    printf '\e[2J\e[H'    # efface l'écran, curseur en haut
    printf '\e[?25l'      # masque le curseur

    printf '\n  \e[1mDemo-ng — lanceur de scripts\e[0m\n'
    if [ -f "$MENU_DIR/.deps-installing" ]; then
        printf '  \e[33m⏳ installation des dépendances en cours en arrière-plan —\e[0m\n'
        printf '  \e[33m   les scripts peuvent échouer encore quelques minutes\e[0m\n'
    elif [ -x "$MENU_DIR/.venv/bin/python" ]; then
        printf '  \e[2mPython : .venv du repo\e[0m\n'
    else
        printf '  \e[33m⚠ pas de .venv — lance « bash init.sh » pour installer les dépendances\e[0m\n'
    fi
    printf '\n'

    local i num entry file desc
    for i in "${!SCRIPTS[@]}"; do
        entry="${SCRIPTS[$i]}"
        file="${entry%%|*}"
        desc="${entry#*|}"
        num=$((i + 1))
        if [ "$i" -eq "$sel" ]; then
            printf '  \e[7m ❯ %d.  %-20s \e[0m %s\n' "$num" "$file" "$desc"
        else
            printf '    %d.  %-20s    %s\n' "$num" "$file" "$desc"
        fi
    done

    if [ "$sel" -eq "$quit_idx" ]; then
        printf '  \e[7m ❯ %d.  %-20s \e[0m\n' "$((n + 1))" "Quitter le menu"
    else
        printf '    %d.  %-20s\n' "$((n + 1))" "Quitter le menu"
    fi

    printf '\n  \e[2m↑/↓ : naviguer · Entrée : lancer · 1-%d : sélectionner · q : quitter\e[0m\n\n' "$n"
}

pause() {
    printf '\e[?25h\n'    # le curseur redevient visible pour la saisie
    if ! IFS= read -rp "Appuie sur Entrée pour revenir au menu… " _; then
        exit 0            # stdin fermé (Ctrl+D) : on sort du menu
    fi
}

run_selected() {
    local entry file rc pid start elapsed interrupted
    entry="${SCRIPTS[$sel]}"
    file="${entry%%|*}"

    if [ ! -f "$MENU_DIR/$file" ]; then
        printf '\e[?25h'
        printf 'Fichier introuvable : %s\n' "$MENU_DIR/$file"
        pause
        return
    fi

    printf '\e[?25h\n'
    printf '  ▶ Lancement de %s  (Ctrl+C pour interrompre)\n' "$file"
    printf '  ────────────────────────────────────────────────────────\n'

    # Le script tourne en arrière-plan : le menu peut ainsi afficher un
    # battement de cœur tant qu'il se tait, pour montrer que tout avance
    # (utile sur les appels longs et muets, ex. l'appel au LLM).
    "$PY" "$MENU_DIR/$file" &
    pid=$!
    interrupted=0

    # Sans job control, un job d'arrière-plan hérite de SIGINT ignoré :
    # le menu capture donc Ctrl+C et termine le script à la main.
    trap 'interrupted=1; kill -TERM "$pid" 2>/dev/null; pkill -TERM -P "$pid" 2>/dev/null || true' INT

    start=$SECONDS
    while kill -0 "$pid" 2>/dev/null; do
        sleep 1
        elapsed=$((SECONDS - start))
        # Premier battement de cœur à 5 s, puis tous les 15 s.
        if [ "$elapsed" -eq 5 ] || { [ "$elapsed" -gt 5 ] && [ $(( (elapsed - 5) % 15 )) -eq 0 ]; }; then
            printf '  ⏳ %s toujours en cours… (%d s écoulées)\n' "$file" "$elapsed"
        fi
    done
    wait "$pid"
    rc=$?
    trap - INT

    printf '  ────────────────────────────────────────────────────────\n'
    if [ "$interrupted" -eq 1 ]; then
        printf '  \e[33m⏹ %s interrompu (Ctrl+C).\e[0m\n' "$file"
    elif [ "$rc" -eq 0 ]; then
        printf '  \e[32m✔ %s terminé (code 0).\e[0m\n' "$file"
    else
        printf '  \e[31m✘ %s terminé avec le code %d.\e[0m\n' "$file" "$rc"
    fi
    pause
}

sel=0
while true; do
    draw

    # Lecture d'une touche. En cas de EOF (stdin fermé), on sort du menu
    # plutôt que de traiter cela comme une Entrée (boucle infinie).
    if ! IFS= read -rsn1 key; then
        exit 0
    fi

    # Touches fléchées : séquence d'échappement ESC [ A (haut) / ESC [ B (bas)
    if [ "$key" = $'\x1b' ]; then
        rest=""
        IFS= read -rsn2 -t 1 rest || rest=""
        case "$rest" in
            "[A") key="UP" ;;
            "[B") key="DOWN" ;;
            *)    key="ESC" ;;
        esac
    fi

    case "$key" in
        $'\r'|"")                        # Entrée
            if [ "$sel" -eq "$quit_idx" ]; then
                exit 0
            fi
            run_selected
            ;;
        UP)
            [ "$sel" -gt 0 ] && sel=$((sel - 1))
            ;;
        DOWN)
            [ "$sel" -lt "$quit_idx" ] && sel=$((sel + 1))
            ;;
        q|Q|0)
            exit 0
            ;;
        [1-9])
            if [ "$key" -le "$n" ]; then
                sel=$((key - 1))
            elif [ "$key" -eq "$((n + 1))" ]; then
                exit 0
            fi
            ;;
        *)
            : ;;                         # autre touche : ignorée
    esac
done
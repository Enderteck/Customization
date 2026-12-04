#!/usr/bin/env bash
# =============================================================================
#  install_orchis.sh
# -----------------------------------------------------------------------------
#  Télécharge, personnalise et installe le thème GTK/GNOME « Orchis ».
#
#  Étapes :
#    1. Clone la dernière version d'Orchis dans un dossier temporaire
#    2. Patch des SOURCES  : couleur d'accent personnalisée
#    3. Installation       : install.sh d'Orchis (mêmes options que update.sh)
#    4. Patch du CSS GTK4 installé :
#         a) suppression de l'override de police « monospace »
#            (c'est lui qui écrase la police choisie dans GNOME Builder)
#         b) suppression des sélecteurs .sidebar-label / .sidebar-icon,
#            retirés de GNOME 50 (équivalent de la PR #596 d'Orchis et de
#            l'ancien Patchorchis.py) — uniquement s'ils sont encore présents
#    5. Vérification, puis nettoyage du dossier temporaire
#
#  Variables d'environnement (toutes facultatives) :
#    FONT_MODE=remove|replace  remove  : supprime l'override de police (défaut)
#                              replace : le remplace par CUSTOM_FONT
#    CUSTOM_FONT=Monocraft     Police utilisée avec FONT_MODE=replace
#    ORCHIS_DEST=/chemin       Dossier d'installation (défaut : choix d'install.sh)
#    ORCHIS_URL=<url>          Dépôt à cloner (défaut : le dépôt officiel)
#    ORCHIS_DEBUG=1            Affiche en plus les déclarations de police restantes
#
#  Exemples :
#    ./install_orchis.sh
#    FONT_MODE=replace ./install_orchis.sh
# =============================================================================

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================

# Dépôt du thème
THEME_URL="${ORCHIS_URL:-https://github.com/vinceliuice/Orchis-theme.git}"

# Options transmises à install.sh (identiques à celles de update.sh)
INSTALL_OPTIONS=(-t orange -c dark -s standard -i fedora -l -f --tweaks solid black submenu)

# Dossier d'installation. Vide = on laisse install.sh choisir (~/.themes ou
# ~/.local/share/themes), comme avant.
DEST_DIR="${ORCHIS_DEST:-}"

# --- Couleur d'accent --------------------------------------------------------
# Fichier (relatif à la racine du dépôt) où se trouvent les oranges d'origine,
# anciennes valeurs à remplacer et nouvelle valeur.
COLOR_FILE="gtkrc.sh"
OLD_COLORS=("#F57C00" "#FB8C00")
NEW_COLOR="#FF7800"

# --- Police ------------------------------------------------------------------
# remove  : on retire l'override → chaque appli (Builder…) garde SA police
# replace : on remplace « monospace » par CUSTOM_FONT (solution de repli ;
#           attention, cette police s'imposera alors à toutes les applis)
FONT_MODE="${FONT_MODE:-remove}"
CUSTOM_FONT="${CUSTOM_FONT:-Monocraft}"

# =============================================================================
# OUTILS D'AFFICHAGE ET DE NETTOYAGE
# =============================================================================
info() { echo "$*"; }
ok()   { echo "✅ $*"; }
warn() { echo "⚠️  $*" >&2; }
die()  { echo "❌ $*" >&2; exit 1; }

WORK_DIR=""     # dossier temporaire où Orchis est cloné
REPO_DIR=""     # dépôt cloné (sous WORK_DIR)
STAMP_FILE=""   # fichier-témoin : sert à retrouver ce qui vient d'être installé

# Appelée automatiquement à la sortie du script (succès ou erreur).
cleanup() {
    if [[ -n "$WORK_DIR" ]]; then rm -rf "$WORK_DIR"; fi
    if [[ -n "$STAMP_FILE" ]]; then rm -f "$STAMP_FILE"; fi
    return 0
}

# =============================================================================
# 0. PRÉREQUIS
# =============================================================================
check_requirements() {
    local missing=() cmd

    for cmd in git sassc python3 find; do
        command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
    done
    if ((${#missing[@]} > 0)); then
        die "Commande(s) manquante(s) : ${missing[*]}  (Fedora : sudo dnf install git sassc python3)"
    fi

    case "$FONT_MODE" in
        remove|replace) ;;
        *) die "FONT_MODE invalide : « $FONT_MODE » (valeurs possibles : remove, replace)" ;;
    esac

    # En mode « replace », on prévient si la police n'est pas installée.
    # (pas de « grep -q » ici : avec pipefail, il ferait échouer le pipeline)
    if [[ "$FONT_MODE" == "replace" ]] && command -v fc-list >/dev/null 2>&1; then
        if ! fc-list : family | grep -iF "$CUSTOM_FONT" >/dev/null; then
            warn "La police « $CUSTOM_FONT » ne semble pas installée (vérifiez : fc-list | grep -i $CUSTOM_FONT)."
        fi
    fi
}

# =============================================================================
# 1. TÉLÉCHARGEMENT
# =============================================================================
download_theme() {
    info "🌐 Clonage de la dernière version d'Orchis..."
    git clone --depth 1 --quiet "$THEME_URL" "$REPO_DIR"
    ok "Téléchargement terminé."
    echo
}

# =============================================================================
# 2. PATCH DES SOURCES : COULEUR D'ACCENT
# =============================================================================
# Les oranges d'origine sont remplacés par NEW_COLOR dans COLOR_FILE
# (même logique que l'ancien update.sh, sans tenir compte de la casse).
patch_color() {
    local file="$REPO_DIR/$COLOR_FILE" old replaced=0

    info "🖌️  Personnalisation de la couleur d'accent (→ $NEW_COLOR)..."
    [[ -f "$file" ]] || die "Fichier introuvable dans le dépôt : $COLOR_FILE (la structure d'Orchis a changé ?)"

    for old in "${OLD_COLORS[@]}"; do
        if grep -qiF -- "$old" "$file"; then
            sed -i "s/${old}/${NEW_COLOR}/gI" "$file"
            replaced=$((replaced + 1))
        fi
    done

    if ((replaced > 0)); then
        ok "Couleur modifiée en « $NEW_COLOR »."
    else
        warn "Aucune des couleurs d'origine (${OLD_COLORS[*]}) trouvée dans $COLOR_FILE : couleur NON modifiée."
    fi
    echo
}

# =============================================================================
# 3. INSTALLATION
# =============================================================================
install_theme() {
    local args=("${INSTALL_OPTIONS[@]}")

    if [[ -n "$DEST_DIR" ]]; then
        mkdir -p "$DEST_DIR"
        args=(-d "$DEST_DIR" "${args[@]}")
    fi

    # Fichier-témoin créé AVANT l'installation : à l'étape suivante, on ne
    # patchera que les CSS plus récents que lui (= ceux qu'on vient de générer).
    STAMP_FILE=$(mktemp)

    info "🚀 Installation du thème (options : ${args[*]})..."
    # Sous-shell pour ne pas changer le dossier courant du script.
    ( cd "$REPO_DIR" && ./install.sh "${args[@]}" )
    ok "Thème installé."
    echo
}

# =============================================================================
# 4. PATCH DU CSS GTK4 INSTALLÉ
# =============================================================================

# Liste les gtk.css / gtk-dark.css (GTK4) qu'Orchis vient d'installer.
# On modifie les VRAIS fichiers du dossier du thème, jamais les liens
# ~/.config/gtk-4.0/gtk*.css (« sed -i » remplacerait le lien par un fichier).
find_installed_css() {
    local roots=() dir

    if [[ -n "$DEST_DIR" ]]; then
        roots=("$DEST_DIR")
    else
        roots=("$HOME/.themes" "${XDG_DATA_HOME:-$HOME/.local/share}/themes")
    fi

    for dir in "${roots[@]}"; do
        if [[ -d "$dir" ]]; then
            find -H "$dir" -maxdepth 3 -type f \
                -path '*/Orchis*/gtk-4.0/gtk*.css' -newer "$STAMP_FILE"
        fi
    done
}

patch_css() {
    local css_files=()

    info "🩹 Patch du CSS GTK4 (police + compatibilité GNOME 50/51)..."
    mapfile -t css_files < <(find_installed_css)

    if ((${#css_files[@]} == 0)); then
        die "Aucun gtk.css Orchis fraîchement installé trouvé (dossiers cherchés : ${DEST_DIR:-~/.themes, ~/.local/share/themes}). Patch non appliqué."
    fi

    # Le travail sur le CSS est fait en Python : retirer proprement un sélecteur
    # d'une liste (« a, b, c { … } ») est trop fragile avec sed.
    FONT_MODE="$FONT_MODE" CUSTOM_FONT="$CUSTOM_FONT" \
    python3 - "${css_files[@]}" <<'PYTHON'
import os
import re
import sys

FONT_MODE = os.environ.get("FONT_MODE", "remove")
CUSTOM_FONT = os.environ.get("CUSTOM_FONT", "Monocraft")
DEBUG = bool(os.environ.get("ORCHIS_DEBUG"))

# Une règle CSS « plate » :  <en-tête> { <déclarations> }
# (les @keyframes & co. contiennent des accolades imbriquées : seules leurs
#  règles internes sont vues, ce qui nous convient)
RULE = re.compile(r"([^{}]*)\{([^{}]*)\}")
# Commentaire CSS ou point-virgule : sert à isoler le DERNIER sélecteur d'un
# en-tête (un @define-color placé juste avant ne doit pas le masquer)
TOKEN = re.compile(r"/\*.*?\*/|;", re.S)
# Espaces et commentaires situés en tête d'un texte
LEAD = re.compile(r"(?:\s|/\*.*?\*/)*", re.S)

# Déclaration `font-family: …` ou `font: …` qui mentionne « monospace »
FONT_DECL = re.compile(
    r"(?<![\w-])(font-family|font)\s*:\s*([^;{}]*monospace[^;{}]*)(?:;|$)",
    re.I,
)
# Classes supprimées de GNOME 50 (sélecteur « .sidebar-label », pas « .sidebar-label-x »)
DEAD_CLASS = re.compile(r"\.sidebar-(?:label|icon)(?![\w-])")


def split_head(head):
    """Sépare l'en-tête d'une règle en (préfixe à conserver, liste de sélecteurs)."""
    cut = 0
    for m in TOKEN.finditer(head):
        if m.group(0) == ";":
            cut = m.end()
    rest = head[cut:]
    lead_len = len(LEAD.match(rest).group(0))
    return head[: cut + lead_len], rest[lead_len:]


def split_selectors(text):
    """Découpe « a, b:not(c, d), e » sur les virgules hors parenthèses."""
    parts, depth, cur = [], 0, []
    for ch in text:
        if ch in "([":
            depth += 1
        elif ch in ")]":
            depth -= 1
        if ch == "," and depth == 0:
            parts.append("".join(cur))
            cur = []
        else:
            cur.append(ch)
    parts.append("".join(cur))
    return parts


def font_replacement(m):
    """Que devient une déclaration de police « monospace » ?"""
    if FONT_MODE == "replace":
        if m.group(1).lower() == "font-family":
            return 'font-family: "%s";' % CUSTOM_FONT
        value = re.sub(r"monospace", '"%s"' % CUSTOM_FONT, m.group(2), flags=re.I)
        return "font: %s;" % value
    return ""  # mode « remove » : la déclaration disparaît


def patch_css(css, stats):
    def patch_rule(m):
        head, body = m.group(1), m.group(2)
        lead, selectors = split_head(head)

        # Rien à faire pour les règles @ (@keyframes, @media…) ni les en-têtes vides
        if not selectors.strip() or selectors.lstrip().startswith("@"):
            return m.group(0)

        label = " ".join(selectors.split())
        changed = False

        # (b) Sélecteurs visant les classes disparues de GNOME 50 : on retire
        #     ces sélecteurs-là de la liste, et la règle entière si plus rien ne reste.
        if DEAD_CLASS.search(selectors):
            kept = [s.strip() for s in split_selectors(selectors) if not DEAD_CLASS.search(s)]
            kept = [s for s in kept if s]
            stats["sidebar"].append(label)
            if not kept:
                return lead
            selectors = ",\n".join(kept) + " "
            changed = True

        # (a) Override de police « monospace »
        new_body, n = FONT_DECL.subn(font_replacement, body)
        if n:
            stats["font"].append(label)
            changed = True
            if FONT_MODE == "remove" and not new_body.strip():
                return lead  # règle vidée par notre patch : on la supprime
            body = new_body

        if not changed:
            return m.group(0)
        return "%s%s{%s}" % (lead, selectors, body)

    return RULE.sub(patch_rule, css)


def font_rules(css, limit=15):
    """(Diagnostic) liste les déclarations de police présentes dans le CSS."""
    found = []
    for m in RULE.finditer(css):
        selectors = " ".join(split_head(m.group(1))[1].split())[:70]
        for d in re.finditer(r"(?<![\w-])font(?:-family)?\s*:[^;{}]*", m.group(2)):
            line = "%s  →  %s" % (selectors, " ".join(d.group(0).split()))
            if line not in found:
                found.append(line)
    return found[:limit]


def balance(text):
    return text.count("{") - text.count("}")


def main(paths):
    font_rules_hit, sidebar_rules_hit = [], []
    last_css = ""

    for path in paths:
        with open(path, encoding="utf-8") as f:
            css = f.read()

        stats = {"font": [], "sidebar": []}
        new_css = patch_css(css, stats)

        # Garde-fou : on n'écrit rien si le patch a déséquilibré les accolades.
        if balance(new_css) != balance(css):
            print("❌ %s : accolades déséquilibrées après patch, fichier laissé intact." % path)
            sys.exit(1)
        if new_css != css:
            with open(path, "w", encoding="utf-8") as f:
                f.write(new_css)

        print("   • %s/%s : %d règle(s) de police, %d règle(s) sidebar modifiée(s)" % (
            os.path.basename(os.path.dirname(os.path.dirname(path))),
            os.path.basename(path), len(stats["font"]), len(stats["sidebar"])))

        for label in stats["font"]:
            if label not in font_rules_hit:
                font_rules_hit.append(label)
        for label in stats["sidebar"]:
            if label not in sidebar_rules_hit:
                sidebar_rules_hit.append(label)
        last_css = new_css

    print()

    # --- Bilan : police -------------------------------------------------------
    if font_rules_hit:
        action = "supprimé" if FONT_MODE == "remove" else "remplacé par « %s »" % CUSTOM_FONT
        print("✅ Override de police %s dans :" % action)
        for label in font_rules_hit[:10]:
            print("     - %s" % label[:100])
    else:
        print("⚠️  Aucun override de police « monospace » trouvé dans le CSS généré.")
        print("   Soit il n'existe plus dans cette version d'Orchis, soit il utilise une autre forme.")
        print("   Déclarations de police présentes dans le thème :")
        for line in font_rules(last_css):
            print("     - %s" % line)

    # --- Bilan : sidebar (PR #596) -------------------------------------------
    if sidebar_rules_hit:
        print("✅ Sélecteurs .sidebar-label / .sidebar-icon retirés (%d règle(s))." % len(sidebar_rules_hit))
    else:
        print("ℹ️  Aucune référence à .sidebar-label / .sidebar-icon : correctif GNOME 50 inutile "
              "(déjà intégré dans Orchis ?).")

    if DEBUG and font_rules_hit:
        print("\n[debug] Déclarations de police restantes :")
        for line in font_rules(last_css, limit=40):
            print("     - %s" % line)


main(sys.argv[1:])
PYTHON
    echo
}

# =============================================================================
# 5. VÉRIFICATION FINALE
# =============================================================================
# Contrôle le fichier réellement chargé par les applis libadwaita
# (~/.config/gtk-4.0/gtk*.css, lien posé par l'option -l d'install.sh).
verify_result() {
    local name link target left

    for name in gtk.css gtk-dark.css; do
        link="$HOME/.config/gtk-4.0/$name"
        [[ -e "$link" ]] || continue
        target=$(readlink -f "$link")

        if [[ "$FONT_MODE" == "remove" ]]; then
            left=$(grep -ciE '(^|[^[:alnum:]_-])font(-family)?[[:space:]]*:[^;{}]*monospace' "$target" || true)
            if [[ "$left" == "0" ]]; then
                ok "$name → $target : plus aucun override monospace."
            else
                warn "$name → $target : $left override(s) monospace encore présent(s) !"
            fi
        else
            ok "$name → $target"
        fi
    done
}

# =============================================================================
# PROGRAMME PRINCIPAL
# =============================================================================
main() {
    echo "🎨 Installation du thème GTK Orchis"
    if command -v gnome-shell >/dev/null 2>&1; then
        echo "🖥️  $(gnome-shell --version 2>/dev/null || echo 'GNOME Shell (version inconnue)')"
    fi
    echo "----------------------------------------------------"

    check_requirements

    WORK_DIR=$(mktemp -d)
    trap cleanup EXIT
    REPO_DIR="$WORK_DIR/Orchis-theme"

    download_theme
    patch_color
    install_theme
    patch_css
    verify_result

    echo
    echo "🎉 Terminé ! Orchis est installé et personnalisé."
    echo "   Relancez les applications GTK4 (GNOME Builder…) pour appliquer les changements."
}

# Ne lance main() que si le fichier est exécuté (pas s'il est « sourcé »).
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi

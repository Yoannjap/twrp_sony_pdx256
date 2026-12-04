#!/data/data/com.termux/files/usr/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# TWRP yoannjap — installation depuis le téléphone (Termux + root), sans PC.
#
#   twrp-yoannjap.sh telecharger     récupère la dernière version publiée sur GitHub et l'installe
#   twrp-yoannjap.sh [fichier.img]   installe une image déjà présente sur le téléphone
#   twrp-yoannjap.sh restaurer [f]   remet la recovery sauvegardée (la plus ancienne = d'origine)
#   twrp-yoannjap.sh etat            affiche le slot actif et l'empreinte de la recovery en place
#
# Options : --les-deux-slots (écrit aussi sur le slot inactif), --oui (sans questions).
#
# Mise à jour du script lui-même :
#   curl -fsSL -o ~/twrp-yoannjap.sh https://raw.githubusercontent.com/Yoannjap/twrp_sony_pdx256/twrp-14.1/tools/phone/twrp-yoannjap.sh

set -eu

DEPOT="Yoannjap/twrp_sony_pdx256"
MOTIF='twrp-*yoannjap*-pdx256-*.img'
DL=/storage/emulated/0/Download
SD=/storage/6664-3562
SAUV_SD="$SD/Backups/TWRP"
SAUV_INT="$DL/TWRP-sauvegardes"
# Dossier privé de Termux : le tri automatique des téléchargements n'y touche pas.
CACHE="${HOME:-/data/data/com.termux/files/home}/.cache/twrp-yoannjap"

action=installer
deux_slots=0
oui=0
fichier=""
attendu=""
for a in "$@"; do
  case "$a" in
    telecharger|restaurer|etat|installer) action=$a ;;
    --les-deux-slots) deux_slots=1 ;;
    --oui) oui=1 ;;
    *) fichier=$a ;;
  esac
done

err() { printf '\033[31mERREUR :\033[0m %s\n' "$*" >&2; exit 1; }
info() { printf '\033[36m•\033[0m %s\n' "$*"; }
ok() { printf '\033[32m✓\033[0m %s\n' "$*"; }
demander() {
  [ "$oui" = 1 ] && return 0
  printf '%s [o/N] ' "$1"; read -r rep
  case "$rep" in o|O|oui|Oui|OUI) return 0 ;; *) return 1 ;; esac
}
# Commandes root, avec un PATH connu (outils Termux, sinon ceux d'Android).
r() { su -c "PATH=/data/data/com.termux/files/usr/bin:/system/bin:/system/xbin:/vendor/bin; $*"; }

command -v su >/dev/null 2>&1 || err "su introuvable : accordez le root à Termux dans KernelSU."
r true 2>/dev/null || err "Le root est refusé : autorisez Termux dans le gestionnaire KernelSU."

# Xperia 1 VII : nom de code pdx256, modèles XQ-FS54 / XQ-FS72 / XQ-FS44.
# Selon le firmware, Android l'appelle « pdx256 », « XQ-FS » ou « XQ-FS54 ».
est_1vii=0
for p in ro.product.vendor.device ro.product.device ro.product.odm.device ro.product.board \
         ro.product.vendor.model ro.product.model ro.boot.hardware.sku; do
  v=$(getprop "$p" 2>/dev/null || true)
  case "$v" in pdx256|Pdx256|PDX256|XQ-FS|XQ-FS[0-9][0-9]) est_1vii=1; break ;; esac
done
[ "$est_1vii" = 1 ] || err "Appareil non reconnu comme Xperia 1 VII ($(getprop ro.product.model), $(getprop ro.product.device))."

slot=$(getprop ro.boot.slot_suffix)
case "$slot" in _a) autre=_b ;; _b) autre=_a ;; *) err "Slot actif inconnu (« $slot »)." ;; esac
cible="/dev/block/by-name/recovery$slot"
r "test -b $cible" || err "Partition $cible absente."
taille_part=$(r "blockdev --getsize64 $cible" | tr -d '\r')
[ -n "$taille_part" ] || err "Taille de la partition illisible."

if r "test -d '$SD'" 2>/dev/null; then
  SAUV="$SAUV_SD"
else
  SAUV="$SAUV_INT"
  info "Carte SD absente : sauvegarde dans la mémoire interne ($SAUV)."
fi

empreinte_part() { r "head -c $1 $2 | sha256sum" | cut -d' ' -f1; }

# --- Cherche un fichier par son nom exact : Download (et sous-dossiers), SD, cache.
#     Plusieurs essais : le tri automatique peut le déplacer à ce moment-là.
localiser() {
  n=$1
  for essai in 1 2 3 4 5; do
    f=$(find "$DL" "$SD/Backups" "$CACHE" -type f -name "$n" 2>/dev/null | head -n 1)
    [ -n "$f" ] && { echo "$f"; return 0; }
    [ "$essai" = 5 ] || sleep 2
  done
  return 1
}

# --- La plus récente image TWRP yoannjap, où qu'elle soit rangée.
trouver_image() {
  f=$(find "$DL" "$SD/Backups" "$CACHE" -type f -name "$MOTIF" 2>/dev/null \
        | awk -F/ '{print $NF "\t" $0}' | sort | tail -n 1 | cut -f2-)
  [ -n "$f" ] && { echo "$f"; return 0; }
  return 1
}

# --- Empreinte attendue : fichier .sha256 voisin, sinon même nom ailleurs.
empreinte_attendue() {
  s="$1.sha256"
  [ -f "$s" ] || s=$(localiser "$(basename "$1").sha256") || return 1
  cut -d' ' -f1 < "$s"
}

# --- Vérifie qu'un fichier est bien une image de recovery TWRP utilisable ici.
verifier_image() {
  img=$1; att=$2
  [ -f "$img" ] || err "Fichier introuvable : $img"
  t=$(wc -c < "$img" | tr -d ' ')
  [ "$t" = "$taille_part" ] || err "Taille $t octets ≠ partition ($taille_part) : image refusée."
  [ "$(head -c 8 "$img")" = "ANDROID!" ] || err "Ce n'est pas une image de démarrage Android."
  noyau=$(od -An -tu4 -j8 -N4 "$img" | tr -d ' ')
  version=$(od -An -tu4 -j40 -N4 "$img" | tr -d ' ')
  [ "$noyau" = 0 ] && [ "$version" = 4 ] || err "Format inattendu (en-tête v$version, noyau $noyau) : refusée."
  [ "$(sha256sum "$img" | cut -d' ' -f1)" = "$att" ] || err "Empreinte SHA-256 différente : fichier abîmé ou modifié."
  ok "Image vérifiée (format v4 sans noyau, 100 Mio, SHA-256 conforme)."
}

# --- Sauvegarde la recovery d'un slot (sans doublon si déjà sauvegardée à l'identique).
sauvegarder() {
  s=$1
  part="/dev/block/by-name/recovery$s"
  r "mkdir -p '$SAUV'" || err "Impossible de créer $SAUV."
  e=$(empreinte_part "$taille_part" "$part")
  if r "grep -l '^$e' '$SAUV'/*.img.sha256" >/dev/null 2>&1; then
    ok "recovery$s déjà sauvegardée à l'identique, rien à refaire."
    return 0
  fi
  nom="$SAUV/recovery$s-$(date +%Y%m%d-%H%M%S).img"
  info "Sauvegarde de recovery$s vers $nom…"
  r "dd if=$part of='$nom' bs=4M && sync" 2>/dev/null || err "Échec de la sauvegarde : rien n'a été écrit."
  [ "$(r "sha256sum '$nom'" | cut -d' ' -f1)" = "$e" ] || err "Sauvegarde illisible : arrêt, rien n'a été écrit."
  r "echo '$e  $(basename "$nom")' > '$nom.sha256'"
  ok "Sauvegarde vérifiée."
}

# --- Écrit une image vérifiée sur la recovery d'un slot, puis relit pour contrôler.
ecrire() {
  img=$1; s=$2
  part="/dev/block/by-name/recovery$s"
  info "Écriture sur recovery$s…"
  r "dd if='$img' of=$part bs=4M conv=fsync" 2>/dev/null || err "Échec de l'écriture sur recovery$s ! Lancez « restaurer »."
  [ "$(empreinte_part "$taille_part" "$part")" = "$attendu" ] || err "Relecture différente sur recovery$s ! Lancez « restaurer »."
  ok "recovery$s écrite et relue à l'identique."
}

# --- Après installation : une seule copie de l'image, sur la carte SD.
ranger() {
  case "$fichier" in "$SD"/*) return 0 ;; esac
  n=$(basename "$fichier")
  if [ "$SAUV" = "$SAUV_SD" ]; then
    r "mkdir -p '$SAUV' && mv -f '$fichier' '$SAUV/$n' && echo '$attendu  $n' > '$SAUV/$n.sha256'" \
      && ok "Image rangée dans $SAUV (mémoire interne libérée)."
  else
    case "$fichier" in "$CACHE"/*) rm -f "$fichier"; ok "Copie temporaire supprimée." ;; esac
  fi
  rm -f "$CACHE"/*.part "$CACHE"/*.sha256 2>/dev/null || true
}

case "$action" in
  etat)
    info "Slot actif : $slot — partition $cible ($taille_part octets)"
    info "Empreinte actuelle : $(empreinte_part "$taille_part" "$cible")"
    info "Sauvegardes : $SAUV"
    r "ls -l '$SAUV'" 2>/dev/null || true
    exit 0 ;;

  telecharger)
    command -v curl >/dev/null 2>&1 || err "curl manquant : pkg install -y curl"
    info "Recherche de la dernière version sur github.com/$DEPOT…"
    json=$(curl -fsSL "https://api.github.com/repos/$DEPOT/releases/latest") || err "Aucune version publiée trouvée."
    urls=$(printf '%s' "$json" | grep -o '"browser_download_url": *"[^"]*"' | sed 's/.*"\(https[^"]*\)"/\1/')
    url_img=$(printf '%s\n' "$urls" | grep '\.img$' | head -n 1)
    url_sha=$(printf '%s\n' "$urls" | grep '\.img\.sha256$' | head -n 1)
    [ -n "$url_img" ] && [ -n "$url_sha" ] || err "La version publiée ne contient pas d'image."
    nom=$(basename "$url_img")
    case "$nom" in twrp-*-pdx256-*.img) ;; *) err "Nom de fichier inattendu : $nom" ;; esac
    mkdir -p "$CACHE"
    curl -fsSL -o "$CACHE/$nom.sha256" "$url_sha" || err "Empreinte introuvable sur GitHub."
    attendu=$(cut -d' ' -f1 < "$CACHE/$nom.sha256")
    info "Dernière version : $nom"
    # Déjà téléchargée (même rangée ailleurs par le tri) ? On la réutilise.
    fichier=$(find "$DL" "$SD/Backups" -type f -name "$nom" 2>/dev/null | while IFS= read -r c; do
                [ "$(sha256sum "$c" | cut -d' ' -f1)" = "$attendu" ] && { echo "$c"; break; }
              done)
    if [ -n "$fichier" ]; then
      ok "Déjà sur le téléphone : $fichier"
    else
      info "Téléchargement (100 Mio)…"
      curl -fL --retry 3 --progress-bar -o "$CACHE/$nom.part" "$url_img" || err "Téléchargement interrompu."
      mv "$CACHE/$nom.part" "$CACHE/$nom"
      fichier="$CACHE/$nom"
      ok "Téléchargé."
    fi ;;
esac

if [ "$action" = restaurer ]; then
  if [ -z "$fichier" ]; then
    # La plus ancienne sauvegarde de ce slot = la recovery Sony d'origine.
    fichier=$(r "ls '$SAUV'/recovery$slot-*.img" 2>/dev/null | sort | head -n 1)
    [ -n "$fichier" ] || err "Aucune sauvegarde de recovery$slot dans $SAUV."
  fi
  t=$(r "wc -c < '$fichier'" | tr -d ' ')
  [ "$t" = "$taille_part" ] || err "Taille de la sauvegarde incorrecte."
  e=$(r "cut -d' ' -f1 < '$fichier.sha256'")
  [ "$(r "sha256sum '$fichier'" | cut -d' ' -f1)" = "$e" ] || err "Sauvegarde abîmée (empreinte)."
  demander "Remettre $(basename "$fichier") sur recovery$slot ?" || exit 0
  r "dd if='$fichier' of=$cible bs=4M conv=fsync" 2>/dev/null || err "Échec de l'écriture : relancez « restaurer »."
  [ "$(empreinte_part "$taille_part" "$cible")" = "$e" ] || err "Relecture différente !"
  ok "Recovery d'origine remise sur le slot $slot."
  exit 0
fi

# --- Installation
if [ -z "$fichier" ]; then
  fichier=$(trouver_image) || err "Aucune image TWRP yoannjap sur le téléphone. Lancez : ~/twrp-yoannjap.sh telecharger"
fi
[ -f "$fichier" ] || fichier=$(localiser "$(basename "$fichier")") || err "Fichier introuvable : $fichier"
[ -n "$attendu" ] || attendu=$(empreinte_attendue "$fichier") \
  || err "Fichier d'empreinte $(basename "$fichier").sha256 introuvable. Lancez : ~/twrp-yoannjap.sh telecharger"
info "Image : $fichier"
verifier_image "$fichier" "$attendu"
info "Slot actif : $slot. Android et le noyau (boot) ne sont pas modifiés."
sauvegarder "$slot"
if [ "$deux_slots" = 1 ]; then sauvegarder "$autre"; fi
if [ "$deux_slots" = 1 ]; then quoi="recovery$slot et recovery$autre"; else quoi="recovery$slot"; fi
demander "Écrire TWRP sur $quoi ?" || { info "Annulé, rien n'a été écrit."; exit 0; }
ecrire "$fichier" "$slot"
if [ "$deux_slots" = 1 ]; then ecrire "$fichier" "$autre"; fi
ranger

if demander "Redémarrer maintenant dans TWRP ?"; then
  r "reboot recovery"
else
  info "Plus tard : su -c 'reboot recovery'"
fi

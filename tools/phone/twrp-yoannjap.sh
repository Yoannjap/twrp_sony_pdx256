#!/data/data/com.termux/files/usr/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# TWRP yoannjap — installation depuis le téléphone (Termux + root), sans PC.
#
#   twrp-yoannjap.sh                 installe la dernière image trouvée sur le téléphone
#   twrp-yoannjap.sh telecharger     récupère d'abord la dernière version publiée sur GitHub
#   twrp-yoannjap.sh restaurer [f]   remet la recovery sauvegardée (la plus ancienne = d'origine)
#   twrp-yoannjap.sh etat            affiche le slot actif et l'empreinte de la recovery en place
#
# Options : --les-deux-slots (écrit aussi sur le slot inactif), --oui (sans questions).

set -eu

DEPOT="Yoannjap/twrp_sony_pdx256"
MOTIF='twrp-*yoannjap*-pdx256-*.img'
DL=/storage/emulated/0/Download
SD=/storage/6664-3562
SAUV_SD="$SD/Backups/TWRP"
SAUV_INT="$DL/TWRP-sauvegardes"

action=installer
deux_slots=0
oui=0
fichier=""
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
  printf '%s [o/N] ' "$1"; read -r r
  case "$r" in o|O|oui|Oui|OUI) return 0 ;; *) return 1 ;; esac
}
r() { su -c "$*"; }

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

if r "test -d '$SD'" 2>/dev/null; then
  SAUV="$SAUV_SD"
else
  SAUV="$SAUV_INT"
  info "Carte SD absente : sauvegarde dans la mémoire interne ($SAUV)."
fi

empreinte_part() { r "head -c $1 $2 | sha256sum" | cut -d' ' -f1; }

# --- Vérifie qu'un fichier est bien une image de recovery TWRP utilisable ici.
verifier_image() {
  img=$1
  [ -f "$img" ] || err "Fichier introuvable : $img"
  t=$(wc -c < "$img" | tr -d ' ')
  [ "$t" = "$taille_part" ] || err "Taille $t octets ≠ partition ($taille_part) : image refusée."
  magie=$(head -c 8 "$img")
  [ "$magie" = "ANDROID!" ] || err "Ce n'est pas une image de démarrage Android."
  noyau=$(od -An -tu4 -j8 -N4 "$img" | tr -d ' ')
  version=$(od -An -tu4 -j40 -N4 "$img" | tr -d ' ')
  [ "$noyau" = 0 ] && [ "$version" = 4 ] || err "Format inattendu (en-tête v$version, noyau $noyau) : refusée."
  somme="$img.sha256"
  [ -f "$somme" ] || err "Fichier d'empreinte absent : $somme (téléchargez aussi le .img.sha256)."
  attendu=$(cut -d' ' -f1 < "$somme")
  reel=$(sha256sum "$img" | cut -d' ' -f1)
  [ "$attendu" = "$reel" ] || err "Empreinte SHA-256 différente : fichier abîmé ou modifié."
  ok "Image vérifiée (format v4 sans noyau, 100 Mio, SHA-256 conforme)."
}

# --- Cherche la dernière image dans Download (et sous-dossiers), puis sur la SD.
trouver_image() {
  # La plus récente d'après la date du nom de fichier, où qu'elle soit rangée.
  f=$(for d in "$DL" "$SD/Backups"; do
        [ -d "$d" ] && find "$d" -type f -name "$MOTIF" 2>/dev/null
      done | awk -F/ '{print $NF "\t" $0}' | sort | tail -n 1 | cut -f2-)
  [ -n "$f" ] && { echo "$f"; return 0; }
  return 1
}

# --- Sauvegarde la recovery d'un slot (sans doublon si déjà sauvegardée à l'identique).
sauvegarder() {
  s=$1
  part="/dev/block/by-name/recovery$s"
  r "mkdir -p '$SAUV'"
  e=$(empreinte_part "$taille_part" "$part")
  if r "ls '$SAUV'/*.img.sha256" >/dev/null 2>&1 && r "grep -l '^$e' '$SAUV'/*.img.sha256" >/dev/null 2>&1; then
    ok "Recovery$s déjà sauvegardée à l'identique, rien à refaire."
    return 0
  fi
  nom="$SAUV/recovery$s-$(date +%Y%m%d-%H%M%S).img"
  info "Sauvegarde de recovery$s vers $nom…"
  r "dd if=$part of='$nom' bs=4M status=none && sync"
  [ "$(r "sha256sum '$nom'" | cut -d' ' -f1)" = "$e" ] || err "Sauvegarde illisible : arrêt, rien n'a été écrit."
  r "echo '$e  $(basename "$nom")' > '$nom.sha256'"
  ok "Sauvegarde vérifiée."
}

# --- Écrit une image vérifiée sur la recovery d'un slot, puis relit pour contrôler.
ecrire() {
  img=$1; s=$2
  part="/dev/block/by-name/recovery$s"
  info "Écriture sur recovery$s…"
  r "dd if='$img' of=$part bs=4M conv=fsync status=none"
  attendu=$(sha256sum "$img" | cut -d' ' -f1)
  [ "$(empreinte_part "$taille_part" "$part")" = "$attendu" ] || err "Relecture différente sur recovery$s ! Lancez « restaurer »."
  ok "recovery$s écrite et relue à l'identique."
}

case "$action" in
  etat)
    info "Slot actif : $slot — partition $cible ($taille_part octets)"
    info "Empreinte actuelle : $(empreinte_part "$taille_part" "$cible")"
    info "Sauvegardes : $SAUV"
    r "ls -l '$SAUV'" 2>/dev/null || true
    exit 0 ;;

  telecharger)
    command -v curl >/dev/null 2>&1 || err "curl manquant : pkg install curl"
    info "Recherche de la dernière version sur github.com/$DEPOT…"
    json=$(curl -fsSL "https://api.github.com/repos/$DEPOT/releases/latest") || err "Aucune version publiée trouvée."
    urls=$(printf '%s' "$json" | grep -o '"browser_download_url": *"[^"]*\.img\(\.sha256\)\?"' | sed 's/.*"\(https[^"]*\)"/\1/')
    [ -n "$urls" ] || err "La version publiée ne contient pas d'image."
    mkdir -p "$DL"
    for u in $urls; do
      n=$(basename "$u")
      case "$n" in twrp-*-pdx256-*.img|twrp-*-pdx256-*.img.sha256) ;; *) err "Nom de fichier inattendu : $n" ;; esac
      info "Téléchargement de $n"
      curl -fL --retry 3 -o "$DL/$n.part" "$u" && mv "$DL/$n.part" "$DL/$n"
    done
    ok "Téléchargé dans Download. Suite : installation."
    action=installer ;;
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
  r "dd if='$fichier' of=$cible bs=4M conv=fsync status=none"
  [ "$(empreinte_part "$taille_part" "$cible")" = "$e" ] || err "Relecture différente !"
  ok "Recovery d'origine remise sur le slot $slot."
  exit 0
fi

# --- Installation
[ -n "$fichier" ] || fichier=$(trouver_image) || err "Aucune image $MOTIF dans Download ni sur la SD. Lancez : twrp-yoannjap.sh telecharger"
info "Image : $fichier"
verifier_image "$fichier"
info "Slot actif : $slot. Android et le noyau (boot) ne sont pas modifiés."
sauvegarder "$slot"
[ "$deux_slots" = 1 ] && sauvegarder "$autre"
demander "Écrire TWRP sur recovery$slot$( [ "$deux_slots" = 1 ] && echo " et recovery$autre") ?" || { info "Annulé, rien n'a été écrit."; exit 0; }
ecrire "$fichier" "$slot"
[ "$deux_slots" = 1 ] && ecrire "$fichier" "$autre"

# Libère la mémoire interne : l'image installée part sur la SD si elle y est.
case "$fichier" in
  "$DL"/*) if [ "$SAUV" = "$SAUV_SD" ]; then
             r "mv '$fichier' '$fichier.sha256' '$SAUV/'" && ok "Image rangée dans $SAUV (mémoire interne libérée)."
           fi ;;
esac

if demander "Redémarrer maintenant dans TWRP ?"; then
  r "reboot recovery"
else
  info "Plus tard : su -c 'reboot recovery'"
fi

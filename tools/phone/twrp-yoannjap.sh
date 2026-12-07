#!/data/data/com.termux/files/usr/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# TWRP yoannjap — installation depuis le téléphone (Termux + root), sans PC.
#
#   twrp-yoannjap.sh telecharger     récupère la dernière version publiée sur GitHub et l'installe
#   twrp-yoannjap.sh [fichier.img]   installe une image déjà présente sur le téléphone
#   twrp-yoannjap.sh restaurer [f]   remet la recovery sauvegardée (la plus ancienne = d'origine)
#   twrp-yoannjap.sh etat            affiche le slot actif et l'empreinte de la recovery en place
#   twrp-yoannjap.sh horloge         (ré)installe seulement le petit script d'heure pour TWRP
#   twrp-yoannjap.sh garde           (ré)installe seulement la garde : TWRP remis après une mise à jour
#   twrp-yoannjap.sh sans-garde      retire la garde (la recovery n'est plus surveillée)
#
# Depuis la v5 : TWRP est écrit sur les deux slots, et une garde KernelSU le remet
# au démarrage d'Android si une mise à jour Sony ou une ROM a remplacé la recovery.
# Options : --un-slot (écrit seulement sur le slot actif), --oui (sans questions).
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
deux_slots=1
oui=0
fichier=""
attendu=""
for a in "$@"; do
  case "$a" in
    telecharger|restaurer|etat|installer|horloge|garde|sans-garde) action=$a ;;
    --les-deux-slots) deux_slots=1 ;;
    --un-slot) deux_slots=0 ;;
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

# Heure exacte dans TWRP : l'horloge matérielle du téléphone compte depuis 1971 ;
# Android garde l'écart dans ses données chiffrées, que TWRP ne lit pas toujours.
# Ce petit script KernelSU note l'écart sur la carte microSD (TWRP/horloge.txt)
# au démarrage d'Android puis toutes les 12 h ; TWRP le relit à son lancement.
HORLOGE=/data/adb/service.d/twrp-yoannjap-horloge.sh
installer_horloge() {
  r "mkdir -p /data/adb/service.d && cat > $HORLOGE" <<'SCRIPT'
#!/system/bin/sh
# TWRP yoannjap : écart entre l'horloge matérielle et l'heure d'Android, pour TWRP,
# et liste des versions Sony à anti-retour (TWRP/anti-retour.txt).
# Lancé par KernelSU au démarrage ; « sh ce-script une-fois » note l'écart et s'arrête.
noter() {
  carte=""
  for d in /mnt/media_rw/*; do [ -d "$d/TWRP" ] && { carte=$d; break; }; done
  if [ -z "$carte" ]; then for d in /mnt/media_rw/*; do [ -d "$d" ] && { carte=$d; break; }; done; fi
  rtc=$(cat /sys/class/rtc/rtc0/since_epoch 2>/dev/null)
  [ -n "$carte" ] && [ -n "$rtc" ] || return 1
  mkdir -p "$carte/TWRP" && echo $(( $(date +%s) - rtc )) > "$carte/TWRP/horloge.txt"
  liste_anti_retour "$carte"
  return 0
}
# Liste des versions Sony qui relèvent l'anti-retour (tenue chaque semaine dans le
# dépôt) : TWRP la lit avant un retour à un système plus ancien. curl de Termux.
liste_anti_retour() {
  p=/data/data/com.termux/files/usr
  [ -x "$p/bin/curl" ] || return 0
  LD_LIBRARY_PATH=$p/lib "$p/bin/curl" -fsS --max-time 60 -o "$1/TWRP/anti-retour.tmp" \
    https://raw.githubusercontent.com/Yoannjap/twrp_sony_pdx256/twrp-14.1/tools/phone/anti-retour.txt \
    && grep -q '^# verifie=' "$1/TWRP/anti-retour.tmp" && mv -f "$1/TWRP/anti-retour.tmp" "$1/TWRP/anti-retour.txt"
  rm -f "$1/TWRP/anti-retour.tmp"
}
if [ "$1" = une-fois ]; then noter; exit $?; fi
(
n=0
while [ "$(getprop sys.boot_completed)" != 1 ]; do
  n=$((n + 1)); [ "$n" -gt 180 ] && exit 0; sleep 5
done
while :; do noter; sleep 43200; done
) &
SCRIPT
  r "chmod 755 $HORLOGE" || err "Impossible d'installer le script d'heure."
  # première écriture tout de suite, sans attendre le prochain démarrage
  if r "sh $HORLOGE une-fois"; then
    ok "Heure exacte pour TWRP : script installé, écart noté sur la carte."
  else
    info "Script d'heure installé ; l'écart sera noté au prochain démarrage d'Android."
  fi
}


# Garde : à chaque démarrage d'Android, si une mise à jour (OTA Sony, ROM) a remplacé
# la recovery d'un slot, TWRP yoannjap y est remis depuis l'image rangée sur la carte
# (vérifiée par son empreinte), écrit puis relu. Ne lit que 4 Mio par slot quand
# rien n'a changé. Journal : /data/adb/twrp-yoannjap/garde.log
GARDE=/data/adb/service.d/twrp-yoannjap-garde.sh
GARDE_CONF=/data/adb/twrp-yoannjap/garde.conf
installer_garde() {
  [ "$SAUV" = "$SAUV_SD" ] || { info "Garde non installée : il faut la carte microSD pour y garder l'image de TWRP."; return 0; }
  n=$(basename "$fichier")
  r "mkdir -p /data/adb/twrp-yoannjap && chmod 700 /data/adb/twrp-yoannjap && printf 'NOM=%s\nSHA=%s\n' '$n' '$attendu' > $GARDE_CONF && chmod 600 $GARDE_CONF" \
    || err "Impossible d'écrire la configuration de la garde."
  r "mkdir -p /data/adb/service.d && cat > $GARDE" <<'SCRIPT'
#!/system/bin/sh
# TWRP yoannjap : garde de la recovery (installée par twrp-yoannjap.sh, retirée par
# « twrp-yoannjap.sh sans-garde » ou « restaurer »).
C=/data/adb/twrp-yoannjap/garde.conf
L=/data/adb/twrp-yoannjap/garde.log
note() { echo "$(date '+%d/%m/%Y %H:%M:%S') $*" >> "$L"; tail -n 60 "$L" > "$L.t" && mv -f "$L.t" "$L"; }
verifier() {
  [ -f "$C" ] || return 0
  nom=$(sed -n 's/^NOM=//p' "$C"); sha=$(sed -n 's/^SHA=//p' "$C")
  case "$nom" in twrp-*yoannjap*-pdx256-*.img) ;; *) note "configuration illisible"; return 1 ;; esac
  img=""
  for d in /mnt/media_rw/*; do [ -f "$d/Backups/TWRP/$nom" ] && { img="$d/Backups/TWRP/$nom"; break; }; done
  [ -n "$img" ] || { note "image $nom absente de la carte : rien vérifié"; return 0; }
  [ "$(head -c 8 "$img")" = "ANDROID!" ] || { note "image $nom illisible"; return 1; }
  ref=$(head -c 4194304 "$img" | sha256sum | cut -d' ' -f1)
  entiere=""
  for s in _a _b; do
    p=/dev/block/by-name/recovery$s
    [ -b "$p" ] || continue
    tete=$(head -c 4194304 "$p" | sha256sum | cut -d' ' -f1)
    [ "$tete" = "$ref" ] && continue
    # une autre version de TWRP yoannjap rangée sur la carte (installée depuis TWRP) : on n'y touche pas
    autre_twrp=0
    for f in "${img%/*}"/twrp-*yoannjap*-pdx256-*.img; do
      [ -f "$f" ] && [ "$(head -c 4194304 "$f" | sha256sum | cut -d' ' -f1)" = "$tete" ] && { autre_twrp=1; break; }
    done
    [ "$autre_twrp" = 1 ] && continue
    t=$(blockdev --getsize64 "$p"); ti=$(wc -c < "$img" | tr -d ' ')
    [ "$t" = "$ti" ] || { note "recovery$s : taille $t ≠ image $ti, rien écrit"; continue; }
    [ -n "$entiere" ] || entiere=$(sha256sum "$img" | cut -d' ' -f1)
    [ "$entiere" = "$sha" ] || { note "image $nom abîmée (empreinte), rien écrit"; return 1; }
    note "recovery$s remplacée par une mise à jour : TWRP yoannjap remis ($nom)"
    if dd if="$img" of="$p" bs=4M conv=fsync 2>/dev/null && [ "$(head -c "$t" "$p" | sha256sum | cut -d' ' -f1)" = "$sha" ]; then
      note "recovery$s : écrite et relue à l'identique"
    else
      note "recovery$s : ÉCHEC de l'écriture ou de la relecture"
    fi
  done
}
(
n=0
while [ "$(getprop sys.boot_completed)" != 1 ]; do
  n=$((n + 1)); [ "$n" -gt 180 ] && exit 0; sleep 5
done
sleep 60
verifier
) &
SCRIPT
  r "chmod 755 $GARDE" || err "Impossible d'installer la garde."
  ok "Garde installée : TWRP sera remis au démarrage si une mise à jour remplace la recovery."
}
retirer_garde() {
  r "rm -f $GARDE $GARDE_CONF" && ok "Garde retirée."
}
case "$action" in
  garde)
    fichier=$(trouver_image) || err "Aucune image TWRP yoannjap sur la carte. Lancez : ~/twrp-yoannjap.sh telecharger"
    attendu=$(empreinte_attendue "$fichier") || err "Empreinte de $(basename "$fichier") introuvable."
    case "$fichier" in "$SD"/*) ;; *) err "L'image doit être rangée sur la carte (Backups/TWRP) : relancez telecharger." ;; esac
    installer_garde
    exit 0 ;;

  sans-garde)
    retirer_garde
    exit 0 ;;

  horloge)
    installer_horloge
    exit 0 ;;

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
  retirer_garde  # sinon la garde remettrait TWRP au prochain démarrage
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
case "$fichier" in "$SD"/*) ;; *) fichier="$SAUV/$(basename "$fichier")" ;; esac
installer_horloge
installer_garde

if demander "Redémarrer maintenant dans TWRP ?"; then
  r "reboot recovery"
else
  info "Plus tard : su -c 'reboot recovery'"
fi

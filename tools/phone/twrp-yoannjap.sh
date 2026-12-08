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
#   twrp-yoannjap.sh maj-sony avant  avant la mise à jour Sony : noyau et recovery d'origine remis
#   twrp-yoannjap.sh maj-sony apres  après l'installation (sans redémarrer) : TWRP remis, noyau rooté prêt
#   twrp-yoannjap.sh maj-sony annuler  abandon avant de redémarrer : noyau rooté et TWRP remis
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
    telecharger|restaurer|etat|installer|horloge|garde|sans-garde|maj-sony) action=$a ;;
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
# Mise à jour Sony en gardant le root et TWRP (v26). Sony ne livre sa mise à jour qu'à son appli :
# elle s'installe sur l'autre slot, à condition que le slot actif soit d'origine (noyau, recovery).
#   avant   : vérifie (signatures AVB de Sony) les copies d'origine de la version installée, garde
#             sur la carte le noyau rooté et TWRP, puis remet les originaux ; le root reste actif.
#   apres   : vérifie que l'autre slot a reçu une version signée par Sony, en garde les originaux
#             (pour la prochaine fois), télécharge le noyau rooté conseillé (empreinte GitHub
#             vérifiée) dans TWRP/noyaux, remet TWRP sur les deux slots et le noyau rooté sur
#             l'ancien slot (secours), puis redémarre dans TWRP pour installer le noyau.
#   annuler : remet le noyau rooté et TWRP sur le slot actif (et, au choix, annule la mise à jour).
# Le travail sur les partitions est fait par un petit programme Python lancé en root : il lit
# et écrit lui-même, aucun nom de fichier ne passe par le shell.
MAJ_DIR=/data/adb/twrp-yoannjap
MAJ_PY=$MAJ_DIR/maj-sony.py
maj_programme() {
  r "mkdir -p $MAJ_DIR && chmod 700 $MAJ_DIR && cat > $MAJ_PY.tmp && chmod 600 $MAJ_PY.tmp && mv -f $MAJ_PY.tmp $MAJ_PY" <<'PY' \
    || err "Impossible d'écrire l'outil de mise à jour."
# TWRP yoannjap : mise à jour Sony en gardant le root et TWRP (lancé en root par twrp-yoannjap.sh).
# Lit et écrit les partitions lui-même (aucun chemin de fichier ne passe par le shell) ; chaque image
# est vérifiée avant d'être écrite, puis la partition est relue.
import hashlib, json, os, re, struct, subprocess, sys, time, urllib.request, zlib

BLK = os.environ.get('MAJ_BLK', '/dev/block/by-name') + '/'
ADB = os.environ.get('MAJ_ADB', '/data/adb/twrp-yoannjap')
ETAT = ADB + '/maj-sony.json'
PLAN = ADB + '/maj-sony.plan.json'
MO = 1 << 20
DEPOT_NOYAUX = 'WildKernels/GKI_KernelSU_SUSFS'


def dire(m):
    print(m, flush=True)


def ok(m):
    dire('\033[32m✓\033[0m ' + m)


def info(m):
    dire('\033[36m•\033[0m ' + m)


def stop(m, code=1):
    dire('\033[31mERREUR :\033[0m ' + m)
    sys.exit(code)


_props = None


def prop(n):
    global _props
    if 'MAJ_PROPS' in os.environ:  # banc d'essai sur PC
        if _props is None:
            with open(os.environ['MAJ_PROPS']) as f:
                _props = json.load(f)
        return _props.get(n, '')
    try:
        return subprocess.run(['/system/bin/getprop', n], capture_output=True, text=True, timeout=15).stdout.strip()
    except Exception:
        return ''


def taille(p):
    with open(p, 'rb') as f:
        return f.seek(0, 2)


def lire(p, off=0, n=-1):
    with open(p, 'rb') as f:
        f.seek(off)
        return f.read(n)


def sha_de(p, n=None):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        reste = taille(p) if n is None else n
        while reste > 0:
            b = f.read(min(reste, 8 * MO))
            if not b:
                break
            h.update(b)
            reste -= len(b)
    return h.hexdigest()


def part(nom, slot):
    for p in (BLK + nom + slot, BLK + nom):
        if os.path.exists(p):
            return p
    return None


def slots():
    s = prop('ro.boot.slot_suffix')
    a = {'_a': '_b', '_b': '_a'}.get(s)
    if not a:
        stop('slot actif inconnu (« %s »).' % s)
    return s, a


# ---------- AVB (vérification d'origine des images Sony)
DI = {'sha256': bytes.fromhex('3031300d060960864801650304020105000420'),
      'sha512': bytes.fromhex('3051300d060960864801650304020305000440')}
ALGO = {1: ('sha256', 2048), 2: ('sha256', 4096), 3: ('sha256', 8192),
        4: ('sha512', 2048), 5: ('sha512', 4096), 6: ('sha512', 8192)}


def vbmeta(blob):
    """structure vbmeta lue ; 'signe' : la signature RSA correspond à sa propre clé"""
    if len(blob) < 256 or blob[:4] != b'AVB0':
        return None
    auth, aux, algo = struct.unpack('>QQI', blob[12:32])
    hoff, hsize, soff, ssize, pkoff, pksize = struct.unpack('>QQQQQQ', blob[32:80])
    doff, dsize, rollback = struct.unpack('>QQQ', blob[96:120])
    flags, = struct.unpack('>I', blob[120:124])
    if auth > MO or aux > 4 * MO or 256 + auth + aux > len(blob):
        return None
    A = blob[256:256 + auth]
    X = blob[256 + auth:256 + auth + aux]
    pub = X[pkoff:pkoff + pksize]
    v = {'pub': pub, 'rollback': rollback, 'flags': flags, 'hashes': {}, 'chains': {}, 'props': {}, 'signe': False}
    if algo in ALGO and len(pub) >= 8:
        hn, bits = ALGO[algo]
        d = hashlib.new(hn, blob[:256] + X).digest()
        nbits, = struct.unpack('>I', pub[:4])
        k = nbits // 8
        if nbits == bits and len(pub) >= 8 + 2 * k and hsize == len(d) and A[hoff:hoff + hsize] == d \
                and ssize == k and soff + ssize <= len(A):
            n = int.from_bytes(pub[8:8 + k], 'big')
            s = int.from_bytes(A[soff:soff + ssize], 'big')
            if 0 < s < n:
                di = DI[hn]
                attendu = b'\x00\x01' + b'\xff' * (k - 3 - len(di) - len(d)) + b'\x00' + di + d
                v['signe'] = pow(s, 65537, n).to_bytes(k, 'big') == attendu
    p, fin = doff, min(doff + dsize, len(X))
    while p + 16 <= fin:
        tag, nb = struct.unpack('>QQ', X[p:p + 16])
        corps = X[p + 16:p + 16 + nb]
        if tag == 0 and len(corps) >= 16:
            kl, vl = struct.unpack('>QQ', corps[:16])
            v['props'][corps[16:16 + kl].decode('utf-8', 'replace')] = corps[17 + kl:17 + kl + vl].decode('utf-8', 'replace')
        elif tag == 2 and len(corps) >= 116:
            t, = struct.unpack('>Q', corps[:8])
            algo_h = corps[8:40].rstrip(b'\0').decode('ascii', 'replace')
            nl, sl, dl = struct.unpack('>III', corps[40:52])
            q = 116
            nom = corps[q:q + nl].decode('utf-8', 'replace')
            q += nl
            sel = corps[q:q + sl]
            q += sl
            v['hashes'][nom] = (t, algo_h, sel, corps[q:q + dl])
        elif tag == 4 and len(corps) >= 76:
            _, nl, kl = struct.unpack('>III', corps[:12])
            v['chains'][corps[76:76 + nl].decode('utf-8', 'replace')] = corps[76 + nl:76 + nl + kl]
        if nb > len(X):
            break
        p += 16 + nb
    return v


def vbmeta_part(p):
    return vbmeta(lire(p, 0, min(taille(p), 4 * MO)))


def pied(p):
    """vbmeta rangé à la fin d'une image ou d'une partition (pied AVB)"""
    t = taille(p)
    if t < 64:
        return None
    f = lire(p, t - 64, 64)
    if f[:4] != b'AVBf':
        return None
    _, off, n = struct.unpack('>QQQ', f[12:36])
    if n > 4 * MO or off + n > t:
        return None
    return vbmeta(lire(p, off, n))


def controle(p, nom, cle):
    """(raison ou None, propriétés, sha256 du fichier entier) : image Sony intacte de la partition nom ?"""
    v = pied(p)
    if not v:
        return 'pas de signature AVB (image modifiée ou autre format)', {}, None
    if nom not in v['hashes']:
        return 'image d\'une autre partition (%s)' % ', '.join(sorted(v['hashes'])), v['props'], None
    if not cle or v['pub'] != cle:
        return 'signée par une autre clé que celle de Sony', v['props'], None
    if not v['signe']:
        return 'signature AVB fausse', v['props'], None
    t, algo, sel, voulu = v['hashes'][nom]
    total = taille(p)
    if total < t:
        return 'image tronquée', v['props'], None
    h, g = hashlib.new(algo), hashlib.sha256()
    h.update(sel)
    with open(p, 'rb') as f:
        lu = 0
        while lu < total:
            b = f.read(min(total - lu, 8 * MO))
            if not b:
                return 'lecture impossible', v['props'], None
            if lu < t:
                h.update(b[:t - lu])
            g.update(b)
            lu += len(b)
    if h.digest() != voulu:
        return 'contenu modifié (empreinte différente de la signature)', v['props'], None
    return None, v['props'], g.hexdigest()


def empreinte_ok(p, entree):
    t, algo, sel, voulu = entree
    if taille(p) < t:
        return False
    h = hashlib.new(algo)
    h.update(sel)
    with open(p, 'rb') as f:
        reste = t
        while reste:
            b = f.read(min(reste, 8 * MO))
            if not b:
                return False
            h.update(b)
            reste -= len(b)
    return h.digest() == voulu


def build_id(fp):
    # Sony/XQ-FS54_EEA/XQ-FS54:16/71.1.A.2.248/…:user/release-keys -> 71.1.A.2.248
    try:
        i = fp.split(':', 1)[1].split('/')[1]
    except IndexError:
        i = ''
    return re.sub(r'[^A-Za-z0-9._-]', '_', i)[:40] or 'inconnue'


def meme_version(props, nom, refs, ref_patch):
    fp = props.get('com.android.build.%s.fingerprint' % nom, '')
    if fp:
        return fp in refs, fp
    patch = (props.get('com.android.build.%s.security_patch' % nom), props.get('com.android.build.%s.os_version' % nom))
    return patch[0] is not None and patch == ref_patch, 'correctif %s' % patch[0]


def chercher(racines, nom, t_part, cle, refs, ref_patch):
    """première copie d'origine de la partition nom, de la version installée (chemin, sha256)"""
    vus = set()
    for racine, prof in racines:
        if not os.path.isdir(racine):
            continue
        base = racine.rstrip('/').count('/')
        for dp, dn, fn in os.walk(racine):
            if dp.count('/') - base >= prof:
                dn[:] = []
            dn[:] = [d for d in dn if not d.startswith('.')]
            for f in sorted(fn):
                low = f.lower()
                if not low.endswith('.img') or low.startswith('twrp'):
                    continue
                if nom == 'boot':
                    if 'boot' not in low or any(x in low for x in ('init_boot', 'initboot', 'vendor_boot', 'vendorboot', 'vendor_kernel')):
                        continue
                elif nom not in low:
                    continue
                p = os.path.join(dp, f)
                try:
                    if os.path.islink(p):
                        continue
                    if taille(p) != t_part:
                        info('%s : écartée, %d octets au lieu des %d de la partition' % (p, taille(p), t_part))
                        continue
                except OSError:
                    continue
                rp = os.path.realpath(p)
                if rp in vus:
                    continue
                vus.add(rp)
                raison, props, sha = controle(p, nom, cle)
                if raison is None:
                    pareil, quoi = meme_version(props, nom, refs, ref_patch)
                    if not pareil:
                        raison = 'version différente de celle installée (%s)' % quoi
                if raison:
                    info('%s : écartée, %s' % (p, raison))
                    continue
                ok('%s : %s d\'origine de cette version (signature Sony vérifiée)' % (p, nom))
                return p, sha
    return None, None


def ecrire_json(p, d):
    os.makedirs(ADB, mode=0o700, exist_ok=True)
    os.chmod(ADB, 0o700)
    tmp = p + '.tmp'
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, 'w') as f:
        json.dump(d, f, ensure_ascii=False, indent=1)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, p)


def charger(p):
    try:
        with open(p) as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def plan_de(etape):
    pl = charger(PLAN)
    if not pl or pl.get('etape') != etape or time.time() - pl.get('t', 0) > 3600:
        stop('vérification absente ou trop ancienne : relancez la commande.')
    return pl


def nom_sur(n):
    return re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._+-]{0,150}', n) is not None


def sauvegarder(src, dossier, base):
    """copie dédoublonnée de src (partition) dans dossier, avec son .sha256 ; renvoie (chemin, sha)"""
    sha = sha_de(src)
    t = taille(src)
    os.makedirs(dossier, exist_ok=True)
    for f in sorted(os.listdir(dossier)):
        if not f.endswith('.sha256'):
            continue
        img = os.path.join(dossier, f[:-7])
        try:
            if lire(os.path.join(dossier, f), 0, 64).decode('ascii', 'replace') == sha and \
                    taille(img) == t and sha_de(img) == sha:
                ok('%s : copie déjà sur la carte (%s).' % (os.path.basename(src), img))
                return img, sha
        except OSError:
            continue
    nom = '%s-%s.img' % (base, time.strftime('%Y%m%d-%H%M%S'))
    dest = os.path.join(dossier, nom)
    info('Copie de %s vers %s…' % (os.path.basename(src), dest))
    g = hashlib.sha256()
    with open(src, 'rb') as i, open(dest + '.part', 'wb') as o:
        while True:
            b = i.read(8 * MO)
            if not b:
                break
            g.update(b)
            o.write(b)
        o.flush()
        os.fsync(o.fileno())
    if g.hexdigest() != sha or sha_de(dest + '.part') != sha:
        os.remove(dest + '.part')
        stop('copie de %s illisible ou changée pendant la lecture : rien n\'a été écrit sur les partitions.' % src)
    os.replace(dest + '.part', dest)
    with open(dest + '.sha256', 'w') as o:
        o.write('%s  %s\n' % (sha, nom))
    ok('Copie vérifiée : %s' % dest)
    return dest, sha


def ecrire_part(src, sha, dev):
    """écrit l'image src (vérifiée en mémoire) sur la partition dev, puis relit la partition"""
    t = taille(dev)
    with open(src, 'rb') as f:
        data = f.read(t + 1)
    if len(data) != t:
        stop('%s : taille %d ≠ partition %s (%d) : rien écrit sur cette partition.' % (src, len(data), dev, t))
    if hashlib.sha256(data).hexdigest() != sha:
        stop('%s a changé depuis la vérification : rien écrit sur %s.' % (src, dev))
    info('Écriture sur %s…' % os.path.basename(dev))
    with open(dev, 'r+b', buffering=0) as f:
        vu = 0
        while vu < t:
            vu += f.write(data[vu:vu + 8 * MO])
        os.fsync(f.fileno())
    del data
    if sha_de(dev) != sha:
        stop('relecture différente sur %s ! Lancez : ~/twrp-yoannjap.sh maj-sony annuler' % dev)
    ok('%s écrite et relue à l\'identique.' % os.path.basename(dev))


def references(top, slot):
    refs = {v for k, v in top['props'].items() if k.endswith('.fingerprint')}
    ref_patch = (None, None)
    ib = part('init_boot', slot)
    v = pied(ib) if ib else None
    if v:
        refs |= {x for k, x in v['props'].items() if k.endswith('.fingerprint')}
        ref_patch = (v['props'].get('com.android.build.init_boot.security_patch'),
                     v['props'].get('com.android.build.init_boot.os_version'))
    for n in ('ro.build.fingerprint', 'ro.vendor.build.fingerprint', 'ro.system.build.fingerprint',
              'ro.bootimage.build.fingerprint', 'ro.product.build.fingerprint', 'ro.odm.build.fingerprint'):
        x = prop(n)
        if x:
            refs.add(x)
    return refs, ref_patch


def version_noyau(p):
    """« 6.6.118-android15-8-… » lu dans le noyau d'une image boot, sinon ''"""
    h = lire(p, 0, 4096)
    if h[:8] != b'ANDROID!':
        return ''
    ks, = struct.unpack('<I', h[8:12])
    hv, = struct.unpack('<I', h[40:44])
    page = 4096 if hv >= 3 else struct.unpack('<I', h[36:40])[0]
    if not 0 < ks < 160 * MO or page not in (2048, 4096, 16384):
        return ''
    k = lire(p, page, ks)
    if k[:2] == b'\x1f\x8b':
        try:
            k = zlib.decompressobj(31).decompress(k, 256 * MO)
        except zlib.error:
            return ''
    m = re.search(rb'Linux version (\d+\.\d+\.\d+[!-~]*)', k)
    return m.group(1).decode('ascii', 'replace') if m else ''


# ---------- étapes
def verifier_avant(sd, dl, sauv):
    slot, autre = slots()
    e = charger(ETAT)
    if e and not e.get('fini') and e.get('slot') == slot:
        stop('une mise à jour est déjà préparée (%s). Suite : « maj-sony apres » ; abandon : « maj-sony annuler ».' % e.get('date'))
    top = vbmeta_part(BLK + 'vbmeta' + slot)
    if not top or not top['signe']:
        stop('vbmeta%s illisible ou mal signé : rien n\'est fait.' % slot)
    cle_b, cle_r = top['chains'].get('boot'), top['chains'].get('recovery')
    if not cle_b or not cle_r:
        stop('vbmeta%s ne chaîne pas boot et recovery comme prévu : rien n\'est fait.' % slot)
    info('Contrôle des autres partitions du slot %s (la mise à jour Sony les vérifie)…' % slot)
    pb, vus = [], []
    for nom, entree in sorted(top['hashes'].items()):
        p = part(nom, slot)
        if p:
            vus.append(nom)
            if not empreinte_ok(p, entree):
                pb.append(nom + slot)
    for nom, cle in sorted(top['chains'].items()):
        p = part(nom, slot)
        if nom in ('boot', 'recovery') or not p:
            continue
        vus.append(nom)
        if nom.startswith('vbmeta'):
            v = vbmeta_part(p)
            if not v or not v['signe'] or v['pub'] != cle:
                pb.append(nom + slot)
        else:
            r, _, _ = controle(p, nom, cle)
            if r:
                pb.append('%s%s (%s)' % (nom, slot, r))
    if pb:
        stop('partitions modifiées : %s. La mise à jour Sony échouerait : rien n\'est fait.' % ', '.join(pb))
    ok('D\'origine : %s.' % ', '.join(n + slot for n in vus))
    r, _, _ = controle(BLK + 'boot' + slot, 'boot', cle_b)
    if r is None:
        stop('le noyau du slot %s est déjà celui de Sony (pas le noyau rooté) : rien n\'est fait.' % slot)
    h = lire(BLK + 'recovery' + slot, 0, 48)
    r, _, _ = controle(BLK + 'recovery' + slot, 'recovery', cle_r)
    if r is None or h[:8] != b'ANDROID!' or struct.unpack('<I', h[8:12])[0] != 0:
        stop('la recovery du slot %s n\'est pas TWRP yoannjap : installez-le d\'abord (~/twrp-yoannjap.sh telecharger).' % slot)
    refs, ref_patch = references(top, slot)
    info('Recherche des copies d\'origine (Download, carte : Backups, TWRP)…')
    racines = [(dl, 8), (sauv, 2), (sd + '/Backups', 3), (sd + '/TWRP', 3), (sd, 1)]
    tb, tr = taille(BLK + 'boot' + slot), taille(BLK + 'recovery' + slot)
    boot, sb = chercher(racines, 'boot', tb, cle_b, refs, ref_patch)
    if not boot:
        stop('aucune copie d\'origine du noyau (boot) de la version %s, de %d octets. Mettez le boot.img de '
             'cette version dans Download, puis relancez.' % (prop('ro.build.display.id'), tb))
    rec, sr = chercher(racines, 'recovery', tr, cle_r, refs, ref_patch)
    if not rec:
        stop('aucune copie d\'origine de la recovery de la version %s, de %d octets. Mettez le recovery.img de '
             'cette version dans Download, puis relancez.' % (prop('ro.build.display.id'), tr))
    ecrire_json(PLAN, {'etape': 'avant', 't': time.time(), 'slot': slot, 'boot': boot, 'boot_sha': sb,
                       'reco': rec, 'reco_sha': sr})


def ecrire_avant(sd, dl, sauv):
    pl = plan_de('avant')
    slot, autre = slots()
    if slot != pl['slot']:
        stop('le slot actif a changé : relancez « maj-sony avant ».')
    ksu, sk = sauvegarder(BLK + 'boot' + slot, sauv, 'boot%s-noyau-roote' % slot)
    twrp, st = sauvegarder(BLK + 'recovery' + slot, sauv, 'recovery%s-twrp' % slot)
    e = {'slot': slot, 'date': time.strftime('%d/%m/%Y %H:%M'), 'version': prop('ro.build.display.id'),
         'ksu': ksu, 'ksu_sha': sk, 'twrp': twrp, 'twrp_sha': st,
         'autre_boot': sha_de(BLK + 'boot' + autre), 'autre_vbmeta': sha_de(BLK + 'vbmeta' + autre), 'fini': False}
    ecrire_json(ETAT, e)
    ecrire_part(pl['boot'], pl['boot_sha'], BLK + 'boot' + slot)
    ecrire_part(pl['reco'], pl['reco_sha'], BLK + 'recovery' + slot)
    os.remove(PLAN)


def etat_en_cours():
    e = charger(ETAT)
    if not e or e.get('fini'):
        stop('aucune mise à jour préparée : commencez par « maj-sony avant ».')
    slot, autre = slots()
    if slot != e['slot']:
        stop('le téléphone a démarré sur l\'autre slot depuis « maj-sony avant » : cette étape ne s\'applique plus.')
    return e, slot, autre


def image_twrp_ok(p, sha):
    try:
        h = lire(p, 0, 48)
    except OSError:
        return False
    return h[:8] == b'ANDROID!' and struct.unpack('<I', h[8:12])[0] == 0 and struct.unpack('<I', h[40:44])[0] == 4 \
        and sha_de(p) == sha


def ota_installee(e, autre):
    return sha_de(BLK + 'boot' + autre) != e['autre_boot'] or sha_de(BLK + 'vbmeta' + autre) != e['autre_vbmeta']


def verifier_apres(sd, dl, sauv):
    e, slot, autre = etat_en_cours()
    if not ota_installee(e, autre):
        stop('la mise à jour n\'a encore rien écrit sur le slot %s. Attendez qu\'elle propose de redémarrer '
             '(sans redémarrer), puis relancez.' % autre)
    top_s, top_a = vbmeta_part(BLK + 'vbmeta' + slot), vbmeta_part(BLK + 'vbmeta' + autre)
    if not top_a or not top_a['signe'] or not top_s or top_a['pub'] != top_s['pub']:
        stop('vbmeta%s n\'est pas (encore) signé par Sony : mise à jour pas finie ? Rien n\'est écrit.' % autre)
    r, pb, sb = controle(BLK + 'boot' + autre, 'boot', top_a['chains'].get('boot'))
    if r:
        stop('noyau du slot %s : %s. Mise à jour pas finie ? Rien n\'est écrit.' % (autre, r))
    r, _, sr = controle(BLK + 'recovery' + autre, 'recovery', top_a['chains'].get('recovery'))
    if r:
        stop('recovery du slot %s : %s. Mise à jour pas finie ? Rien n\'est écrit.' % (autre, r))
    fp = pb.get('com.android.build.boot.fingerprint', '')
    ok('Nouvelle version installée sur le slot %s, signée par Sony : %s' % (autre, build_id(fp) if fp else '?'))
    if top_a['rollback'] > top_s['rollback']:
        info('Index anti-retour de vbmeta relevé (%d → %d) : avant tout retour à %s, voir TWRP/anti-retour.txt.'
             % (top_s['rollback'], top_a['rollback'], e.get('version')))
    if not image_twrp_ok(e['twrp'], e['twrp_sha']):
        stop('image de TWRP %s absente ou changée : rien n\'est écrit.' % e['twrp'])
    if sha_de(e['ksu']) != e['ksu_sha']:
        stop('copie du noyau rooté %s absente ou changée : rien n\'est écrit.' % e['ksu'])
    ok('Copies de TWRP et du noyau rooté vérifiées.')
    noyau = version_noyau(BLK + 'boot' + autre)
    info('Noyau de Sony de la nouvelle version : %s' % (noyau or 'version illisible (noyau compressé)'))
    ecrire_json(PLAN, {'etape': 'apres', 't': time.time(), 'slot': slot, 'boot_sha': sb, 'reco_sha': sr,
                       'build': build_id(fp) if fp else 'nouvelle', 'noyau': noyau})


def ecrire_apres(sd, dl, sauv):
    pl = plan_de('apres')
    e, slot, autre = etat_en_cours()
    # les originaux de la nouvelle version, pour la prochaine mise à jour
    _, s1 = sauvegarder(BLK + 'boot' + autre, sauv, 'boot-origine-' + pl['build'])
    _, s2 = sauvegarder(BLK + 'recovery' + autre, sauv, 'recovery-origine-' + pl['build'])
    if s1 != pl['boot_sha'] or s2 != pl['reco_sha']:
        stop('le slot %s a changé depuis la vérification : rien n\'est écrit.' % autre)
    ecrire_part(e['twrp'], e['twrp_sha'], BLK + 'recovery' + autre)
    ecrire_part(e['twrp'], e['twrp_sha'], BLK + 'recovery' + slot)
    ecrire_part(e['ksu'], e['ksu_sha'], BLK + 'boot' + slot)
    e.update({'fini': True, 'apres': time.strftime('%d/%m/%Y %H:%M'), 'nouvelle': pl['build'], 'noyau_sony': pl['noyau']})
    ecrire_json(ETAT, e)
    os.remove(PLAN)


def verifier_annuler(sd, dl, sauv):
    e, slot, autre = etat_en_cours()
    if sha_de(e['twrp']) != e['twrp_sha']:
        stop('copie de la recovery %s absente ou changée.' % e['twrp'])
    if sha_de(e['ksu']) != e['ksu_sha']:
        stop('copie du noyau rooté %s absente ou changée.' % e['ksu'])
    ota = ota_installee(e, autre)
    ecrire_json(PLAN, {'etape': 'annuler', 't': time.time(), 'ota': ota})
    if ota:
        info('La mise à jour est déjà installée sur le slot %s : sans autre action, le téléphone démarrera dessus '
             '(sans root) au prochain redémarrage.' % autre)
    sys.exit(10 if ota else 0)


def ecrire_annuler(sd, dl, sauv):
    plan_de('annuler')
    e, slot, autre = etat_en_cours()
    ecrire_part(e['ksu'], e['ksu_sha'], BLK + 'boot' + slot)
    ecrire_part(e['twrp'], e['twrp_sha'], BLK + 'recovery' + slot)
    e.update({'fini': True, 'annule': time.strftime('%d/%m/%Y %H:%M')})
    ecrire_json(ETAT, e)
    os.remove(PLAN)


def sous_niveau(nom, majeur, mineur):
    m = re.search(r'(?<![0-9])%d\.%d\.(\d+)' % (majeur, mineur), nom)
    return int(m.group(1)) if m else -1


def noyau(sd, dl, sauv):
    """télécharge dans TWRP/noyaux de la carte le noyau rooté conseillé pour la nouvelle version"""
    pl = charger(PLAN) or {}
    ref = pl.get('noyau', '') if pl.get('etape') == 'apres' else (charger(ETAT) or {}).get('noyau_sony', '')
    m = re.match(r'(\d+)\.(\d+)\.(\d+)-(android\d+)', ref)
    if not m:
        m = re.match(r'(\d+)\.(\d+)\.(\d+)-(android\d+)', os.uname().release)
        info('Version du noyau de Sony illisible : le noyau actuel (%s) sert de référence.' % os.uname().release)
    if not m:
        stop('version du noyau inconnue : choisissez le noyau dans TWRP (recherche en ligne).')
    ma, mi, sub, droid = int(m.group(1)), int(m.group(2)), int(m.group(3)), m.group(4)
    kmi = '%s-%d.%d' % (droid, ma, mi)
    url = 'https://api.github.com/repos/%s/releases?per_page=3' % DEPOT_NOYAUX
    try:
        if 'MAJ_BANC_API' in os.environ:
            with open(os.environ['MAJ_BANC_API'], 'rb') as f:
                rels = json.load(f)
        else:
            req = urllib.request.Request(url, headers={'User-Agent': 'twrp-yoannjap', 'Accept': 'application/vnd.github+json'})
            with urllib.request.urlopen(req, timeout=60) as r:
                rels = json.loads(r.read(8 * MO))
    except Exception as x:
        stop('liste des noyaux illisible (%s).' % x.__class__.__name__)
    prefixe = 'https://github.com/%s/releases/download/' % DEPOT_NOYAUX
    cands = []
    for rel in rels if isinstance(rels, list) else []:
        if not isinstance(rel, dict) or rel.get('draft'):
            continue
        for a in rel.get('assets') or []:
            n, u, d = str(a.get('name', '')), str(a.get('browser_download_url', '')), str(a.get('digest') or '')
            low = n.lower()
            s = sous_niveau(low, ma, mi)
            mot = re.search(r'(?<![a-z0-9])%s(?![a-z0-9])' % droid, low)
            if not low.endswith('.zip') or not nom_sur(n) or not u.startswith(prefixe) or 'kernelsu-next' not in low \
                    or not (kmi in low or (mot and s >= 0)) or not re.fullmatch(r'sha256:[0-9a-f]{64}', d):
                continue
            cands.append((s, '-lts' not in low, n, u, d[7:], int(a.get('size') or 0)))
    bons = [c for c in cands if c[0] >= sub]
    if not bons:
        stop('aucun noyau KernelSU-Next %s au moins aussi récent que celui de Sony (%d.%d.%d) chez %s. Sans lui, '
             'le noyau de Sony démarre sans root.' % (kmi, ma, mi, sub, DEPOT_NOYAUX), 2)
    bons.sort(key=lambda c: (c[1], c[0]), reverse=True)  # branche conseillée (pas LTS) d'abord, la plus récente
    s, _, n, u, d, t = bons[0]
    dossier = sd + '/TWRP/noyaux'
    os.makedirs(dossier, exist_ok=True)
    dest = os.path.join(dossier, n)
    if os.path.isfile(dest) and sha_de(dest) == d:
        ok('Noyau rooté déjà sur la carte : %s' % dest)
        return
    info('Téléchargement de %s (%d Mo)…' % (n, max(1, t // MO)))
    g, vu = hashlib.sha256(), 0
    try:
        if 'MAJ_BANC_FICHIERS' in os.environ:
            src = open(os.path.join(os.environ['MAJ_BANC_FICHIERS'], n), 'rb')
        else:
            src = urllib.request.urlopen(urllib.request.Request(u, headers={'User-Agent': 'twrp-yoannjap'}), timeout=120)
        with src, open(dest + '.part', 'wb') as o:
            while True:
                b = src.read(MO)
                if not b:
                    break
                vu += len(b)
                if vu > 512 * MO:
                    raise ValueError('trop gros')
                g.update(b)
                o.write(b)
            o.flush()
            os.fsync(o.fileno())
    except Exception as x:
        try:
            os.remove(dest + '.part')
        except OSError:
            pass
        stop('téléchargement interrompu (%s).' % x.__class__.__name__)
    if g.hexdigest() != d or (t and vu != t):
        os.remove(dest + '.part')
        stop('fichier téléchargé différent de l\'empreinte publiée sur GitHub : supprimé.')
    os.replace(dest + '.part', dest)
    ok('Noyau rooté %d.%d.%d (KernelSU-Next) vérifié et rangé : %s' % (ma, mi, s, dest))


if __name__ == '__main__':
    etapes = {'verifier-avant': verifier_avant, 'ecrire-avant': ecrire_avant, 'verifier-apres': verifier_apres,
              'ecrire-apres': ecrire_apres, 'verifier-annuler': verifier_annuler, 'ecrire-annuler': ecrire_annuler,
              'noyau': noyau}
    if len(sys.argv) != 5 or sys.argv[1] not in etapes:
        stop('usage : maj-sony.py étape carte download sauvegardes')
    os.umask(0o077)
    etapes[sys.argv[1]](sys.argv[2], sys.argv[3], sys.argv[4])
PY
}
maj() { r "python3 $MAJ_PY $1 '$SD' '$DL' '$SAUV_SD'"; }
maj_appli_sony() {
  for p in $(r "pm list packages -d 2>/dev/null" | tr -d '\r' | sed -n 's/^package://p' | grep -i -e updatecenter -e swupdate -e fota || true); do
    case "$p" in *[!A-Za-z0-9._]*) continue ;; esac
    demander "L'appli de mise à jour $p est désactivée : la réactiver ?" && r "pm enable $p" >/dev/null 2>&1 && ok "$p réactivée."
  done
  return 0
}
maj_sony() {
  etape=$1
  case "$etape" in avant|apres|annuler) ;; *) err "Usage : twrp-yoannjap.sh maj-sony avant | apres | annuler" ;; esac
  command -v python3 >/dev/null 2>&1 || err "python3 manquant : pkg install -y python"
  [ "$SAUV" = "$SAUV_SD" ] || err "Il faut la carte microSD (copies d'origine, noyau rooté, TWRP)."
  maj_programme
  case "$etape" in
  avant)
    info "Vérifications : partitions et copies d'origine (1 à 4 minutes)…"
    maj verifier-avant || exit 1
    maj_appli_sony
    demander "Remettre le noyau et la recovery d'origine sur le slot $slot ? Le root reste actif jusqu'au redémarrage." \
      || { info "Annulé, rien n'a été écrit."; exit 0; }
    maj ecrire-avant || exit 1
    ok "Prêt pour la mise à jour Sony. Ne redémarrez pas avant l'étape 3."
    printf '%s\n' \
      "Étape 2 : Paramètres > Système > Mise à jour du système : télécharger et installer." \
      "          À la fin, ne touchez PAS « Redémarrer »." \
      "Étape 3 : ~/twrp-yoannjap.sh maj-sony apres" \
      "Abandon (sans avoir redémarré) : ~/twrp-yoannjap.sh maj-sony annuler" ;;
  apres)
    st=$(r "timeout 8 update_engine_client --follow 2>&1" 2>/dev/null | tr -d '\r' | grep -o 'onStatusUpdate([A-Z_]*' | tail -n 1 | sed 's/.*(//' || true)
    [ -z "$st" ] || info "Service de mise à jour : $st"
    case "$st" in
      DOWNLOADING|VERIFYING|FINALIZING|CHECKING_FOR_UPDATE|UPDATE_AVAILABLE)
        err "La mise à jour n'est pas finie ($st) : attendez qu'elle propose de redémarrer (sans redémarrer), puis relancez." ;;
    esac
    info "Vérification de la nouvelle version (1 à 2 minutes)…"
    maj verifier-apres || exit 1
    rc=0; maj noyau || rc=$?
    if [ "$rc" = 2 ]; then
      [ "$oui" = 0 ] || err "Pas de noyau rooté pour cette version : rien n'a été écrit."
      demander "Continuer quand même ? La nouvelle version démarrera sans root." \
        || { info "Rien n'a été écrit. Pour rester sur la version actuelle : ~/twrp-yoannjap.sh maj-sony annuler"; exit 0; }
    elif [ "$rc" != 0 ]; then
      info "Noyau rooté non téléchargé : copiez le zip KernelSU-Next dans TWRP/noyaux de la carte avant l'étape 4."
    fi
    demander "Garder les originaux de la nouvelle version, écrire TWRP sur les deux slots et le noyau rooté sur le slot $slot ?" \
      || { info "Annulé, rien n'a été écrit."; exit 0; }
    maj ecrire-apres || exit 1
    ok "Tout est prêt. Étape 4 dans TWRP : Noyau et modules > Mettre à jour Android (Sony) > Étape 4."
    info "Si TWRP demande le code : Annuler suffit (le noyau est sur la carte)."
    if demander "Redémarrer maintenant dans TWRP ?"; then r "reboot recovery"; else info "Plus tard : su -c 'reboot recovery'"; fi ;;
  annuler)
    rc=0; maj verifier-annuler || rc=$?
    [ "$rc" = 0 ] || [ "$rc" = 10 ] || exit 1
    demander "Remettre le noyau rooté et TWRP sur le slot $slot ?" || { info "Annulé, rien n'a été écrit."; exit 0; }
    maj ecrire-annuler || exit 1
    ok "Noyau rooté et TWRP remis sur le slot $slot."
    if [ "$rc" = 10 ] && demander "Annuler aussi la mise à jour installée sur le slot $autre (le téléphone reste sur la version actuelle) ?"; then
      if r "update_engine_client --reset_status" >/dev/null 2>&1; then
        ok "Mise à jour annulée : le slot $slot reste celui du démarrage."
      else
        info "Annulation refusée par le service : au prochain redémarrage, le téléphone démarrera la nouvelle version, sans root."
      fi
    fi ;;
  esac
  exit 0
}

case "$action" in
  maj-sony)
    maj_sony "$fichier" ;;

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
    m=$(r "cat $MAJ_DIR/maj-sony.json" 2>/dev/null | tr -d '\r' | sed -n 's/^ *"\(date\|version\|fini\|nouvelle\|apres\|annule\)": *"\{0,1\}\([^",]*\)"\{0,1\},\{0,1\}$/\1=\2/p' | tr '\n' ' ')
    [ -z "$m" ] || info "Mise à jour Sony : $m"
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

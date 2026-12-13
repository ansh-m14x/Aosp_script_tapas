#!/bin/bash
# Membuat repo android_device_xiaomi_tapas-kernel milikmu dari kernel prebuilt Playground,
# lalu mengganti isinya dengan hasil build kernelmu.
#
# Pakai (contoh):
#   KERNEL=~/Cryo-GKICA-AnyKernel.zip ./make_kernel_repo.sh
#   KERNEL=out/Image DTBS=out/dtbs DTBO=out/dtbo.img MODULES=out/modules ./make_kernel_repo.sh
#
# KERNEL  (wajib)  file Image / Image.gz / Image.lz4 atau zip AnyKernel yang berisi Image
# DTBS    (opsional) folder *.dtb pengganti dtbs/
# DTBO    (opsional) dtbo.img pengganti
# MODULES (opsional) folder pengganti modules/ (harus berisi system_dlkm, vendor_dlkm, vendor_ramdisk
#                    masing-masing dengan modules.load)
# Tanpa DTBS/DTBO/MODULES, bagian itu tetap memakai punya stock.

set -euo pipefail

OWNER="${OWNER:-ansh-m14x}"
REPO="${REPO:-android_device_xiaomi_tapas-kernel}"
BRANCH="${BRANCH:-16-gki}"                       # harus sama dengan revision di device_manifest.xml
BASE_URL="${BASE_URL:-https://github.com/SM6225-Android-Playground/android_device_xiaomi_tapas-kernel.git}"
BASE_BRANCH="${BASE_BRANCH:-16-gki}"
REMOTE_URL="${REMOTE_URL:-git@github.com:$OWNER/$REPO.git}"
WORK="${WORK:-$PWD/$REPO}"
KERNEL="${KERNEL:-}"; DTBS="${DTBS:-}"; DTBO="${DTBO:-}"; MODULES="${MODULES:-}"

die()  { echo "[x] $*" >&2; exit 1; }
info() { echo "[*] $*"; }

[ -n "$KERNEL" ] && [ -e "$KERNEL" ] || die "Isi KERNEL=<file Image atau zip AnyKernel>."
[ -d "$WORK" ] && die "Folder $WORK sudah ada. Hapus atau ganti WORK=."
git config user.name >/dev/null && git config user.email >/dev/null || die "git user.name/user.email belum diatur."

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

# 1. Siapkan Image mentah
img="$tmp/Image"
case "$KERNEL" in
    *.zip)
        unzip -q -o "$KERNEL" -d "$tmp/zip"
        found=$(find "$tmp/zip" -maxdepth 2 -type f \( -name Image -o -name Image.gz -o -name Image.lz4 \) | head -n1)
        [ -n "$found" ] || die "Tidak ada Image/Image.gz/Image.lz4 di dalam zip."
        ;;
    *) found="$KERNEL" ;;
esac
case "$found" in
    *.gz)  gzip -dc "$found" > "$img" ;;
    *.lz4) lz4 -dc "$found" > "$img" ;;
    *)     cp "$found" "$img" ;;
esac
file "$img" | grep -q 'ARM64 boot executable Image' || die "$found bukan Image ARM64 mentah. Hasil: $(file -b "$img")"
ver=$(strings -n 20 "$img" | grep -m1 '^Linux version ' || true)
info "Kernel: ${ver:-versi tidak terbaca}"
echo "$ver" | grep -q 'Linux version 5\.15' || die "Bukan kernel 5.15. Device tree ini memakai 5.15."

# 2. Validasi bagian opsional sebelum menyentuh apa pun
if [ -n "$MODULES" ]; then
    for d in system_dlkm vendor_dlkm vendor_ramdisk; do
        [ -f "$MODULES/$d/modules.load" ] || die "MODULES/$d/modules.load tidak ada."
    done
fi
[ -z "$DTBS" ] || ls "$DTBS"/*.dtb >/dev/null 2>&1 || die "Tidak ada *.dtb di $DTBS."
[ -z "$DTBO" ] || [ -f "$DTBO" ] || die "DTBO tidak ditemukan: $DTBO"

# 3. Clone basis stock, ganti isinya
info "Clone basis $BASE_URL ($BASE_BRANCH)"
git clone -q --depth=1 -b "$BASE_BRANCH" "$BASE_URL" "$WORK"
cd "$WORK"
cp "$img" kernel && chmod 755 kernel
[ -z "$DTBS" ]    || { rm -rf dtbs;    mkdir dtbs;  cp "$DTBS"/*.dtb dtbs/; }
[ -z "$DTBO" ]    || { cp "$DTBO" dtbo.img; cp "$DTBO" dtbs/dtbo.img 2>/dev/null || true; }
[ -z "$MODULES" ] || { rm -rf modules;  cp -a "$MODULES" modules; }

# 4. Commit dan push
git checkout -q -B "$BRANCH"
git add -A
git commit -q -m "tapas-kernel: use Cryo kernel $(echo "$ver" | awk '{print $3}')" || info "Tidak ada perubahan untuk di-commit."
git remote remove origin 2>/dev/null || true
git remote add origin "$REMOTE_URL"
info "Pastikan repo $OWNER/$REPO sudah dibuat di GitHub (kosong, tanpa README)."
if [ "${PUSH:-ask}" = ask ]; then read -r -p "Push ke $REMOTE_URL branch $BRANCH? [y/N] " a; [[ "$a" =~ ^[Yy]$ ]] || { info "Tidak di-push. Repo lokal: $WORK"; exit 0; }; fi
git push -u origin "$BRANCH"
echo "[✔] Selesai. Di device_manifest.xml: remote git@github.com:$OWNER, name=$REPO, revision=$BRANCH"

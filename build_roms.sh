#!/bin/bash
# Build ROMs for Redmi Note 12 4G (tapas) using the Rexons-AOSP-Projects manifest

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

# Can be changed via environment, e.g.: SYNC_JOBS=4 ./build_roms.sh
WORKDIR="${WORKDIR:-$PWD}"
SYNC_JOBS="${SYNC_JOBS:-48}"
BUILD_JOBS="${BUILD_JOBS:-$(nproc --all)}"
MANIFEST_URL="git@github.com:ansh-m14x/topaz_manifest.git"
MAINTAINER_NAME="${MAINTAINER_NAME:-ansh-m14x}"
UNUSED_BOARDS="msm8953 msm8996 msm8998 sdm660 sdm845 sm8150 sm8250 sm8350 sm8450 sm8450-6.6 sm8550 sm8650 sm8750 sm8850"

print_header() {
    echo -e "\n${CYAN}${BOLD}======================================================${NC}"
    echo -e "${CYAN}${BOLD}  $1 ${NC}"
    echo -e "${CYAN}${BOLD}======================================================${NC}\n"
}

info() { echo -e "${BLUE}[*]${NC} $1"; }
success() { echo -e "${GREEN}[✔]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
error() { echo -e "${RED}[✖]${NC} $1"; }
pause() { echo ""; read -r -p "Press Enter to return to the menu..."; }

check_tools() {
    local missing=0 tool
    for tool in git git-lfs repo ssh ssh-keygen python3; do
        command -v "$tool" >/dev/null 2>&1 || { error "'$tool' is not installed."; missing=1; }
    done
    [ "$missing" -eq 0 ] || exit 1
    [ -n "$TMUX$STY" ] || warn "Not inside tmux/screen. The build may die if SSH disconnects."
}

setup_ssh() {
    print_header "SSH Setup"
    local key="$HOME/.ssh/id_ed25519"
    if [ ! -f "$key" ]; then
        mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
        ssh-keygen -t ed25519 -C "rom-build@$(hostname)" -f "$key" -N "" >/dev/null || exit 1
        echo -e "\n${YELLOW}Add this public key to GitHub (Settings > SSH keys):${NC}"
        cat "$key.pub"
        echo ""
        read -r -p "Press Enter once it has been added..."
    fi
    eval "$(ssh-agent -s)" >/dev/null
    trap 'ssh-agent -k >/dev/null 2>&1' EXIT
    ssh-add "$key" >/dev/null 2>&1

    # ssh -T to GitHub always exits 1, so check the output text instead
    local out
    out=$(ssh -T git@github.com 2>&1)
    if [[ "$out" == *"successfully authenticated"* ]]; then
        success "SSH connection to GitHub OK."
    else
        error "SSH to GitHub failed: $out"
        error "The Rexons manifest uses SSH remotes, so sync cannot run without this."
        exit 1
    fi
}

setup_git() {
    git config --global user.name "ansh-builder"
    git config --global user.email "ansh-builder@users.noreply.github.com"
    git lfs install >/dev/null
    success "Git: $(git config --global user.name) <$(git config --global user.email)>"
}

set_project_env() {
    case $1 in
        1)
            PROJECT="axion"
            INIT_ARGS=(-u https://github.com/AxionAOSP/android.git -b lineage-23.2 --git-lfs)
            BUILD_CMD="axion tapas user core && ax -br -j$BUILD_JOBS"
            ;;
        2)
            PROJECT="lunaris"
            INIT_ARGS=(-u https://github.com/Lunaris-AOSP/android -b 16.2 --git-lfs)
            BUILD_CMD="lunch lineage_tapas-bp4a-user && m bacon -j$BUILD_JOBS"
            ;;
        3)
            PROJECT="evolution"
            INIT_ARGS=(-u https://github.com/Evolution-X/manifest -b cnb --git-lfs)
            BUILD_CMD="lunch lineage_tapas-cp2a-user && m evolution -j$BUILD_JOBS"
            ;;
        4)
            PROJECT="infinity"
            INIT_ARGS=(--no-repo-verify --git-lfs -u https://github.com/ProjectInfinity-X/manifest -b 17 -g "default,-mips,-darwin,-notdefault")
            BUILD_CMD="lunch infinity_tapas-user && m bacon -j$BUILD_JOBS"
            ;;
        5)
            PROJECT="mist"
            INIT_ARGS=(-u https://github.com/Project-Mist-OS/manifest -b 16.2 --git-lfs)
            BUILD_CMD="mistify tapas user && mist b"
            ;;
        6)
            PROJECT="lineage"
            INIT_ARGS=(-u https://github.com/LineageOS/android.git -b lineage-24.0 --git-lfs)
            BUILD_CMD="lunch lineage_tapas-cp2a-user && m bacon -j$BUILD_JOBS"
            ;;
        7)
            PROJECT="halcyon"
            INIT_ARGS=(-u https://github.com/halcyonproject/manifest -b 17.0 --git-lfs)
            # Target Halcyon (wiki): lunch halcyon_DEVICE-RELEASE-userdebug && mka carthage
            BUILD_CMD="lunch halcyon_tapas-cp2a-user && m carthage -j$BUILD_JOBS"
            ;;
        8)
            PROJECT="penguin"
            INIT_ARGS=(-u https://github.com/Project-PenguinOS/manifest -b celerity --git-lfs)
            # PenguinOS (berbasis AOSPA): rom-build.sh = lunch aospa_tapas-userdebug + build.
            # Flag GApps (-l / -g) ditambahkan di apply_gapps.
            BUILD_CMD="lunch halcyon_tapas-cp2a-user && m bacon -j$BUILD_JOBS"
            ;;
        *)
            return 1
            ;;
    esac
    MANIFEST_BRANCH="$PROJECT"
}

# Choose GApps variant: vanilla / core / gapps. Called after a ROM is chosen.
select_gapps() {
    echo -e "\n${BOLD}GApps variant for $PROJECT:${NC}"
    echo -e "  ${BOLD}1.${NC} Vanilla (no GApps)"
    echo -e "  ${BOLD}2.${NC} Core"
    echo -e "  ${BOLD}3.${NC} GApps (full)"
    local g
    read -r -p "Choice [1-3]: " g
    case $g in
        1) GAPPS="vanilla" ;;
        2) GAPPS="core" ;;
        3) GAPPS="gapps" ;;
        *) return 1 ;;
    esac
    apply_gapps
    success "GApps variant: $GAPPS"
}

# Translate the GApps choice into each ROM's build flags.
# Flags are passed via environment; if the device tree locks a flag with ":=",
# the device tree value wins (check lineage_/evolution_/infinity_tapas.mk).
apply_gapps() {
    GAPPS_EXPORTS=""
    case $PROJECT in
        axion)
            # Axion selects the variant via argument: va | core | gms
            local arg
            case $GAPPS in
                vanilla) arg="va" ;;
                core)    arg="core" ;;
                gapps)   arg="gms" ;;
            esac
            BUILD_CMD="axion tapas user $arg && { writeFlag AXION_MAINTAINER \"$MAINTAINER_NAME\" || true; } && ax -br -j$BUILD_JOBS"
            ;;
        penguin)
            # PenguinOS only has -l (vanilla) and -g (GMS); "core" is mapped to GMS
            local pflag
            case $GAPPS in
                vanilla) pflag="-l" ;;
                *)       pflag="-g" ;;
            esac
            BUILD_CMD="./rom-build.sh tapas $pflag -j$BUILD_JOBS"
            ;;
        evolution)
            # Evolution X has no "core": its smallest variant is pico
            case $GAPPS in
                vanilla) GAPPS_EXPORTS="export WITH_GMS=false TARGET_USES_MINI_GAPPS=false TARGET_USES_PICO_GAPPS=false" ;;
                core)    GAPPS_EXPORTS="export WITH_GMS=true TARGET_USES_MINI_GAPPS=false TARGET_USES_PICO_GAPPS=true" ;;
                gapps)   GAPPS_EXPORTS="export WITH_GMS=true TARGET_USES_MINI_GAPPS=false TARGET_USES_PICO_GAPPS=false" ;;
            esac
            ;;
        *)
            case $GAPPS in
                vanilla) GAPPS_EXPORTS="export WITH_GMS=false TARGET_CORE_GMS=false" ;;
                core)    GAPPS_EXPORTS="export WITH_GMS=true TARGET_CORE_GMS=true" ;;
                gapps)   GAPPS_EXPORTS="export WITH_GMS=true TARGET_CORE_GMS=false" ;;
            esac
            ;;
    esac
}

# Remove <project> entries of unused qcom-caf boards, including multi-line ones
trim_manifest() {
    python3 - "$UNUSED_BOARDS" <<'PY'
import pathlib, re, sys
boards = "|".join(map(re.escape, sys.argv[1].split()))
pat = re.compile(
    r'[ \t]*<project\b[^>]*?\bpath="hardware/qcom-caf/(?:%s)(?:/[^"]*)?"[^>]*?'
    r'(?:/>|>.*?</project>)[ \t]*\n?' % boards, re.S)
total = 0
for f in pathlib.Path(".repo/manifests").rglob("*.xml"):
    if f.is_symlink():
        continue
    text = f.read_text()
    new, n = pat.subn("", text)
    if n:
        f.write_text(new)
        total += n
print(f"{total} unused board entries removed from manifest")
PY
}
# Remove WITH_GMS := ... in the device tree so it does not override the GApps choice from apply_gapps
patch_device_gms() {
    local f changed=0
    for f in device/xiaomi/tapas/*.mk; do
        [ -f "$f" ] || continue
        if grep -qE '^[[:space:]]*WITH_GMS[[:space:]]*:=' "$f"; then
            sed -i -E '/^[[:space:]]*WITH_GMS[[:space:]]*:=/d' "$f"
            changed=1
        fi
    done
    [ "$changed" -eq 1 ] && success "Removed hardcoded WITH_GMS in device/xiaomi/tapas/*.mk."
    return 0
}

# Add TME/XBL_AC_CFG partition macros to gpt-utils.h for the latest bootctrl
patch_gpt_utils() {
    local header="device/xiaomi/tapas/gpt-utils/gpt-utils.h"
    [ -f "$header" ] || { warn "gpt-utils.h not found: $header"; return 0; }
    python3 - "$header" <<'PY'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
content = path.read_text()
if "PTN_XBL_AC_CFG" in content:
    sys.exit(0)

patch = """
#ifndef PTN_XBL_AC_CFG
#define PTN_XBL_AC_CFG          "xbl_ac_cfg"
#endif
#ifndef PTN_TME_CFG
#define PTN_TME_CFG             "tme_cfg"
#endif
#ifndef PTN_TME_FW
#define PTN_TME_FW              "tme_fw"
#endif
#ifndef PTN_TME_SEQ_PATCH
#define PTN_TME_SEQ_PATCH       "tme_seq_patch"
#endif
"""

idx = content.rfind("#endif")
if idx != -1:
    content = content[:idx] + patch + "\n" + content[idx:]
else:
    content += patch

path.write_text(content)
print("PTN_XBL_AC_CFG & PTN_TME_* patch applied to gpt-utils.h")
PY
}

# Evolution: lower sdk_version 37.0 -> 36.1 if prebuilts/sdk does not have 37 yet
patch_sdk_version() {
    ls -d prebuilts/sdk/37* >/dev/null 2>&1 && return 0
    local f
    for f in packages/apps/Canvas/app/Android.bp packages/apps/Etar/app/Android.bp; do
        [ -f "$f" ] && sed -i '/^[[:space:]]*sdk_version:/ s/"37\(\.0\)\?"/"36.1"/' "$f"
    done
    return 0
}

# Android 17: dexpreopt of qti-telephony-common fails because DataServiceCallbackWrapper
# in frameworks/opt/telephony is private final, while the QTI blob extends it.
# Made public so the QtiCellularDataServiceCallback subclass can be verified.
patch_telephony_wrapper() {
    local f="frameworks/opt/telephony/src/java/com/android/internal/telephony/data/DataServiceManager.java"
    [ -f "$f" ] || { warn "DataServiceManager.java not found: $f"; return 0; }
    grep -q '^    public class DataServiceCallbackWrapper' "$f" && return 0
    sed -i \
        -e 's/^    private final class DataServiceCallbackWrapper extends/    public class DataServiceCallbackWrapper extends/' \
        -e 's/^        DataServiceCallbackWrapper(String tag) {/        public DataServiceCallbackWrapper(String tag) {/' "$f"
    if grep -q '^    public class DataServiceCallbackWrapper' "$f"; then
        success "DataServiceCallbackWrapper patch applied."
    else
        warn "DataServiceCallbackWrapper patch did not match, check $f"
    fi
}

# Set the maintainer name in the device tree (device/xiaomi) on every build.
# Changes the value of every *_MAINTAINER flag, both `X_MAINTAINER := name` and
# `X_MAINTAINER="name" \` (inside an overrides list). Only files that actually
# change are counted, so it is safe and fast to run repeatedly.
patch_maintainer() {
    [ -d device/xiaomi ] || { warn "device/xiaomi not found, maintainer not changed."; return 0; }
    command -v perl >/dev/null || { warn "perl not found, maintainer not changed."; return 0; }
    local files f tmp found=0 changed=0
    files=$(grep -rlE '[A-Za-z0-9_.]*(MAINTAINER|maintainer)[[:space:]]*[:?+]?=' device/xiaomi --include='*.mk' --include='*.prop' 2>/dev/null)
    if [ -z "$files" ]; then
        [ "$1" = "quiet" ] || warn "No maintainer flag/property found in device/xiaomi."
        return 0
    fi
    tmp=$(mktemp)
    while IFS= read -r f; do
        found=$((found + 1))
        cp "$f" "$tmp"
        MNAME="$MAINTAINER_NAME" perl -pi -e '
            next if /^\s*#/;
            s/([A-Za-z0-9_.]*(?:MAINTAINER|maintainer)\s*[:?+]?=\s*)"[^"]*"/$1"$ENV{MNAME}"/;
            s/([A-Za-z0-9_.]*(?:MAINTAINER|maintainer)\s*[:?+]?=[ \t]*)(?!")[^\\#\r\n]+?([ \t]*\\?[ \t]*)$/$1$ENV{MNAME}$2/;
        ' "$f"
        cmp -s "$f" "$tmp" || changed=$((changed + 1))
    done <<< "$files"
    rm -f "$tmp"
    if [ "$changed" -gt 0 ]; then
        success "Maintainer set to '$MAINTAINER_NAME' ($changed of $found files changed)."
    else
        info "Maintainer already '$MAINTAINER_NAME' ($found files checked)."
    fi
}

# Android 17: the platform already labels sysfs /class/typec (sysfs_typec), so the same
# vendor rule (vendor_sysfs_usb_c) conflicts when compiling sepolicy.recovery.
# Only the exact /class/typec line is commented out; /class/typec/usbc0 is left alone.
patch_typec_genfs() {
    local f="device/qcom/sepolicy_vndr/sm6225/generic/vendor/common/genfs_contexts"
    [ -f "$f" ] || { warn "genfs_contexts not found: $f"; return 0; }
    grep -qE '^genfscon[[:space:]]+sysfs[[:space:]]+/class/typec[[:space:]]+u:object_r:vendor_sysfs_usb_c:s0' "$f" || return 0
    sed -i -E '/^genfscon[[:space:]]+sysfs[[:space:]]+\/class\/typec[[:space:]]+u:object_r:vendor_sysfs_usb_c:s0/ s/^/# /' "$f"
    success "genfscon /class/typec patch applied."
}

# Mist/LineageOS: the protobuf vendorcompat module is defined twice (hardware/lineage/compat
# and prebuilts/misc/protobuf_vendorcompat) -> soong fails with "already defined".
# The hardware/lineage/compat version is kept; the prebuilts copy is removed.
# Active only if both definitions exist (repo sync restores it, so it runs on every build).
patch_protobuf_dup() {
    local d="prebuilts/misc/protobuf_vendorcompat" c="hardware/lineage/compat/Android.bp"
    [ -d "$d" ] && [ -f "$c" ] || return 0
    grep -q 'libprotobuf-cpp-full-3.9.1-vendorcompat' "$c" || return 0
    rm -rf "$d"
    success "Removed duplicate $d (already defined in hardware/lineage/compat)."
}

# Mist: ContactsProvider uses SQLiteTokenizer.OPTION_CHECK_BRACKETS, but
# frameworks/base in this source does not have that constant yet (repo versions are misaligned).
# Applied only if the symbol is really missing and OPTION_NONE exists.
# Note: this skips the bracket check on ContactsProvider selections.
patch_contacts_tokenizer() {
    local sb="packages/providers/ContactsProvider/src/com/android/providers/contacts/util/SelectionBuilder.java"
    local tk="frameworks/base/core/java/android/database/sqlite/SQLiteTokenizer.java"
    [ -f "$sb" ] && [ -f "$tk" ] || return 0
    grep -q 'OPTION_CHECK_BRACKETS' "$sb" || return 0
    grep -q 'OPTION_CHECK_BRACKETS' "$tk" && return 0
    grep -q 'OPTION_NONE' "$tk" || { warn "OPTION_NONE missing in SQLiteTokenizer, patch skipped."; return 0; }
    sed -i 's/SQLiteTokenizer\.OPTION_CHECK_BRACKETS/SQLiteTokenizer.OPTION_NONE/g' "$sb"
    success "ContactsProvider patch: OPTION_CHECK_BRACKETS -> OPTION_NONE."
}

# Evolution-X: About Phone reads R.string.build_maintainer_summary from the Settings overlay
patch_evolution_maintainer() {
    local tree="device/xiaomi/tapas"
    [ -d "$tree" ] || return 0
    local xml="$tree/overlay/packages/apps/Settings/res/values/evolution_strings.xml"
    mkdir -p "$(dirname "$xml")"
    cat > "$xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="build_maintainer_summary" translatable="false">$MAINTAINER_NAME</string>
</resources>
EOF
    success "Evolution-X maintainer overlay set to '$MAINTAINER_NAME'."
}

# Maintainer per ROM:
#   infinity  -> INFINITY_MAINTAINER + *.mk/*.prop
#   mist      -> MISTOS_MAINTAINER + *.mk/*.prop
#   axion     -> AXION_MAINTAINER (via BUILD_CMD) + *.mk/*.prop
#   lunaris   -> ro.lunaris.maintainer in system.prop
#   evolution -> build_maintainer_summary overlay in Settings
apply_maintainer() {
    MAINT_EXPORTS=""
    case $PROJECT in
        infinity)  MAINT_EXPORTS="export INFINITY_MAINTAINER=\"$MAINTAINER_NAME\"" ;;
        mist)      MAINT_EXPORTS="export MISTOS_MAINTAINER=\"$MAINTAINER_NAME\"" ;;
        evolution) patch_evolution_maintainer ;;
    esac
    patch_maintainer
    [ -n "$MAINT_EXPORTS" ] && success "Maintainer '$MAINTAINER_NAME' will be passed to the build ($PROJECT)."
}

# Android 17: platform / priv-apps with target SDK <= 36 (including MiuiCamera)
# are moved to the new platform_app_36 / priv_app_36 domains. The vendor rules in device/xiaomi/sepolicy
# were only written for platform_app / priv_app, so MiuiCamera loses access to the camera HAL
# (campostproc, quickcamera, misys, fd, vendor_file map/execute, etc.) and crashes in
# libmicampostproc_client.so. This function copies those rules to the *_36 domains.
# Active only if system/sepolicy really has those domains (skipped on Android 16).
# Output file: device/xiaomi/sepolicy/vendor/zz_app_36_compat.te (regenerated every build).
patch_app36_sepolicy() {
    local src="device/xiaomi/sepolicy/vendor" pub="system/sepolicy/public"
    local out="$src/zz_app_36_compat.te"
    [ -d "$src" ] || return 0
    if ! grep -rqE '^type[[:space:]]+platform_app_36\b' "$pub" 2>/dev/null; then
        rm -f "$out"
        return 0
    fi
    python3 - "$src" "$pub" <<'PY'
import pathlib, re, sys
src, pub = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
types = " ".join(f.read_text(errors="ignore") for f in pub.rglob("*.te"))
mapping = {d: d + "_36" for d in ("platform_app", "priv_app")
           if re.search(r"^type\s+%s_36\b" % d, types, re.M)}
if not mapping:
    sys.exit(0)
pat = re.compile(r"\b(%s)\b" % "|".join(mapping))
out_file = src / "zz_app_36_compat.te"
seen, lines, skipped = set(), [], 0
for f in sorted(src.glob("*.te")):
    if f == out_file:
        continue
    for raw in f.read_text().splitlines():
        line = raw.split("#")[0].strip()
        if not line or not pat.search(line):
            continue
        if re.match(r"(neverallow|type|attribute)\b", line):
            continue
        if line.endswith("\\") or line.count("(") != line.count(")") or line.count("{") != line.count("}"):
            skipped += 1
            continue
        new = pat.sub(lambda m: mapping[m.group(1)], line)
        if new not in seen:
            seen.add(new)
            lines.append(new)
out_file.write_text("# Auto-generated by build_roms.sh. Do not edit.\n" + "\n".join(lines) + "\n")
print(f"{len(lines)} rules copied to {', '.join(mapping.values())} ({skipped} lines skipped)")
PY
    [ -f "$out" ] && success "Sepolicy *_36 generated: $out"
    return 0
}

# The Magisk module "tapas-miuicam-fix" (credits: aloplop090708) turned into build-time rules.
# Android 17 moves apps with targetSdk < 37 (MiuiCamera, MIUIGallery) to the
# priv_app_36 / platform_app_36 domains, so the vendor camera grants are lost and MiuiCamera crashes.
# The module's rules are written to device/xiaomi/sepolicy/vendor/zz_miuicam_a17_fix.te,
# so they go into the ROM without flashing the module. Active only if the *_36 domains exist.
# Rules using types not defined in the tree are dropped (so the sepolicy compile
# does not fail with "unknown type"); dropped rules are printed as warnings.
# If the build fails because of a neverallow, remove the offending rule from the list in this function.
patch_miuicam_sepolicy() {
    local src="device/xiaomi/sepolicy/vendor" pub="system/sepolicy/public"
    local out="$src/zz_miuicam_a17_fix.te" tmp py
    [ -d "$src" ] || return 0
    if ! grep -rqE '^type[[:space:]]+platform_app_36\b' "$pub" 2>/dev/null; then
        rm -f "$out"
        return 0
    fi
    tmp=$(mktemp)
    cat > "$tmp" <<'RULES'
# Sapphire (SM6225) - MiuiCamera / MIUIGallery Android 17 SELinux fix
#
# A17 added the priv_app_36 / platform_app_36 sandbox domains for apps whose
# targetSdkVersion is < 37. MiuiCamera (com.android.camera, targetSdk 34) runs
# as priv_app_36; MIUIGallery (com.miui.gallery) as platform_app_36. The Xiaomi
# vendor sepolicy only granted camera access to platform_app / priv_app, so the
# MI camera algo libs fail to load -> SIGSEGV on launch. These rules mirror the
# pre-A17 grants onto the _36 domains.

# --- MiPostProc HAL: vendor.xiaomi.hardware.campostproc::IMiPostProcService ---
allow priv_app_36 vendor_hal_camerapostproc_xiaomi_hwservice hwservice_manager find
allow platform_app_36 vendor_hal_camerapostproc_xiaomi_hwservice hwservice_manager find
allow priv_app_36 hal_camera_default binder { call transfer }
allow hal_camera_default priv_app_36 binder { call transfer }
allow priv_app_36 hal_camera_default fd use
allow hal_camera_default priv_app_36 fd use
allow platform_app_36 hal_camera_default binder { call transfer }
allow hal_camera_default platform_app_36 binder { call transfer }
allow platform_app_36 hal_camera_default fd use
allow hal_camera_default platform_app_36 fd use

# --- QSPM (perf) HAL touched by camera/gallery render threads ---
allow priv_app_36 vendor_hal_qspmhal_default binder { call transfer }
allow vendor_hal_qspmhal_default priv_app_36 binder { call transfer }
allow priv_app_36 vendor_hal_qspmhal_default fd use
allow vendor_hal_qspmhal_default priv_app_36 fd use
allow platform_app_36 vendor_hal_qspmhal_default binder { call transfer }
allow vendor_hal_qspmhal_default platform_app_36 binder { call transfer }
allow platform_app_36 vendor_hal_qspmhal_default fd use
allow vendor_hal_qspmhal_default platform_app_36 fd use

# --- Xiaomi MI-algo native libs loaded from /vendor/lib64 (libmialgoengine.so ...) ---
allow priv_app_36 vendor_file dir { getattr search open read }
allow priv_app_36 vendor_file file { getattr open read map execute }
allow platform_app_36 vendor_file dir { getattr search open read }
allow platform_app_36 vendor_file file { getattr open read map execute }

# --- CDSP / ADSP used by the MI algo engine ---
allow priv_app_36 adsprpcd_file dir { open read search getattr }
allow priv_app_36 vendor_xdsp_device chr_file { ioctl open read write getattr }
allow priv_app_36 vendor_qdsp_device chr_file { ioctl open read write getattr }
allow platform_app_36 adsprpcd_file dir { open read search getattr }
allow platform_app_36 vendor_xdsp_device chr_file { ioctl open read write getattr }
allow platform_app_36 vendor_qdsp_device chr_file { ioctl open read write getattr }

# --- Camera data dir ---
allow priv_app_36 vendor_camera_data_file dir { search open read getattr write add_name remove_name }
allow priv_app_36 vendor_camera_data_file file { getattr open read write create unlink map }
allow platform_app_36 vendor_camera_data_file dir { search open read getattr write add_name remove_name }
allow platform_app_36 vendor_camera_data_file file { getattr open read write create unlink map }

# --- Vendor properties read by MiuiCamera / MIUIGallery ---
allow priv_app_36 vendor_camera_sensor_prop file { getattr open read map }
allow priv_app_36 vendor_camera_prop file { getattr open read map }
allow priv_app_36 vendor_camera_p3enable_prop file { getattr open read map }
allow priv_app_36 vendor_display_prop file { getattr open read map }
allow priv_app_36 vendor_displayfeature_prop file { getattr open read map }
allow priv_app_36 vendor_panel_info_prop file { getattr open read map }
allow priv_app_36 vendor_audio_prop file { getattr open read map }
allow priv_app_36 qemu_hw_prop file { getattr open read map }
allow platform_app_36 vendor_camera_sensor_prop file { getattr open read map }
allow platform_app_36 vendor_camera_prop file { getattr open read map }
allow platform_app_36 vendor_camera_p3enable_prop file { getattr open read map }
allow platform_app_36 vendor_display_prop file { getattr open read map }
allow platform_app_36 vendor_displayfeature_prop file { getattr open read map }
allow platform_app_36 vendor_panel_info_prop file { getattr open read map }
allow platform_app_36 vendor_audio_prop file { getattr open read map }
allow platform_app_36 qemu_hw_prop file { getattr open read map }

# --- camera HAL side denials seen alongside the app crash ---
allow hal_camera_default vendor_default_prop property_service set
allow hal_camera_default zygote_config_prop file { getattr open read map }

# --- linker probing the shell test dir on load; silence ---
dontaudit priv_app_36 shell_test_data_file dir search
dontaudit platform_app_36 shell_test_data_file dir search
RULES
    python3 - "$tmp" "$out" <<'PY'
import pathlib, re, sys
rules_file, out = sys.argv[1], pathlib.Path(sys.argv[2])

# collect all identifiers that appear in the sepolicy tree (except this output file itself)
known = set()
for d in ("system/sepolicy", "device/qcom/sepolicy_vndr", "device/qcom/sepolicy", "device/xiaomi"):
    p = pathlib.Path(d)
    if not p.is_dir():
        continue
    for f in p.rglob("*.te"):
        if f.resolve() == out.resolve():
            continue
        text = re.sub(r"#.*", "", f.read_text(errors="ignore"))
        known.update(re.findall(r"[A-Za-z0-9_]+", text))

rule_re = re.compile(r"^(allow|dontaudit)\s+(\S+)\s+(\S+)\s+(\S+)\s+(.+)$")
blocked = {("priv_app_36", "vendor_file", "file"), ("hal_camera_default", "vendor_default_prop", "property_service")}
lines, kept, dropped = [], 0, []
for raw in pathlib.Path(rules_file).read_text().splitlines():
    s = raw.strip()
    if not s or s.startswith("#"):
        lines.append(raw)
        continue
    m = rule_re.match(s)
    if not m or m.group(2) not in known or m.group(3) not in known:
        dropped.append(s)
        continue
    # forbidden by neverallow in system/sepolicy (Magisk does not check, the build compile does)
    if (m.group(2), m.group(3), m.group(4)) in blocked:
        dropped.append("[neverallow] " + s)
        continue
    lines.append(f"{m.group(1)} {m.group(2)} {m.group(3)}:{m.group(4)} {m.group(5).rstrip(';')};")
    kept += 1

header = "# Auto-generated by build_roms.sh from the tapas-miuicam-fix module (credits: aloplop090708). Do not edit.\n"
out.write_text(header + "\n".join(lines) + "\n")
print(f"{kept} MiuiCamera rules written to {out}")
for d in dropped:
    print(f"DROP: {d}")
PY
    py=$?
    rm -f "$tmp"
    [ "$py" -eq 0 ] || { warn "patch_miuicam_sepolicy failed to run."; return 0; }
    [ -f "$out" ] && success "MiuiCamera A17 sepolicy generated: $out"
    return 0
}

sync_source() {
    # Restore the manifest to its original state so repo init does not clash with earlier edits
    if [ -d .repo/manifests ]; then
        git -C .repo/manifests checkout -q -- . || return 1
    fi

    print_header "repo init: $PROJECT"
    repo init "${INIT_ARGS[@]}" || return 1

    print_header "Local manifest: $MANIFEST_BRANCH"
    if [ -d .repo/local_manifests/.git ]; then
        git -C .repo/local_manifests pull --ff-only || return 1
    else
        git clone "$MANIFEST_URL" -b "$MANIFEST_BRANCH" .repo/local_manifests || return 1
    fi

    trim_manifest || return 1

    print_header "repo sync"
    local try
    for try in 1 2 3; do
        repo sync -c --no-clone-bundle --no-tags --optimized-fetch --prune --force-sync -j"$SYNC_JOBS" && break
        [ "$try" -eq 3 ] && return 1
        warn "Sync failed (attempt $try/3). Retrying in 60 seconds..."
        sleep 60
    done

    local board
    for board in $UNUSED_BOARDS; do
        rm -rf "hardware/qcom-caf/$board"
    done
    patch_device_gms
    { [ "$PROJECT" = "infinity" ] || [ "$PROJECT" = "evolution" ] || [ "$PROJECT" = "lineage" ]; } && patch_gpt_utils
    { [ "$PROJECT" = "infinity" ] || [ "$PROJECT" = "evolution" ] || [ "$PROJECT" = "lineage" ]; } && patch_typec_genfs
    patch_telephony_wrapper
    patch_app36_sepolicy
    patch_miuicam_sepolicy
    success "Sync and cleanup finished."
}

run_build() {
    if [ ! -f build/envsetup.sh ]; then
        error "Source is incomplete. Run a sync first (menu 1-8)."
        return 1
    fi
    patch_device_gms
    { [ "$PROJECT" = "infinity" ] || [ "$PROJECT" = "evolution" ] || [ "$PROJECT" = "lineage" ]; } && patch_gpt_utils
    { [ "$PROJECT" = "infinity" ] || [ "$PROJECT" = "evolution" ] || [ "$PROJECT" = "lineage" ]; } && patch_typec_genfs
    [ "$PROJECT" = "evolution" ] && patch_sdk_version
    patch_telephony_wrapper
    patch_app36_sepolicy
    patch_miuicam_sepolicy
    patch_protobuf_dup
    [ "$PROJECT" = "mist" ] && patch_contacts_tokenizer
    apply_maintainer
    local log="build-$(date +%Y%m%d-%H%M%S).log"
    local last=""
    [ -f .gapps_variant ] && last=$(cat .gapps_variant)
    if [ -n "$last" ] && [ "$last" != "$GAPPS" ]; then
        warn "Previous variant was '$last', now '$GAPPS'. Cleaning is recommended: rm -rf out/target/product/tapas/system*"
    fi
    echo "$GAPPS" > .gapps_variant
    print_header "Build: $PROJECT [$GAPPS] (log: $log)"
    local pre=""
    [ -n "$GAPPS_EXPORTS" ] && pre+="$GAPPS_EXPORTS && "
    [ -n "$MAINT_EXPORTS" ] && pre+="$MAINT_EXPORTS && "
    ( . "$HOME/.rbe/rbe-auto.sh" && rbe_auto "$PWD" && eval "${pre}${BUILD_CMD}" ) 2>&1 | tee "$log"
    local status=${PIPESTATUS[0]}
    if [ "$status" -eq 0 ]; then
        success "Build $PROJECT succeeded. Output in out/target/product/tapas/"
    else
        error "Build $PROJECT failed (code $status). Check $log or out/error.log"
    fi
    return "$status"
}

check_tools
setup_ssh
setup_git
sleep 2

while true; do
    clear
    print_header "Android ROM Build Menu"
    echo -e "  ${BOLD}1.${NC} Axion"
    echo -e "  ${BOLD}2.${NC} Lunaris"
    echo -e "  ${BOLD}3.${NC} Evolution"
    echo -e "  ${BOLD}4.${NC} Infinity"
    echo -e "  ${BOLD}5.${NC} Mist"
    echo -e "  ${BOLD}6.${NC} LineageOS"
    echo -e "  ${BOLD}7.${NC} Halcyon"
    echo -e "  ${BOLD}8.${NC} PenguinOS"
    echo -e "  ${BOLD}9.${NC} Rebuild only (no sync)"
    echo -e "  ${BOLD}10.${NC} ${RED}Exit${NC}"
    echo ""
    read -r -p "Choice [1-10]: " CHOICE || exit 0

    SKIP_SYNC=false
    case $CHOICE in
        [1-8]) set_project_env "$CHOICE" ;;
        9)
            echo -e "\n  1. Axion\n  2. Lunaris\n  3. Evolution\n  4. Infinity\n  5. Mist\n  6. LineageOS\n  7. Halcyon\n  8. PenguinOS"
            read -r -p "Choice [1-8]: " RESTART_CHOICE
            set_project_env "$RESTART_CHOICE" || { error "Invalid choice."; sleep 2; continue; }
            SKIP_SYNC=true
            ;;
        10) success "Exiting."; exit 0 ;;
        *) error "Invalid choice."; sleep 2; continue ;;
    esac

    select_gapps || { error "Invalid GApps choice."; sleep 2; continue; }

    DIR="$WORKDIR/$PROJECT"
    if [ "$SKIP_SYNC" = true ] && [ ! -d "$DIR" ]; then
        error "Folder $DIR does not exist yet."
        sleep 3
        continue
    fi
    mkdir -p "$DIR" && cd "$DIR" || exit 1

    if [ "$SKIP_SYNC" = true ] || sync_source; then
        run_build
    else
        error "Sync failed, build cancelled."
    fi

    pause
    cd "$WORKDIR" || exit 1
done

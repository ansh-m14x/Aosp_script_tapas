#!/bin/bash
# Build ROMs for Redmi Note 12 4G (tapas) using the topaz_manifest local manifests (one branch per ROM)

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
# No -j by default: the build picks its own parallelism, and some shared build servers kill builds that pass -j.
# To force a value: BUILD_JOBS=16 ./build_roms.sh
JFLAG="${BUILD_JOBS:+ -j$BUILD_JOBS}"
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
    check_rbe
}

# RBE is used when ~/.rbe/rbe-auto.sh exists. Otherwise ask whether to build without it.
check_rbe() {
    USE_RBE=true
    [ -f "$HOME/.rbe/rbe-auto.sh" ] && return 0
    USE_RBE=false
    warn "$HOME/.rbe/rbe-auto.sh not found on this server."
    local ans
    read -r -p "Continue without RBE? [y/N]: " ans
    case $ans in
        [yY]|[yY][eE][sS]) warn "Building without RBE." ;;
        *) error "Exiting. Set up rbe-auto.sh and run the script again."; exit 1 ;;
    esac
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
        error "The local manifest uses SSH remotes, so sync cannot run without this."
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
            BUILD_CMD="axion tapas user core && ax -br$JFLAG"
            ;;
        2)
            PROJECT="lunaris"
            INIT_ARGS=(-u https://github.com/Lunaris-AOSP/android -b 16.2 --git-lfs)
            BUILD_CMD="lunch lineage_tapas-bp4a-user && m bacon$JFLAG"
            ;;
        3)
            PROJECT="evolution"
            INIT_ARGS=(-u https://github.com/Evolution-X/manifest -b cnb --git-lfs)
            BUILD_CMD="lunch lineage_tapas-cp2a-user && m evolution$JFLAG"
            ;;
        4)
            PROJECT="infinity"
            INIT_ARGS=(--no-repo-verify --git-lfs -u https://github.com/ProjectInfinity-X/manifest -b 17 -g "default,-mips,-darwin,-notdefault")
            BUILD_CMD="lunch infinity_tapas-user && m bacon$JFLAG"
            ;;
        5)
            PROJECT="mist"
            INIT_ARGS=(-u https://github.com/Project-Mist-OS/manifest -b 16.2 --git-lfs)
            BUILD_CMD="mistify tapas user && mist b"
            ;;
        6)
            PROJECT="lineage"
            INIT_ARGS=(-u https://github.com/LineageOS/android.git -b lineage-24.0 --git-lfs --no-clone-bundle)
            BUILD_CMD="lunch lineage_tapas-cp2a-user && m bacon$JFLAG"
            ;;
        7)
            PROJECT="halcyon"
            INIT_ARGS=(-u https://github.com/halcyonproject/manifest -b 17.0 --git-lfs)
            # Target Halcyon (wiki): lunch halcyon_DEVICE-RELEASE-userdebug && mka carthage
            BUILD_CMD="lunch halcyon_tapas-cp2a-user && m carthage$JFLAG"
            ;;
        8)
            PROJECT="penguin"
            INIT_ARGS=(-u https://github.com/Project-PenguinOS/manifest -b celerity --git-lfs)
            # PenguinOS (AOSPA-based): rom-build.sh = lunch aospa_tapas-userdebug + build.
            # The GApps flag (-l / -g) is set in apply_gapps; this is only the default.
            BUILD_CMD="./rom-build.sh tapas -l$JFLAG"
            ;;
        9)
            PROJECT="crdroid"
            INIT_ARGS=(-u https://github.com/crdroidandroid/android.git -b 17.0 --git-lfs --no-clone-bundle)
            BUILD_CMD="brunch tapas user"
            ;;
        10)
            PROJECT="pixelos"
            INIT_ARGS=(-u https://github.com/PixelOS-AOSP/android_manifest.git -b seventeen-qpr2 --git-lfs)
            BUILD_CMD="lunch custom_tapas-cp4a-user && m pixelos$JFLAG"
            ;;
        11)
            PROJECT="derpfest"
            INIT_ARGS=(-u https://github.com/DerpFest-AOSP/android_manifest.git -b 17 --git-lfs)
            # DISABLE_STUB_VALIDATION skips the API lint (UnflaggedApi on android.R.font) that stops the framework stubs build
            BUILD_CMD="export DISABLE_STUB_VALIDATION=true && lunch lineage_tapas-cp2a-user && m derp$JFLAG"
            ;;
        12)
            PROJECT="lightning"
            INIT_ARGS=(-u https://github.com/LightningOS-AOSP/manifest -b 1.1 --git-lfs)
            # strike = lunch lineage_tapas-<current release>-user; m lightning builds the OTA zip.
            # Not "lightning b": it always adds -j$(nproc), which some shared build servers reject.
            BUILD_CMD="strike tapas user && m lightning$JFLAG"
            ;;
        *)
            return 1
            ;;
    esac
}

# Choose GApps variant: vanilla / core / gapps. Called after a ROM is chosen.
select_gapps() {
    case $PROJECT in
        lineage|crdroid)
                 local gname="MindTheGapps"
                 echo -e "\n${BOLD}GApps variant for $PROJECT:${NC}"
                 echo -e "  ${BOLD}1.${NC} Vanilla (no GApps)"
                 echo -e "  ${BOLD}2.${NC} $gname (built into the ROM)"
                 local lg
                 read -r -p "Choice [1-2]: " lg
                 case $lg in
                     1) GAPPS="vanilla" ;;
                     2) GAPPS="gapps" ;;
                     *) return 1 ;;
                 esac
                 apply_gapps
                 success "GApps variant: $GAPPS"
                 return 0 ;;
        pixelos) GAPPS="gapps"; GAPPS_EXPORTS=""
                 info "PixelOS always includes Pixel GMS (vendor/custom/config/pixel.mk); the variant cannot be chosen."
                 return 0 ;;
        derpfest) GAPPS="gapps"; GAPPS_EXPORTS=""
                 info "DerpFest always includes Pixel GMS (vendor/lineage/config/derpfest.mk); no vanilla variant."
                 return 0 ;;
    esac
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
            BUILD_CMD="axion tapas user $arg && { writeFlag AXION_MAINTAINER \"$MAINTAINER_NAME\" || true; } && ax -br$JFLAG"
            ;;
        penguin)
            # PenguinOS only has -l (vanilla) and -g (GMS); "core" is mapped to GMS
            local pflag
            case $GAPPS in
                vanilla) pflag="-l" ;;
                *)       pflag="\$([ -d vendor/gms ] && echo -g || echo -l)" ;;
            esac
            BUILD_CMD="./rom-build.sh tapas $pflag$JFLAG"
            ;;
        evolution|lightning)
            # Evolution X and LightningOS have no "core": their smallest variant is pico
            case $GAPPS in
                vanilla) GAPPS_EXPORTS="export WITH_GMS=false TARGET_USES_MINI_GAPPS=false TARGET_USES_PICO_GAPPS=false" ;;
                core)    GAPPS_EXPORTS="export WITH_GMS=true TARGET_USES_MINI_GAPPS=false TARGET_USES_PICO_GAPPS=true" ;;
                gapps)   GAPPS_EXPORTS="export WITH_GMS=true TARGET_USES_MINI_GAPPS=false TARGET_USES_PICO_GAPPS=false" ;;
            esac
            ;;
        lineage|crdroid)
            # MindTheGapps is a single package: vanilla = off, anything else = on
            case $GAPPS in
                vanilla) GAPPS_EXPORTS="export WITH_MTG=false" ;;
                *)       GAPPS_EXPORTS="export WITH_MTG=true" ;;
            esac
            ;;
        infinity)
            # Infinity-X reads WITH_GAPPS (default ?= true in vendor/infinity/config/common.mk)
            case $GAPPS in
                vanilla) GAPPS_EXPORTS="export WITH_GAPPS=false" ;;
                core)    GAPPS_EXPORTS="export WITH_GAPPS=true" ;;
                gapps)   GAPPS_EXPORTS="export WITH_GAPPS=true" ;;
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

# Remove WITH_GMS / WITH_GAPPS / TARGET_CORE_GMS assignments in the device tree so they do not
# override the GApps choice from apply_gapps
patch_device_gms() {
    local f changed=0
    while IFS= read -r f; do
        sed -i -E '/^[[:space:]]*(WITH_GMS|WITH_GAPPS|TARGET_CORE_GMS)[[:space:]]*[:?+]?=/d' "$f"
        changed=1
    done < <(grep -rlE '^[[:space:]]*(WITH_GMS|WITH_GAPPS|TARGET_CORE_GMS)[[:space:]]*[:?+]?=' device/xiaomi --include='*.mk' 2>/dev/null)
    [ "$changed" -eq 1 ] && success "Removed hardcoded WITH_GMS/WITH_GAPPS in device/xiaomi."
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

# crDroid (Android 17): Settings > About > "Device Maintainer" (BuildMaintainerPreference) takes the
# name from crDroid's official OTA JSON (no entry for tapas), then from the Settings overlay:
#   build_maintainer_summary    -> used if the platform is signed with crDroid's official key
#   build_maintainer_unofficial -> used on unofficial builds (the self-build case)
# patch_maintainer does not touch these because they are string resources, not *_MAINTAINER variables.
# Both are filled with MAINTAINER_NAME through an overlay in the device tree (DEVICE_PACKAGE_OVERLAYS += .../overlay).
patch_crdroid_maintainer() {
    local tree="device/xiaomi/tapas" xml other
    [ -d "$tree" ] || return 0
    xml="$tree/overlay/packages/apps/Settings/res/values/crdroid_maintainer.xml"
    mkdir -p "$(dirname "$xml")"
    MNAME="$MAINTAINER_NAME" python3 - "$xml" <<'PY'
import os, sys
from xml.sax.saxutils import escape
name = escape(os.environ["MNAME"]).replace("'", "\\'").replace('"', '\\"')
body = ('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
        '    <string name="build_maintainer_summary" translatable="false">%s</string>\n'
        '    <string name="build_maintainer_unofficial" translatable="false">%s</string>\n'
        '</resources>\n') % (name, name)
open(sys.argv[1], "w", encoding="utf-8").write(body)
PY
    success "crDroid maintainer overlay set to '$MAINTAINER_NAME'."
    # Warn if the same string exists elsewhere (it could override this overlay)
    other=$(grep -rlE 'name="build_maintainer_(summary|unofficial)"' device/xiaomi hardware vendor/xiaomi 2>/dev/null | grep -v "^$xml$" | head -3)
    [ -z "$other" ] || warn "maintainer string also exists in: $(echo $other) (check, it may override this overlay)"
}

# Make sure a system property carries the maintainer name even when the device tree has none.
# patch_maintainer only rewrites existing entries, so if the property is missing (vacant) it is
# appended to device/xiaomi/tapas/system.prop; if it exists it is left to patch_maintainer.
# Usage: patch_prop_maintainer ro.lunaris.maintainer
patch_prop_maintainer() {
    local prop="$1" f="device/xiaomi/tapas/system.prop"
    [ -f "$f" ] || { warn "$f not found; $prop not added."; return 0; }
    if grep -qE "^[[:space:]]*${prop//./\\.}[[:space:]]*=" "$f"; then
        return 0
    fi
    [ -z "$(tail -c1 "$f")" ] || echo >> "$f"
    echo "$prop=$MAINTAINER_NAME" >> "$f"
    success "Added vacant $prop=$MAINTAINER_NAME to $f."
}

# Maintainer per ROM (MAINTAINER_NAME defaults to ansh-m14x; override with MAINTAINER_NAME=<name>):
#   infinity  -> INFINITY_MAINTAINER (exported) + existing *.mk/*.prop entries
#   mist      -> MISTOS_MAINTAINER (exported) + existing *.mk/*.prop entries
#   axion     -> AXION_MAINTAINER (via BUILD_CMD) + existing *.mk/*.prop entries
#   lunaris   -> ro.lunaris.maintainer in system.prop (added if vacant) + LUNARIS_MAINTAINER export
#   evolution -> build_maintainer_summary overlay in Settings (always written)
#   crdroid   -> build_maintainer_summary + build_maintainer_unofficial overlay in Settings (always written)
#   derpfest  -> DERPFEST_MAINTAINER (exported) + existing *.mk/*.prop entries
#   lightning -> LIGHTNINGOS_MAINTAINER (exported) + existing *.mk/*.prop entries
#   pixelos / halcyon / penguin / lineage -> no maintainer flag is set (none confirmed for these ROMs)
# In every case, any existing *_MAINTAINER flag/property in device/xiaomi is rewritten by patch_maintainer.
apply_maintainer() {
    MAINT_EXPORTS=""
    case $PROJECT in
        infinity)  MAINT_EXPORTS="export INFINITY_MAINTAINER=\"$MAINTAINER_NAME\"" ;;
        mist)      MAINT_EXPORTS="export MISTOS_MAINTAINER=\"$MAINTAINER_NAME\"" ;;
        lunaris)   MAINT_EXPORTS="export LUNARIS_MAINTAINER=\"$MAINTAINER_NAME\""
                   patch_prop_maintainer ro.lunaris.maintainer ;;
        evolution) patch_evolution_maintainer ;;
        crdroid)   patch_crdroid_maintainer ;;
        derpfest)  MAINT_EXPORTS="export DERP_BUILD_MAINTAINER=\"$MAINTAINER_NAME\"" ;;
        lightning) MAINT_EXPORTS="export LIGHTNINGOS_MAINTAINER=\"$MAINTAINER_NAME\"" ;;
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

# KProfiles (packages/apps/KProfiles from the manifest): add it to the build and grant sepolicy access.
#  1) PRODUCT_PACKAGES += KProfiles in the device tree (syncing alone does not build the app).
#  2) The app runs as uid system (system_app domain) and writes two kernel nodes:
#       /sys/kernel/kprofiles/kp_mode  and  /sys/module/kprofiles/parameters/auto_kp
#     Both get the sysfs_kprofiles label + access rules, written to
#     device/xiaomi/sepolicy/vendor (zz_kprofiles.te and a block in genfs_contexts).
# Only active if packages/apps/KProfiles exists, and idempotent (safe to run every build).
# Disable the sepolicy part with KPROFILES_SEPOLICY=false if the tree already has its own labels.
# Note: the nodes only exist if the kernel ships the Kprofiles driver; check on the device.
patch_kprofiles() {
    local app="packages/apps/KProfiles" tree="device/xiaomi/tapas" mk f
    [ -f "$app/Android.bp" ] || return 0

    # 1) PRODUCT_PACKAGES
    if [ -d "$tree" ]; then
        if grep -qsE 'PRODUCT_PACKAGES[[:space:]]*\+=[[:space:]]*KProfiles([[:space:]]|$)' "$tree"/*.mk; then
            info "KProfiles is already in PRODUCT_PACKAGES."
        else
            mk=""
            for f in "$tree/device.mk" "$tree"/*.mk; do
                [ -f "$f" ] && grep -q 'PRODUCT_PACKAGES' "$f" && { mk="$f"; break; }
            done
            if [ -n "$mk" ]; then
                printf '\n# KProfiles (added by build_roms.sh)\nPRODUCT_PACKAGES += KProfiles\n' >> "$mk"
                success "KProfiles added to PRODUCT_PACKAGES ($mk)."
            else
                warn "No .mk with PRODUCT_PACKAGES in $tree; add 'PRODUCT_PACKAGES += KProfiles' manually."
            fi
        fi
    else
        warn "$tree not found; KProfiles not added to PRODUCT_PACKAGES."
    fi

    # 2) Sepolicy
    [ "${KPROFILES_SEPOLICY:-true}" = "true" ] || return 0
    local pol="device/xiaomi/sepolicy/vendor" pub="system/sepolicy/public"
    [ -d "$pol" ] || { warn "$pol not found; KProfiles sepolicy skipped."; return 0; }
    # Remove our own output first, then check whether the tree already has its own labels/rules
    local gf="$pol/genfs_contexts"
    rm -f "$pol/zz_kprofiles.te"
    [ -f "$gf" ] && sed -i '/^# BEGIN KPROFILES/,/^# END KPROFILES/d' "$gf"
    # The device tree may already carry the type or genfscon lines; declaring them twice breaks
    # checkpolicy, so only write what is missing. Duplicate allow rules are harmless.
    local sd have_type=0 have_kern=0 have_mod=0 existing=()
    for sd in "$pol" device/qcom/sepolicy_vndr/sm6225 "$tree/sepolicy"; do [ -d "$sd" ] && existing+=("$sd"); done
    grep -rqsE --include='*.te' '^[[:space:]]*type[[:space:]]+sysfs_kprofiles[[:space:],;]' "${existing[@]}" && have_type=1
    grep -rqsE --include=genfs_contexts '^[[:space:]]*genfscon[[:space:]]+sysfs[[:space:]]+/kernel/kprofiles' "${existing[@]}" && have_kern=1
    grep -rqsE --include=genfs_contexts '^[[:space:]]*genfscon[[:space:]]+sysfs[[:space:]]+/module/kprofiles' "${existing[@]}" && have_mod=1

    # App domain: system_app, plus the *_36 variant (Android 17) if the platform defines it
    local doms="system_app" d
    for d in system_app_36; do
        grep -rqE "^type[[:space:]]+$d\b" "$pub" 2>/dev/null && doms="$doms $d"
    done

    {
        echo "# Auto-generated by build_roms.sh (KProfiles). Do not edit."
        [ "$have_type" -eq 1 ] || echo "type sysfs_kprofiles, fs_type, sysfs_type;"
        echo "allow init sysfs_kprofiles:dir { getattr search };"
        echo "allow init sysfs_kprofiles:file { getattr setattr open read write };"
        for d in $doms; do
            echo "allow $d sysfs_kprofiles:dir r_dir_perms;"
            echo "allow $d sysfs_kprofiles:file rw_file_perms;"
        done
    } > "$pol/zz_kprofiles.te"

    # genfscon block (already cleaned above, so it never piles up)
    [ -f "$gf" ] || : > "$gf"
    {
        echo "# BEGIN KPROFILES (build_roms.sh)"
        [ "$have_kern" -eq 1 ] || echo "genfscon sysfs /kernel/kprofiles u:object_r:sysfs_kprofiles:s0"
        [ "$have_mod" -eq 1 ] || echo "genfscon sysfs /module/kprofiles u:object_r:sysfs_kprofiles:s0"
        echo "# END KPROFILES"
    } >> "$gf"
    success "KProfiles sepolicy generated ($doms): $pol/zz_kprofiles.te + genfs_contexts"
}

# PixelOS: breakfast -> lunch custom_<device>-<release>-<variant>. The public device tree only has
# lineage_tapas.mk, so custom_tapas.mk is created from it (inherits vendor/custom) and registered.
patch_pixelos_product() {
    local dt="device/xiaomi/tapas"
    # The 17.2 device tree already ships custom_tapas.mk, so there is nothing to create
    [ -f "$dt/custom_tapas.mk" ] && [ ! -f "$dt/lineage_tapas.mk" ] && return 0
    [ -f "$dt/lineage_tapas.mk" ] || { warn "lineage_tapas.mk not found in $dt"; return 0; }
    sed -e 's#vendor/lineage/config/common_full_phone.mk#vendor/custom/config/common_full_phone.mk#' \
        -e 's/^PRODUCT_NAME := lineage_tapas/PRODUCT_NAME := custom_tapas/' \
        "$dt/lineage_tapas.mk" > "$dt/custom_tapas.mk"
    grep -q 'custom_tapas.mk' "$dt/AndroidProducts.mk" || \
        sed -i 's#^\(    \$(LOCAL_DIR)/lineage_tapas\.mk\)$#\1 \\\n    $(LOCAL_DIR)/custom_tapas.mk#' "$dt/AndroidProducts.mk"
    success "PixelOS product custom_tapas prepared."
}

# PixelOS has packages/apps/DolbyAtmos, while hardware/dolby (LunarisDolby) uses the same
# prebuilt_etc module name: "preinstalled-packages-platform-dolby.xml". Kati stops with
# "MODULE.TARGET.ETC.preinstalled-packages-platform-dolby.xml already defined by packages/apps/DolbyAtmos".
# The LunarisDolby module gets a unique name; the installed file name stays the same (filename:).
# Only active if both modules exist; safe to run repeatedly.
patch_dolby_dup() {
    local bp="hardware/dolby/LunarisDolby/Android.bp"
    [ -f "$bp" ] && [ -f packages/apps/DolbyAtmos/Android.bp ] || return 0
    grep -q '"preinstalled-packages-platform-dolby.xml"' packages/apps/DolbyAtmos/Android.bp || return 0
    grep -qE '^[[:space:]]+name: "preinstalled-packages-platform-dolby.xml"' "$bp" || return 0
    python3 - "$bp" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
s = p.read_text()
old, new = "preinstalled-packages-platform-dolby.xml", "preinstalled-packages-platform-lunaris-dolby.xml"
s = s.replace('required: ["%s"]' % old, 'required: ["%s"]' % new)
s = s.replace('    name: "%s",\n' % old, '    name: "%s",\n    filename: "%s",\n' % (new, old))
p.write_text(s)
PY
    if grep -q 'name: "preinstalled-packages-platform-lunaris-dolby.xml"' "$bp"; then
        success "LunarisDolby sysconfig module renamed (clashed with DolbyAtmos)."
    else
        warn "Dolby duplicate patch did not match, check $bp"
    fi
}

# PixelOS uses its bundled Dolby (packages/apps/DolbyAtmos, package co.aospa.dolby), not LunarisDolby
# from hardware/dolby. What is still used from hardware/dolby: the DAX HAL/service, codec2, config,
# properties and sepolicy. What is changed:
#  1) LunarisDolby/Android.bp is disabled (it holds the app + two sysconfig modules; one of them
#     clashes with DolbyAtmos, see patch_dolby_dup).
#  2) PRODUCT_PACKAGES in dolby.mk: LunarisDolby -> DolbyAtmos.
#  3) DolbyAtmos uses sharedUserId android.uid.system, so it runs in the system_app domain, not
#     platform_app. The hal_dms rules in hardware/dolby only cover platform_app, so the same rules
#     are written for system_app (and system_app_36 if the platform defines it).
# Idempotent; runs every build.
patch_pixelos_dolby() {
    local d="hardware/dolby" app="packages/apps/DolbyAtmos"
    [ -f "$d/dolby.mk" ] || return 0
    [ -f "$app/Android.bp" ] || { warn "$app missing; LunarisDolby not replaced."; return 0; }

    local bp="$d/LunarisDolby/Android.bp"
    if [ -f "$bp" ]; then
        mv -f "$bp" "$bp.disabled"
        success "LunarisDolby disabled ($bp)."
    fi

    if grep -qE '^[[:space:]]+LunarisDolby[[:space:]]*$' "$d/dolby.mk"; then
        sed -i -E -e 's/^([[:space:]]+)LunarisDolby[[:space:]]*$/\1DolbyAtmos/' \
                  -e 's/^# LunarisDolby[[:space:]]*$/# DolbyAtmos (bundled with PixelOS)/' "$d/dolby.mk"
        success "dolby.mk: LunarisDolby replaced with DolbyAtmos."
    fi

    local pol="$d/sepolicy/vendor" out doms="system_app" x
    [ -d "$pol" ] || return 0
    out="$pol/zz_pixelos_dolby.te"
    grep -rqE '^type[[:space:]]+system_app_36\b' system/sepolicy/public 2>/dev/null && doms="$doms system_app_36"
    {
        echo "# Auto-generated by build_roms.sh (PixelOS DolbyAtmos). Do not edit."
        for x in $doms; do
            echo "hal_client_domain($x, hal_dms)"
        done
    } > "$out"
    success "Bundled Dolby sepolicy generated ($doms): $out"
}

# Android 17 (RELEASE_BOARD_API_LEVEL >= 202604): check-selinux-treble-labeling fails the build
# if a platform app is labeled through the vendor seapp_contexts. The tapas blobs have one case:
#   PowerOffAlarm.apk (system_ext, com.qualcomm.qti.poweroffalarm) -> domain vendor_poweroffalarm_app
# An official tracking list is used so only this known violation is relaxed; new violations
# still fail the build. Add an entry here if another violation really comes from a vendor blob.
# Only active if the source has treble_labeling_tests.py (Android 17); idempotent.
patch_treble_labeling() {
    local dt="device/xiaomi/tapas" mk yml var
    [ -f system/sepolicy/tests/treble_labeling_tests.py ] || return 0
    [ -d "$dt" ] || return 0
    yml="$dt/treble_labeling_tracking_list.yaml"
    mk="$dt/device.mk"
    [ -f "$mk" ] || { warn "$mk not found; Treble Labeling tracking list not installed."; return 0; }
    cat > "$yml" <<'YAML'
# Auto-generated by build_roms.sh. Do not edit.
coredomain_in_vendor: []
platform_file_in_vendor_file_contexts: []
platform_apps_in_vendor_seapp_contexts:
  - apk: PowerOffAlarm.apk
    bug: 0
non_coredomain_for_platform_apps: []
coredomain_for_vendor_apps: []
YAML
    var="PRODUCT_SELINUX_TREBLE_LABELING_TRACKING_LIST_FILE"
    if ! grep -q "^$var" "$mk"; then
        printf '\n# Treble Labeling tracking list (added by build_roms.sh)\n%s := %s\n' "$var" "$yml" >> "$mk"
        success "Treble Labeling tracking list installed ($yml)."
    fi
}

# ROMs that get the gpt-utils and typec genfs patches (now all of them).
# Both patches are guarded and idempotent: they only change something if the macros are missing
# (gpt-utils.h) or the exact /class/typec line exists (genfs_contexts), so ROMs that do not need
# them are left untouched.
needs_a17_patches() {
    case $PROJECT in
        axion|lunaris|evolution|infinity|mist|lineage|halcyon|penguin|crdroid|pixelos|derpfest|lightning) return 0 ;;
        *) return 1 ;;
    esac
}

# Remove installed output (partitions, images, zips) without touching compiled objects, like
# `m installclean`. Used when the GApps variant changes, so system/product/system_ext do not
# reuse content from the previous build.
clean_installed_output() {
    local o="out/target/product/tapas"
    [ -d "$o" ] || return 0
    rm -rf "$o"/{system,system_ext,product,vendor,odm,vendor_dlkm,system_dlkm,root,ramdisk,recovery} \
           "$o"/obj/PACKAGING "$o"/*.img "$o"/*.zip "$o"/installed-files* 2>/dev/null
    success "Old installed output cleaned ($o)."
}

# LineageOS / crDroid GApps via MindTheGapps (https://github.com/MindTheGapps/vendor_gapps).
# The repo is synced to vendor/gapps (branch MTG_BRANCH) and arm64/arm64-vendor.mk is inherited
# from the tapas product makefile only when WITH_MTG=true, which apply_gapps exports for non-vanilla builds.
# Override the branch if it does not match your ROM version: MTG_BRANCH=<branch> ./build_roms.sh
MTG_BRANCH="${MTG_BRANCH:-cinnamonbun}"

# True when this ROM supports MindTheGapps and the non-vanilla variant is selected
uses_mtg() {
    case $PROJECT in lineage|crdroid) ;; *) return 1 ;; esac
    [ "$GAPPS" != "vanilla" ]
}

# Add/remove the vendor/gapps project in the local manifests (called in sync_source before repo sync)
setup_mindthegapps_manifest() {
    local f=".repo/local_manifests/mindthegapps.xml"
    if uses_mtg; then
        mkdir -p .repo/local_manifests
        cat > "$f" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<manifest>
    <remote name="mtg" fetch="https://github.com/MindTheGapps" />
    <project path="vendor/gapps" name="vendor_gapps" remote="mtg" revision="$MTG_BRANCH" clone-depth="1" />
</manifest>
XML
        info "MindTheGapps ($MTG_BRANCH) added to the local manifest."
    else
        rm -f "$f"
    fi
}

# Rebuild-only has no repo sync, so make sure vendor/gapps exists before building
ensure_mindthegapps_source() {
    uses_mtg || return 0
    if [ ! -f vendor/gapps/arm64/arm64-vendor.mk ]; then
        info "vendor/gapps missing, cloning MindTheGapps ($MTG_BRANCH)..."
        rm -rf vendor/gapps
        git clone --depth 1 -b "$MTG_BRANCH" https://github.com/MindTheGapps/vendor_gapps vendor/gapps || {
            error "Could not clone MindTheGapps branch '$MTG_BRANCH'. Set MTG_BRANCH to a valid branch."
            return 1
        }
    fi
    [ -f vendor/gapps/arm64/arm64-vendor.mk ] || {
        error "vendor/gapps/arm64/arm64-vendor.mk not found on branch '$MTG_BRANCH'."
        return 1
    }
}

# Hook MindTheGapps into the LineageOS/crDroid product; the block is skipped unless WITH_MTG=true.
# Applied to lineage_tapas.mk and, if the tree has it, crdroid_tapas.mk.
# Idempotent: the block is removed and re-added on every run.
patch_mtg_product() {
    case $PROJECT in lineage|crdroid) ;; *) return 0 ;; esac
    # crDroid's LatinIME already ships libjni_latinimegoogle; drop the MindTheGapps copy
    if [ "$PROJECT" = "crdroid" ] && [ -f vendor/gapps/arm64/arm64-vendor.mk ]; then
        sed -i '/^[[:space:]]*libjni_latinimegoogle[[:space:]]*\\\?[[:space:]]*$/d' vendor/gapps/arm64/arm64-vendor.mk
        perl -0pi -e 's/cc_prebuilt_library_shared \{\s*name: "libjni_latinimegoogle",[^}]*\}\n*//' vendor/gapps/arm64/Android.bp
    fi
    local dt="device/xiaomi/tapas" mk found=0
    for mk in "$dt/lineage_tapas.mk" "$dt/crdroid_tapas.mk"; do
        [ -f "$mk" ] || continue
        found=1
        sed -i '/^# BEGIN MTG/,/^# END MTG/d' "$mk"
        uses_mtg || continue
        cat >> "$mk" <<'MK'

# BEGIN MTG (added by build_roms.sh)
ifeq ($(WITH_MTG),true)
$(call inherit-product, vendor/gapps/arm64/arm64-vendor.mk)
endif
# END MTG
MK
        success "MindTheGapps hooked into $mk."
    done
    [ "$found" -eq 1 ] || warn "No lineage_tapas.mk / crdroid_tapas.mk in $dt; MindTheGapps not hooked."
    return 0
}

# Ask for the build type. Runs after select_gapps, which rebuilds BUILD_CMD for Axion/PenguinOS.
select_variant() {
    echo -e "\n${BOLD}Build type:${NC}"
    echo -e "  ${BOLD}1.${NC} user (daily use / release)"
    echo -e "  ${BOLD}2.${NC} userdebug (debugging, adb root)"
    echo -e "  ${BOLD}3.${NC} eng (development only)"
    local v
    read -r -p "Choice [1-3]: " v
    case $v in
        1) VARIANT="user" ;;
        2) VARIANT="userdebug" ;;
        3) VARIANT="eng" ;;
        *) return 1 ;;
    esac
    case $PROJECT in
        penguin) BUILD_CMD="$BUILD_CMD -t $VARIANT" ;;
        *)
            BUILD_CMD="${BUILD_CMD/ tapas user/" tapas $VARIANT"}"
            BUILD_CMD="${BUILD_CMD/-user &&/"-$VARIANT &&"}"
            ;;
    esac
    success "Build type: $VARIANT"
}

# hardware/xiaomi's touch service needs the LineageOS "vendor.lineage.touch" AIDL. tapas does not
# install it, so disable the module on sources without that AIDL, and restore it otherwise.
patch_xiaomi_touch() {
    local bp="hardware/xiaomi/aidl/touch/Android.bp" d dirs=() have=0
    [ -f "$bp" ] || [ -f "$bp.disabled" ] || return 0
    for d in hardware/lineage vendor/lineage; do [ -d "$d" ] && dirs+=("$d"); done
    if [ "${#dirs[@]}" -gt 0 ] && grep -rqs --include=Android.bp 'name: "vendor\.lineage\.touch"' "${dirs[@]}"; then
        have=1
    fi
    if [ "$have" -eq 1 ]; then
        [ -f "$bp.disabled" ] && [ ! -f "$bp" ] && mv -f "$bp.disabled" "$bp"
    elif [ -f "$bp" ]; then
        mv -f "$bp" "$bp.disabled"
        success "Xiaomi touch module disabled (vendor.lineage.touch AIDL not in this source)."
    fi
    return 0
}

# PenguinOS lunch runs barista.py, which needs vendor/aospa/products/<device>/beans.xml.
# tapas is not an official AOSPA device, so an empty one is enough (sources come from local manifests).
# Also registers aospa_tapas.mk if the device tree has it commented out.
patch_penguin_product() {
    local dt="device/xiaomi/tapas" beans="vendor/aospa/products/tapas/beans.xml" ap
    ap="$dt/AndroidProducts.mk"
    if [ -d vendor/aospa/products ] && [ ! -f "$beans" ]; then
        mkdir -p "$(dirname "$beans")"
        printf '%s\n' "<?xml version='1.0' encoding='utf-8'?>" "<manifest>" "</manifest>" > "$beans"
        success "Created $beans."
    fi
    [ -f "$dt/aospa_tapas.mk" ] && [ -f "$ap" ] || { warn "aospa_tapas.mk missing in $dt."; return 0; }
    grep -qE '^[^#]*\$\(LOCAL_DIR\)/aospa_tapas\.mk' "$ap" && return 0
    printf '\nPRODUCT_MAKEFILES += $(LOCAL_DIR)/aospa_tapas.mk\n' >> "$ap"
    success "aospa_tapas registered in AndroidProducts.mk."
}

# PenguinOS already has some QCOM modules; drop the duplicates from hardware/qcom-caf/common.
patch_penguin_qcom_dup() {
    [ "$PROJECT" = "penguin" ] || return 0
    python3 - <<'PY'
import pathlib, re
NAME = re.compile(r'^\s*name:\s*"([^"]+)"', re.M)
BLOCK = re.compile(r'^\w+ \{\n.*?^\}\n\n?', re.M | re.S)
CM = "hardware/qcom-caf/common/"
for mine, other in (
    ("Android.bp", "device/qcom/common/Android.bp"),
    ("fwk-detect/Android.bp", "vendor/qcom/opensource/core-utils/fwk-detect/Android.bp"),
    ("memtrack/Android.bp", "device/qcom/vendor-common/memtrack/Android.bp"),
):
    a, b = pathlib.Path(CM + mine), pathlib.Path(other)
    if not (a.is_file() and b.is_file()):
        continue
    have = set(NAME.findall(b.read_text()))
    def drop(m):
        n = NAME.search(m[0])
        return "" if n and n[1] in have else m[0]
    old = a.read_text()
    new = BLOCK.sub(drop, old)
    if new != old:
        a.write_text(new)
        print("Duplicate modules removed from", a)
PY
}

# Drop soong namespace imports that do not exist in the PenguinOS source.
patch_penguin_namespaces() {
    [ "$PROJECT" = "penguin" ] || return 0
    python3 - <<'PY'
import pathlib, re
def keep(m):
    bp = pathlib.Path(m[1]) / "Android.bp"
    return m[0] if bp.is_file() and "soong_namespace" in bp.read_text() else ""
for f in ("hardware/qcom-caf/common/os_pickup_qssi.bp", "device/xiaomi/tapas/Android.bp"):
    p = pathlib.Path(f)
    if not p.is_file():
        continue
    old = p.read_text()
    new = re.sub(r'^soong_namespace \{\n.*?^\}',
                 lambda b: re.sub(r'^[ \t]*"([^"]+)",?[ \t]*\n', keep, b[0], flags=re.M),
                 old, flags=re.M | re.S)
    if new != old:
        p.write_text(new)
        print("Missing namespaces removed from", f)
PY
}

# PenguinOS pulls vendor/gms from a codeberg repo that may require a login, which makes repo sync
# fail forever. Drop it when unreadable; the build then falls back to vanilla.
strip_penguin_gms() {
    local f=".repo/local_manifests/device_manifest.xml" name="PenguinOS/android_vendor_gms"
    [ "$PROJECT" = "penguin" ] && [ -f "$f" ] || return 0
    grep -q "remove-project name=\"$name\"" "$f" && return 0
    GIT_TERMINAL_PROMPT=0 timeout 60 git ls-remote --exit-code --heads \
        https://codeberg.org/PenguinOS/android_vendor_gms celerity >/dev/null 2>&1 && return 0
    sed -i "s#</manifest>#  <remove-project name=\"$name\" />\n</manifest>#" "$f"
    warn "vendor/gms is not accessible; PenguinOS will be built vanilla."
}

# Stop early with a clear message if the lunch product is missing, instead of failing after lunch
# with "Cannot locate product". Skip with SKIP_PREFLIGHT=1.
preflight_product() {
    [ "${SKIP_PREFLIGHT:-0}" = "1" ] && return 0
    local prod dt="device/xiaomi/tapas"
    case $PROJECT in
        infinity) prod="infinity" ;;
        halcyon)  prod="halcyon" ;;
        penguin)  prod="aospa" ;;
        pixelos)  prod="custom" ;;
        *)        prod="lineage" ;;
    esac
    [ -f "$dt/${prod}_tapas.mk" ] || { error "Preflight: ${prod}_tapas.mk not found in $dt (check the manifest's device tree branch)."; return 1; }
    grep -qE '^[^#]*\$\(LOCAL_DIR\)/'"${prod}"'_tapas\.mk' "$dt/AndroidProducts.mk" || {
        error "Preflight: ${prod}_tapas.mk is not registered in $dt/AndroidProducts.mk."; return 1; }
    success "Preflight: ${prod}_tapas found."
}

# Some build/soong copies import remoteexec in aapt2.go without using it, and Go then refuses to
# compile Soong. Drop the import only when nothing in that file uses the package.
patch_soong_unused_import() {
    local f="build/soong/java/aapt2.go"
    [ -f "$f" ] || return 0
    grep -qE '^[[:space:]]*"android/soong/remoteexec"[[:space:]]*$' "$f" || return 0
    grep -q 'remoteexec\.' "$f" && return 0
    sed -i '\#^[[:space:]]*"android/soong/remoteexec"[[:space:]]*$#d' "$f"
    success "Removed the unused remoteexec import from $f."
}

# The main branch of the manifest repo has one folder per ROM: <rom>/device_manifest.xml
fetch_local_manifest() {
    local cache=".repo/topaz_manifest" lm=".repo/local_manifests" src
    print_header "Local manifest: main/$PROJECT"
    if [ -d "$cache/.git" ]; then
        git -C "$cache" fetch -q "$MANIFEST_URL" main && git -C "$cache" reset -q --hard FETCH_HEAD || return 1
    else
        git clone -q "$MANIFEST_URL" -b main "$cache" || return 1
    fi
    src="$cache/$PROJECT/device_manifest.xml"
    [ -f "$src" ] || { error "No $PROJECT/device_manifest.xml in the main branch of $MANIFEST_URL."; return 1; }
    # Older versions of this script cloned a per-ROM branch here; keep it aside, repo does not read it there
    if [ -d "$lm/.git" ]; then
        mv "$lm" "$lm.old-$(date +%Y%m%d-%H%M%S)" || return 1
    fi
    mkdir -p "$lm" && cp "$src" "$lm/device_manifest.xml"
}

sync_source() {
    # Restore the manifest to its original state so repo init does not clash with earlier edits
    if [ -d .repo/manifests ]; then
        git -C .repo/manifests checkout -q -- . || return 1
    fi

    print_header "repo init: $PROJECT"
    repo init "${INIT_ARGS[@]}" || return 1

    fetch_local_manifest || return 1

    strip_penguin_gms
    setup_mindthegapps_manifest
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
    needs_a17_patches && patch_gpt_utils
    needs_a17_patches && patch_typec_genfs
    patch_telephony_wrapper
    patch_app36_sepolicy
    patch_miuicam_sepolicy
    patch_kprofiles
    patch_treble_labeling
    [ "$PROJECT" = "pixelos" ] && patch_pixelos_dolby
    patch_dolby_dup
    [ "$PROJECT" = "pixelos" ] && patch_pixelos_product
    patch_xiaomi_touch
    [ "$PROJECT" = "penguin" ] && patch_penguin_product
    patch_mtg_product
    success "Sync and cleanup finished."
}

run_build() {
    if [ ! -f build/envsetup.sh ]; then
        error "Source is incomplete. Run a sync first (menu 1-12)."
        return 1
    fi
    patch_device_gms
    needs_a17_patches && patch_gpt_utils
    needs_a17_patches && patch_typec_genfs
    [ "$PROJECT" = "evolution" ] && patch_sdk_version
    patch_telephony_wrapper
    patch_app36_sepolicy
    patch_miuicam_sepolicy
    patch_kprofiles
    patch_treble_labeling
    [ "$PROJECT" = "pixelos" ] && patch_pixelos_dolby
    patch_dolby_dup
    [ "$PROJECT" = "pixelos" ] && patch_pixelos_product
    ensure_mindthegapps_source || return 1
    patch_mtg_product
    patch_xiaomi_touch
    [ "$PROJECT" = "penguin" ] && patch_penguin_product
    patch_penguin_qcom_dup
    patch_penguin_namespaces
    preflight_product || return 1
    patch_protobuf_dup
    patch_soong_unused_import
    [ "$PROJECT" = "mist" ] && patch_contacts_tokenizer
    apply_maintainer
    local log="build-$(date +%Y%m%d-%H%M%S).log"
    local last=""
    [ -f .gapps_variant ] && last=$(cat .gapps_variant)
    if [ -n "$last" ] && [ "$last" != "$GAPPS-$VARIANT" ]; then
        warn "Previous variant was '$last', now '$GAPPS-$VARIANT'. Old installed output is removed so the images are rebuilt."
        clean_installed_output
    fi
    echo "$GAPPS-$VARIANT" > .gapps_variant
    print_header "Build: $PROJECT [$GAPPS, $VARIANT] (log: $log)"
    local pre=""
    [ -n "$GAPPS_EXPORTS" ] && pre+="$GAPPS_EXPORTS && "
    [ -n "$MAINT_EXPORTS" ] && pre+="$MAINT_EXPORTS && "
    (
        . build/envsetup.sh || exit 1
        if [ "$USE_RBE" = true ]; then
            . "$HOME/.rbe/rbe-auto.sh" && rbe_auto "$PWD" || exit 1
        else
            # The server environment may already have RBE switched on, so turn it off explicitly
            export USE_RBE=false
        fi
        eval "${pre}${BUILD_CMD}"
    ) 2>&1 | tee "$log"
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
    echo -e "  ${BOLD}9.${NC} crDroid"
    echo -e "  ${BOLD}10.${NC} PixelOS"
    echo -e "  ${BOLD}11.${NC} DerpFest"
    echo -e "  ${BOLD}12.${NC} LightningOS"
    echo -e "  ${BOLD}13.${NC} Rebuild only (no sync)"
    echo -e "  ${BOLD}14.${NC} ${RED}Exit${NC}"
    echo ""
    read -r -p "Choice [1-14]: " CHOICE || exit 0

    SKIP_SYNC=false
    case $CHOICE in
        [1-9]|1[0-2]) set_project_env "$CHOICE" ;;
        13)
            echo -e "\n  1. Axion\n  2. Lunaris\n  3. Evolution\n  4. Infinity\n  5. Mist\n  6. LineageOS\n  7. Halcyon\n  8. PenguinOS\n  9. crDroid\n  10. PixelOS\n  11. DerpFest\n  12. LightningOS"
            read -r -p "Choice [1-12]: " RESTART_CHOICE
            set_project_env "$RESTART_CHOICE" || { error "Invalid choice."; sleep 2; continue; }
            SKIP_SYNC=true
            ;;
        14) success "Exiting."; exit 0 ;;
        *) error "Invalid choice."; sleep 2; continue ;;
    esac

    select_gapps || { error "Invalid GApps choice."; sleep 2; continue; }
    select_variant || { error "Invalid build type."; sleep 2; continue; }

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

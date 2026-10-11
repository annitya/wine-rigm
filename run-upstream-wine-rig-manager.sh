#!/usr/bin/env bash
# Install or run Rig Manager with a private upstream Wine build and prefix.
set -euo pipefail

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
usage() {
    cat <<'EOF'
Usage: ./run-upstream-wine-rig-manager.sh [--installer FILE] [--prefix DIR] [--install-only]

Runs the Wine build made by build-upstream-wine.sh. The default prefix is a
new private build/rigm-vanilla-prefix; no Proton launcher or compatdata is used.
RIGM_BUILD_DIR overrides the build root. RIGM_WINEDEBUG overrides logging.
EOF
}

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
start_dir=$(pwd -P)
default_build_root="$script_dir/build"
if [[ -d "$script_dir/../build/wine-upstream-11.0" ]]; then
    default_build_root=$(realpath -e -- "$script_dir/../build")
fi
build_root=${RIGM_BUILD_DIR:-$default_build_root}
prefix=
installer=
install_only=0
while (( $# )); do
    case $1 in
        --installer) (( $# >= 2 )) || die "--installer needs a file"; installer=$2; shift 2 ;;
        --prefix) (( $# >= 2 )) || die "--prefix needs a directory"; prefix=$2; shift 2 ;;
        --install-only) install_only=1; shift ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; die "Unknown argument: $1" ;;
    esac
done
build_root=$(realpath -e -- "$build_root") || die "Build root not found: $build_root"
wine_dir="$build_root/wine-upstream-11.0-dist"
prefix=${prefix:-"$build_root/rigm-vanilla-prefix"}

wine="$wine_dir/bin/wine"
wineserver="$wine_dir/bin/wineserver"
wineboot="$wine_dir/bin/wineboot"
winepath="$wine_dir/bin/winepath"
for executable in "$wine" "$wineserver" "$wineboot" "$winepath"; do
    [[ -x "$executable" ]] || die "Missing standalone Wine executable: $executable"
done
[[ "$prefix" != */pfx ]] || die "Use a standalone Wine prefix, not a Proton pfx directory"
mkdir -p -- "$prefix" "$start_dir/rig-manager-logs"
prefix=$(realpath -e -- "$prefix")
run_dir=$(mktemp -d -- "$start_dir/rig-manager-logs/wine-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXXXX")
export WINEPREFIX="$prefix" WINEARCH=win64 WINESERVER="$wineserver"
export PATH="$wine_dir/bin:$PATH"
unset STEAM_COMPAT_DATA_PATH STEAM_COMPAT_CLIENT_INSTALL_PATH PROTON_LOG PROTON_LOG_DIR PROTON_USE_XALIA WINEDLLOVERRIDES WINELOADER
export WINEDEBUG=${RIGM_WINEDEBUG:--all,+timestamp,+pid,+tid,+seh,+winusb,+wineusb,+mscoree,+loaddll}

printf 'Wine: %s\nPrefix: %s\nLogs: %s\n' "$wine_dir" "$prefix" "$run_dir"
"$wine" --version > "$run_dir/wine-version.txt"
if [[ ! -f "$prefix/system.reg" ]]; then
    "$wineboot" -u > "$run_dir/wineboot.log" 2>&1 ||
        die "Wine prefix initialization failed; inspect $run_dir/wineboot.log"
    "$wineserver" -w > "$run_dir/wineboot-wait.log" 2>&1 ||
        die "Wine prefix initialization did not finish; inspect $run_dir/wineboot-wait.log"
fi

app_dir="$prefix/drive_c/Program Files/Kemper Amps/Rig Manager"
exe="$app_dir/Rig Manager.exe"
if [[ ! -f "$exe" ]]; then
    if [[ -z "$installer" ]]; then
        installer="$build_root/rig-manager-installer/Rig_Manager_4_2_12_Windows 64-bit.msi"
    fi
    installer=$(realpath -e -- "$installer") || die "Rig Manager MSI not found: $installer"
    [[ -f "$installer" ]] || die "Rig Manager MSI not found: $installer"
    printf 'Installing Rig Manager from %s\n' "$installer"
    printf 'In the MSI dialog, leave its optional app launch unchecked.\n'
    msi_windows=$("$winepath" -w "$installer")
    msi_log_windows=$("$winepath" -w "$run_dir/msiexec.log")
    if "$wine" msiexec /i "$msi_windows" "/l*v" "$msi_log_windows" \
            > "$run_dir/installer-launcher.log" 2>&1; then
        "$wineserver" -w > "$run_dir/installer-wait.log" 2>&1 || true
    else
        die "Rig Manager installation failed; inspect $run_dir/installer-launcher.log and msiexec.log"
    fi
fi
[[ -f "$exe" ]] || die "Rig Manager executable is missing after installation: $exe"
for dll in connectivity.dll KemperControlLibrary.dll; do
    [[ -f "$app_dir/$dll" ]] || die "Rig Manager DLL is missing: $app_dir/$dll"
done
sha256sum -- "$exe" "$app_dir/connectivity.dll" "$app_dir/KemperControlLibrary.dll" \
    > "$run_dir/installed-app-hashes-before.txt"
if (( install_only )); then
    printf 'Rig Manager installed. Logs: %s\n' "$run_dir"
    exit 0
fi

debug_log=
for candidate in "$prefix"/drive_c/users/*/Documents/Kemper\ Amps/RigManager/DebugLog.txt; do
    [[ -f "$candidate" ]] && debug_log=$candidate
done
previous_debug_hash=
if [[ -n "$debug_log" ]]; then
    previous_debug_hash=$(sha256sum -- "$debug_log")
    previous_debug_hash=${previous_debug_hash%% *}
fi
printf 'Starting Rig Manager...\n'
cd -- "$app_dir"
if "$wine" "$exe" > "$run_dir/launcher.log" 2>&1; then
    app_status=0
else
    app_status=$?
fi
printf '%s\n' "$app_status" > "$run_dir/exit-status.txt"
sha256sum -- "$exe" "$app_dir/connectivity.dll" "$app_dir/KemperControlLibrary.dll" \
    > "$run_dir/installed-app-hashes-after.txt"
for candidate in "$prefix"/drive_c/users/*/Documents/Kemper\ Amps/RigManager/DebugLog.txt; do
    [[ -f "$candidate" ]] || continue
    current_debug_hash=$(sha256sum -- "$candidate")
    if [[ ${current_debug_hash%% *} != "$previous_debug_hash" ]]; then
        cp -a -- "$candidate" "$run_dir/DebugLog.txt"
        break
    fi
done
printf 'Rig Manager exit status: %s\nLogs: %s\n' "$app_status" "$run_dir"
exit "$app_status"

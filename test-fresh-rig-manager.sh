#!/usr/bin/env bash
# Install Rig Manager in a fresh prefix or run an existing installation with the complete Proton build.
set -euo pipefail

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

usage() {
    printf 'Usage: %s [Rig_Manager_4_2_12_Windows 64-bit.msi]\n' "$0"
    printf '       %s --reuse COMPATDATA_DIR\n' "$0"
}
if [[ ${1:-} == --help || ${1:-} == -h ]]; then
    usage
    exit 0
fi
reuse=0
if [[ ${1:-} == --reuse ]]; then
    (( $# == 2 )) || { usage >&2; exit 1; }
    reuse=1
    compatdata_dir=$(realpath -e -- "$2")
elif (( $# > 1 )); then
    usage >&2
    exit 1
fi

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
start_dir=$(pwd -P)
project_dir=$script_dir
if [[ ! -d "$project_dir/build/build-rigm-test/dist" &&
      -d "$script_dir/../build/build-rigm-test/dist" ]]; then
    project_dir=$(realpath -e -- "$script_dir/..")
fi
proton_dir="$project_dir/build/build-rigm-test/dist"
proton_dir=$(realpath -e -- "$proton_dir")
[[ -x "$proton_dir/proton" ]] || die "Missing built Proton launcher: $proton_dir/proton"
[[ -f "$proton_dir/files/lib/wine/x86_64-unix/win32u.so" ]] || die "Missing built win32u.so"
if (( reuse )); then
    [[ -d "$compatdata_dir/pfx/drive_c/windows" ]] || die "Not a Proton compatdata directory: $compatdata_dir"
else
    installer=${1:-"$project_dir/build/rig-manager-installer/Rig_Manager_4_2_12_Windows 64-bit.msi"}
    installer=$(realpath -e -- "$installer")
    [[ -f "$installer" ]] || die "Missing Rig Manager installer: $installer"
fi

steam_dir=${STEAM_COMPAT_CLIENT_INSTALL_PATH:-}
if [[ -z "$steam_dir" ]]; then
    for candidate in "$HOME/.steam/root" "$HOME/.steam/steam" "$HOME/.local/share/Steam"; do
        if [[ -d "$candidate" ]]; then
            steam_dir=$(realpath -e -- "$candidate")
            break
        fi
    done
fi
[[ -d "$steam_dir" ]] || die "Set STEAM_COMPAT_CLIENT_INSTALL_PATH to your Steam directory"

mkdir -p -- "$project_dir/build" "$start_dir/rig-manager-logs"
if (( reuse )); then
    run_label=rerun
else
    run_label=fresh
    compatdata_dir=$(mktemp -d -- "$project_dir/build/rigm-fresh-prefix-XXXXXXXX")
fi
run_dir=$(mktemp -d -- "$start_dir/rig-manager-logs/$run_label-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXXXX")
mkdir -p -- "$run_dir/app"

to_windows_path() {
    local path=$1
    printf 'Z:%s\n' "${path//\//\\}"
}

export STEAM_COMPAT_DATA_PATH="$compatdata_dir"
export STEAM_COMPAT_CLIENT_INSTALL_PATH="$steam_dir"
export SteamGameId=${SteamGameId:-0}
export SteamAppId=${SteamAppId:-0}
export PROTON_LOG=1
export PROTON_USE_XALIA=0
unset WINEDLLOVERRIDES

printf 'Compatdata: %s\nLogs: %s\n' "$compatdata_dir" "$run_dir"
if (( ! reuse )); then
    printf 'Installer: %s\n' "$installer"
    printf 'Complete the MSI installer, leaving its optional app launch unchecked.\n'
    mkdir -p -- "$run_dir/install"
    export PROTON_LOG_DIR="$run_dir/install"
    export WINEDEBUG=-all,+timestamp,+pid,+tid,+seh,+msi,+wineboot,+rundll32
    if "$proton_dir/proton" run msiexec /i "$(to_windows_path "$installer")" \
            /l\*v "$(to_windows_path "$run_dir/install/msiexec.log")" \
            2>&1 | tee "$run_dir/install/launcher.log"; then
        printf 'Installer exited successfully.\n'
    else
        die "Installer failed; inspect $run_dir/install"
    fi
fi

app_dir="$compatdata_dir/pfx/drive_c/Program Files/Kemper Amps/Rig Manager"
exe="$app_dir/Rig Manager.exe"
[[ -f "$exe" ]] || die "Installer finished but $exe is missing"
for dll in connectivity.dll KemperControlLibrary.dll; do
    [[ -f "$app_dir/$dll" ]] || die "Installer did not create $app_dir/$dll"
done
sha256sum -- "$exe" "$app_dir/connectivity.dll" "$app_dir/KemperControlLibrary.dll" |
    tee "$run_dir/installed-app-hashes.txt"
if (( ! reuse )); then
    connectivity_hash=$(sha256sum -- "$app_dir/connectivity.dll")
    editor_hash=$(sha256sum -- "$app_dir/KemperControlLibrary.dll")
    [[ ${connectivity_hash%% *} == 3e1c9bb31a5e33abccdeb611202f6cbbe7b5a41b332c6e1dc10793e65a1e2ddf ]] ||
        die "Freshly installed connectivity.dll differs from the tested 4.2.12 original"
    [[ ${editor_hash%% *} == a475e8eb2811a9578bbf6ce9c96cb2792a55f24d1593077a6cdb13c10a5f6c37 ]] ||
        die "Freshly installed KemperControlLibrary.dll differs from the tested 4.2.12 original"
fi

printf 'Launching installed Rig Manager from %s\n' "$exe"
export PROTON_LOG_DIR="$run_dir/app"
export DXVK_LOG_PATH="$run_dir/app"
export WINEDEBUG=${RIGM_WINEDEBUG:--all,+timestamp,+pid,+tid,+seh,+winusb,+wineusb,+mscoree}
debug_log="$compatdata_dir/pfx/drive_c/users/steamuser/Documents/Kemper Amps/RigManager/DebugLog.txt"
previous_debug_hash=
if [[ -f "$debug_log" ]]; then
    previous_debug_hash=$(sha256sum -- "$debug_log")
    previous_debug_hash=${previous_debug_hash%% *}
fi
cd -- "$app_dir"
if "$proton_dir/proton" run 'C:\Program Files\Kemper Amps\Rig Manager\Rig Manager.exe' \
        2>&1 | tee "$run_dir/app/launcher.log"; then
    app_status=0
else
    app_status=$?
fi
printf '%s\n' "$app_status" > "$run_dir/app/exit-status.txt"
printf 'Rig Manager launcher exit status: %s\n' "$app_status"
if [[ -f "$debug_log" ]]; then
    current_debug_hash=$(sha256sum -- "$debug_log")
    if [[ ${current_debug_hash%% *} != "$previous_debug_hash" ]]; then
        cp -a -- "$debug_log" "$run_dir/app/DebugLog.txt"
        printf 'Rig Manager DebugLog: %s\n' "$run_dir/app/DebugLog.txt"
    else
        printf 'Rig Manager did not update its DebugLog during this run.\n'
    fi
fi
exit "$app_status"

#!/usr/bin/env bash
# Run this on the host, beside wineusb-kemper.sys, winusb-kemper.dll,
# and wineusb-kemper.so. Uses an existing Proton installation and prefix.
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: run-rig-manager.sh [PROTON_DIR [COMPATDATA_DIR [EXE_PATH]]]

PROTON_DIR     Defaults to RIGPROTON, or:
              ~/.steam/root/compatibilitytools.d/Proton-CachyOS RigManager
COMPATDATA_DIR Defaults to STEAM_COMPAT_DATA_PATH; must contain the existing pfx/.
EXE_PATH       Optional Linux path; defaults to the Kemper Amps installation.

Restarts Wine in this prefix, updates all three USB modules, and starts Rig Manager.
Original files are backed up once as *.rigm-original.
Each run keeps its logs in a new rig-manager-logs/ directory beneath the
directory from which this script is started:
  rigmanager-winusb-real.log  Script output and Proton launcher output
  steam-<SteamGameId>.log    Wine trace from Proton
  <Rig Manager>_*.log        DXVK logs
Logging includes relay, winusb, wineusb, and exceptions; Xalia is disabled.
The existing SETUPAPX shim and patched connectivity.dll must already be installed.
EOF
}

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
    usage
    exit 0
fi

start_dir=$(pwd -P)
log_root="$start_dir/rig-manager-logs"
mkdir -p -- "$log_root"
run_dir=$(mktemp -d -- "$log_root/$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
log_file="$run_dir/rigmanager-winusb-real.log"
proton_log="$run_dir/steam-${SteamGameId:-0}.log"

main() {
if (( $# > 3 )); then
    usage >&2
    exit 1
fi

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
proton_dir=${1:-${RIGPROTON:-"$HOME/.steam/root/compatibilitytools.d/Proton-CachyOS RigManager"}}
compatdata_dir=${2:-${STEAM_COMPAT_DATA_PATH:-}}
[[ -n "$compatdata_dir" ]] || die "Set STEAM_COMPAT_DATA_PATH to your Rig Manager compatdata directory, or pass it as argument 2"
proton_dir=$(realpath -e -- "$proton_dir")
compatdata_dir=$(realpath -e -- "$compatdata_dir")
prefix="$compatdata_dir/pfx"
[[ -x "$proton_dir/proton" ]] || die "No executable Proton launcher in $proton_dir"
[[ -d "$prefix/drive_c/windows/system32/drivers" ]] || die "No existing Proton prefix in $compatdata_dir/pfx"

for artifact in winusb-kemper.dll wineusb-kemper.sys wineusb-kemper.so; do
    [[ -f "$script_dir/$artifact" ]] || die "Missing $script_dir/$artifact"
done

wine_dir=
for candidate in "$proton_dir/files/lib/wine" "$proton_dir/files/lib64/wine"; do
    if [[ -f "$candidate/x86_64-windows/winusb.dll" &&
          -f "$candidate/x86_64-windows/wineusb.sys" &&
          -f "$candidate/x86_64-unix/wineusb.so" ]]; then
        wine_dir=$candidate
        break
    fi
done
[[ -n "$wine_dir" ]] || die "Cannot find the installed x86_64 WinUSB/Wine USB modules"

if (( $# == 3 )); then
    exe=$(realpath -e -- "$3")
    launch_exe=$exe
else
    exe="$prefix/drive_c/Program Files/Kemper Amps/Rig Manager/Rig Manager.exe"
    launch_exe='C:\Program Files\Kemper Amps\Rig Manager\Rig Manager.exe'
fi
[[ -f "$exe" ]] || die "Executable not found: $exe"

steam_dir=${STEAM_COMPAT_CLIENT_INSTALL_PATH:-}
if [[ -z "$steam_dir" ]]; then
    for candidate in "$HOME/.steam/root" "$HOME/.steam/steam" "$HOME/.local/share/Steam"; do
        if [[ -d "$candidate" ]]; then
            steam_dir=$(realpath -e -- "$candidate")
            break
        fi
    done
fi
[[ -d "$steam_dir" ]] || die "Set STEAM_COMPAT_CLIENT_INSTALL_PATH to the Steam installation directory"

for destination in "$wine_dir/x86_64-windows" "$wine_dir/x86_64-unix" \
        "$prefix/drive_c/windows/system32" "$prefix/drive_c/windows/system32/drivers"; do
    [[ -w "$destination" ]] || die "Directory is not writable: $destination"
done
[[ -x "$proton_dir/files/bin/wineserver" ]] || die "Missing Proton wineserver"

# Stop the server for this prefix before replacing its driver and backend.
printf 'Restarting Wine for %s\n' "$prefix"
WINEPREFIX="$prefix" "$proton_dir/files/bin/wineserver" -k || true
WINEPREFIX="$prefix" "$proton_dir/files/bin/wineserver" -w || true

update_file() {
    local source=$1 destination=$2 temporary
    if [[ -e "$destination" || -L "$destination" ]]; then
        if [[ ! -e "$destination.rigm-original" && ! -L "$destination.rigm-original" ]]; then
            cp -a -- "$destination" "$destination.rigm-original"
        fi
    fi
    temporary=$(mktemp "${destination}.rigm-XXXXXX")
    if ! install -m 0755 -- "$source" "$temporary"; then
        rm -f -- "$temporary"
        return 1
    fi
    mv -fT -- "$temporary" "$destination"
    printf 'Updated %s\n' "$destination"
}

update_file "$script_dir/winusb-kemper.dll" "$wine_dir/x86_64-windows/winusb.dll"
update_file "$script_dir/wineusb-kemper.sys" "$wine_dir/x86_64-windows/wineusb.sys"
update_file "$script_dir/wineusb-kemper.so" "$wine_dir/x86_64-unix/wineusb.so"
update_file "$script_dir/winusb-kemper.dll" "$prefix/drive_c/windows/system32/winusb.dll"
update_file "$script_dir/wineusb-kemper.sys" "$prefix/drive_c/windows/system32/drivers/wineusb.sys"

export STEAM_COMPAT_DATA_PATH="$compatdata_dir"
export STEAM_COMPAT_CLIENT_INSTALL_PATH="$steam_dir"
export SteamGameId=${SteamGameId:-0}
export SteamAppId=${SteamAppId:-0}
export PROTON_LOG=1
export PROTON_LOG_DIR="$run_dir"
export DXVK_LOG_PATH="$run_dir"
export PROTON_USE_XALIA=0
export WINEDEBUG=${RIGM_WINEDEBUG:--all,+timestamp,+pid,+tid,+seh,+relay,+winusb,+wineusb}
export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}winusb=b"

printf 'Starting %s\nRun logs: %s\nLauncher log: %s\nWine trace: %s\n' \
    "$launch_exe" "$run_dir" "$log_file" "$proton_log"
cd -- "$(dirname -- "$exe")"
"$proton_dir/proton" run "$launch_exe"
}

if main "$@" 2>&1 | tee "$log_file"; then
    launch_status=0
else
    launch_status=$?
fi
printf '\nRelevant USB trace lines:\n'
for trace in "$log_file" "$proton_log"; do
    if [[ -f "$trace" ]]; then
        grep -iE 'GET_DEVICE_INFO|WinUsb_|DEVICE_SPEED|device speed|interface index|control transfer|alternate setting|alternate [0-9]+.*endpoints|unimplemented' "$trace" || true
    fi
done
exit "$launch_status"

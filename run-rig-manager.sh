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

Restarts Wine in this prefix, updates all three USB patches, and starts Rig Manager.
Original files are backed up once as *.rigm-original.
Logging includes relay, winusb, wineusb, and exceptions; Xalia is disabled.
The log defaults to ~/rigmanager-winusb-real.log (override with RIGM_LOG_FILE).
The existing SETUPAPX shim and patched connectivity.dll must already be installed.
EOF
}

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
    usage
    exit 0
fi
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
WINEPREFIX="$prefix" "$proton_dir/files/bin/wineserver" -k
WINEPREFIX="$prefix" "$proton_dir/files/bin/wineserver" -w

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

log_file=${RIGM_LOG_FILE:-"$HOME/rigmanager-winusb-real.log"}
mkdir -p -- "$(dirname -- "$log_file")"
log_file=$(realpath -m -- "$log_file")
export STEAM_COMPAT_DATA_PATH="$compatdata_dir"
export STEAM_COMPAT_CLIENT_INSTALL_PATH="$steam_dir"
export SteamGameId=${SteamGameId:-0}
export SteamAppId=${SteamAppId:-0}
# Keep Wine output on stderr so tee captures the trace in the requested log.
export PROTON_LOG=0
export PROTON_USE_XALIA=0
export WINEDEBUG=${RIGM_WINEDEBUG:--all,+timestamp,+pid,+tid,+seh,+relay,+winusb,+wineusb}
export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}winusb=b"

printf 'Starting %s\nWine trace: %s\n' "$launch_exe" "$log_file"
cd -- "$(dirname -- "$exe")"
if "$proton_dir/proton" run "$launch_exe" 2>&1 | tee "$log_file"; then
    launch_status=0
else
    launch_status=$?
fi
printf '\nRelevant USB trace lines:\n'
grep -iE 'GET_DEVICE_INFO|WinUsb_|DEVICE_SPEED|device speed|interface index|unimplemented' "$log_file" || true
exit "$launch_status"

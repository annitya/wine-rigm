#!/usr/bin/env bash
# Install or run Rig Manager with a private upstream Wine build and prefix.
set -euo pipefail

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
usage() {
    cat <<'EOF'
Usage: ./run-upstream-wine-rig-manager.sh [--installer FILE] [--prefix DIR] [--dpi NUMBER] [--dpi-awareness unaware|system|permonitor|auto] [--graphics-driver x11|wayland|auto] [--render-trace] [--install-only]

Runs the Wine build made by build-upstream-wine.sh. The default prefix is a
new private build/rigm-vanilla-prefix; no Proton launcher or compatdata is used.
RIGM_BUILD_DIR overrides the build root. RIGM_WINEDEBUG overrides logging.
--dpi sets this prefix's display DPI (96-480), as in winecfg. The setting persists.
--dpi-awareness sets Rig Manager's Wine DPI awareness override. Use auto to
remove the override. This setting persists; it does not modify the app.
--graphics-driver chooses Wine's display driver for this prefix. Use auto to
restore Wine's default order. The setting persists until changed again.
--render-trace logs paint and presentation order plus Direct2D warnings. It
only affects this run; RIGM_WINEDEBUG can still override the trace channels.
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
dpi=
dpi_awareness=
graphics_driver=
render_trace=0
while (( $# )); do
    case $1 in
        --installer) (( $# >= 2 )) || die "--installer needs a file"; installer=$2; shift 2 ;;
        --prefix) (( $# >= 2 )) || die "--prefix needs a directory"; prefix=$2; shift 2 ;;
        --dpi) (( $# >= 2 )) || die "--dpi needs a number"; dpi=$2; shift 2 ;;
        --dpi-awareness) (( $# >= 2 )) || die "--dpi-awareness needs unaware, system, permonitor, or auto"; dpi_awareness=$2; shift 2 ;;
        --graphics-driver) (( $# >= 2 )) || die "--graphics-driver needs x11, wayland, or auto"; graphics_driver=$2; shift 2 ;;
        --render-trace) render_trace=1; shift ;;
        --install-only) install_only=1; shift ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; die "Unknown argument: $1" ;;
    esac
done
if [[ -n "$graphics_driver" ]]; then
    [[ "$graphics_driver" == x11 || "$graphics_driver" == wayland || "$graphics_driver" == auto ]] ||
        die "Graphics driver must be x11, wayland, or auto"
fi
if [[ -n "$dpi_awareness" ]]; then
    [[ "$dpi_awareness" == unaware || "$dpi_awareness" == system ||
       "$dpi_awareness" == permonitor || "$dpi_awareness" == auto ]] ||
        die "DPI awareness must be unaware, system, permonitor, or auto"
fi
if [[ -n "$dpi" ]]; then
    [[ "$dpi" =~ ^[0-9]+$ ]] || die "DPI must be a number from 96 to 480"
    (( 10#$dpi >= 96 && 10#$dpi <= 480 )) || die "DPI must be from 96 to 480"
fi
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
if (( render_trace )); then
    default_winedebug='-all,+timestamp,+pid,+tid,+seh,+d2dpaint,fixme+d2d1,warn+d2d1,err+d2d1,warn+dxgi,err+dxgi,warn+wined3d,err+wined3d'
else
    default_winedebug='-all,+timestamp,+pid,+tid,+seh,+winusb,+wineusb,+mscoree,+loaddll'
fi
export WINEDEBUG=${RIGM_WINEDEBUG:-$default_winedebug}

printf 'Wine: %s\nPrefix: %s\nLogs: %s\n' "$wine_dir" "$prefix" "$run_dir"
printf 'WINEDEBUG=%s\nWINE_D3D_CONFIG=%s\nDISPLAY=%s\nWAYLAND_DISPLAY=%s\n' \
    "$WINEDEBUG" "${WINE_D3D_CONFIG:-}" "${DISPLAY:-}" "${WAYLAND_DISPLAY:-}" \
    > "$run_dir/graphics-config.txt"
"$wine" --version > "$run_dir/wine-version.txt"
wine_inf="$wine_dir/share/wine/wine.inf"
[[ -f "$wine_inf" ]] || die "Wine INF is missing: $wine_inf"
wine_inf_stamp=$(stat -c %Y -- "$wine_inf")
prefix_stamp=
if [[ -f "$prefix/.update-timestamp" ]]; then
    read -r prefix_stamp < "$prefix/.update-timestamp" || true
fi
if [[ ! -f "$prefix/system.reg" || ( "$prefix_stamp" != "$wine_inf_stamp" && "$prefix_stamp" != disable ) ]]; then
    # wineboot runs rundll32 to install wine.inf. Native .NET's mscoree can show
    # a CLR startup error in that helper, even though Rig Manager runs normally.
    # Use Wine's mscoree for prefix setup; the override does not reach the app.
    WINEDLLOVERRIDES='*mscoree=b' \
        WINEDEBUG=-all,+wineboot,+rundll32,+loaddll,+mscoree \
        "$wineboot" -u > "$run_dir/wineboot-update.log" 2>&1 ||
        die "Wine prefix update failed; inspect $run_dir/wineboot-update.log"
    "$wineserver" -w > "$run_dir/wineboot-wait.log" 2>&1 ||
        die "Wine prefix update did not finish; inspect $run_dir/wineboot-wait.log"
fi

# Native .NET's FontFamily("Arial") requires GDI+ to resolve the family.
# Proton bundles Arial; standalone Wine may have no Arial at all. Register a
# substitute in the Wine prefix so unmodified applications can use a font that
# is actually available, preferring the metric-compatible Liberation Sans.
font_key='HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
substitute_key='HKLM\Software\Microsoft\Windows NT\CurrentVersion\FontSubstitutes'
if ! WINEDEBUG=-all "$wine" reg query "$font_key" /v 'Arial (TrueType)' \
        > "$run_dir/arial-font-query.log" 2>&1 &&
   ! WINEDEBUG=-all "$wine" reg query "$substitute_key" /v Arial \
        > "$run_dir/arial-substitute-query.log" 2>&1; then
    if WINEDEBUG=-all "$wine" reg query "$font_key" /v 'Liberation Sans (TrueType)' \
            > "$run_dir/liberation-font-query.log" 2>&1; then
        arial_substitute='Liberation Sans'
    elif WINEDEBUG=-all "$wine" reg query "$font_key" /v 'Tahoma (TrueType)' \
            > "$run_dir/tahoma-font-query.log" 2>&1; then
        arial_substitute=Tahoma
    else
        die "Arial is missing and no suitable substitute is registered; inspect $run_dir"
    fi
    WINEDEBUG=-all "$wine" reg add "$substitute_key" /v Arial /t REG_SZ /d "$arial_substitute" /f \
        > "$run_dir/arial-substitute-add.log" 2>&1 ||
        die "Could not register Arial substitute; inspect $run_dir/arial-substitute-add.log"
    printf 'Registered Arial font substitute: %s\n' "$arial_substitute"
fi
if [[ -n "$dpi" ]]; then
    WINEDEBUG=-all "$wine" reg add 'HKCU\Control Panel\Desktop' /v LogPixels \
        /t REG_DWORD /d "$((10#$dpi))" /f > "$run_dir/dpi-set.log" 2>&1 ||
        die "Could not set $dpi DPI; inspect $run_dir/dpi-set.log"
    printf 'Wine prefix DPI: %s\n' "$dpi"
fi
if [[ -n "$dpi_awareness" ]]; then
    # Wine's user32 reads this Image File Execution Options value before the
    # executable manifest. 0/1/2 select unaware/system/per-monitor awareness.
    awareness_key='HKLM\Software\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\Rig Manager.exe'
    case $dpi_awareness in
        unaware) awareness_value=0 ;;
        system) awareness_value=1 ;;
        permonitor) awareness_value=2 ;;
        auto) awareness_value= ;;
    esac
    if [[ -n "$awareness_value" ]]; then
        WINEDEBUG=-all "$wine" reg add "$awareness_key" /v dpiAwareness /t REG_DWORD \
            /d "$awareness_value" /f > "$run_dir/dpi-awareness-set.log" 2>&1 ||
            die "Could not set $dpi_awareness DPI awareness; inspect $run_dir/dpi-awareness-set.log"
    elif WINEDEBUG=-all "$wine" reg query "$awareness_key" /v dpiAwareness \
            > "$run_dir/dpi-awareness-query.log" 2>&1; then
        WINEDEBUG=-all "$wine" reg delete "$awareness_key" /v dpiAwareness /f \
            > "$run_dir/dpi-awareness-set.log" 2>&1 ||
            die "Could not remove DPI awareness override; inspect $run_dir/dpi-awareness-set.log"
    fi
    printf 'Rig Manager DPI awareness: %s\n' "$dpi_awareness"
fi
if [[ -n "$graphics_driver" ]]; then
    driver_key='HKCU\Software\Wine\Drivers'
    case $graphics_driver in
        x11) driver_order='x11,wayland' ;;
        wayland) driver_order='wayland,x11' ;;
        auto) driver_order= ;;
    esac
    if [[ -n "$driver_order" ]]; then
        WINEDEBUG=-all "$wine" reg add "$driver_key" /v Graphics /t REG_SZ /d "$driver_order" /f \
            > "$run_dir/graphics-driver-set.log" 2>&1 ||
            die "Could not select the $graphics_driver graphics driver; inspect $run_dir/graphics-driver-set.log"
    elif WINEDEBUG=-all "$wine" reg query "$driver_key" /v Graphics \
            > "$run_dir/graphics-driver-query.log" 2>&1; then
        WINEDEBUG=-all "$wine" reg delete "$driver_key" /v Graphics /f \
            > "$run_dir/graphics-driver-set.log" 2>&1 ||
            die "Could not restore the default graphics driver; inspect $run_dir/graphics-driver-set.log"
    fi
    printf 'Wine graphics driver: %s\n' "$graphics_driver"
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
backtrace="$prefix/drive_c/backtrace.txt"
previous_backtrace_hash=
if [[ -f "$backtrace" ]]; then
    previous_backtrace_hash=$(sha256sum -- "$backtrace")
    previous_backtrace_hash=${previous_backtrace_hash%% *}
fi
printf 'Starting Rig Manager...\n'
# A registry query can leave wineusb.sys running with its output attached to
# that query's log. Start the app with a fresh Wine server so USB activity and
# transfer completions land in launcher.log, and old driver state is discarded.
"$wineserver" -k > "$run_dir/wineserver-start-clean.log" 2>&1 ||
    die "Could not stop the previous Wine server; inspect $run_dir/wineserver-start-clean.log"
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
if [[ -f "$backtrace" ]]; then
    current_backtrace_hash=$(sha256sum -- "$backtrace")
    if [[ ${current_backtrace_hash%% *} != "$previous_backtrace_hash" ]]; then
        cp -a -- "$backtrace" "$run_dir/backtrace.txt"
    fi
fi
printf 'Rig Manager exit status: %s\nLogs: %s\n' "$app_status" "$run_dir"
exit "$app_status"

#!/usr/bin/env bash
# Test the official .NET 4.8 offline installer in a copy of the fresh prefix.
# Winetricks' dotnet48 verb currently stops when its dotnet40 prerequisite fails.
set -euo pipefail

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

usage() {
    printf 'Usage: %s FRESH_COMPATDATA_DIR [DOTNET48_OFFLINE_EXE]\n' "$0"
    printf '       %s --with-dotnet40 FRESH_COMPATDATA_DIR [DOTNET48_OFFLINE_EXE]\n' "$0"
}
if [[ ${1:-} == --help || ${1:-} == -h ]]; then
    usage
    exit 0
fi

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
start_dir=$(pwd -P)
project_dir=$script_dir
if [[ ! -d "$project_dir/build/build-rigm-test/dist" &&
      -d "$script_dir/../build/build-rigm-test/dist" ]]; then
    project_dir=$(realpath -e -- "$script_dir/..")
fi
install_dotnet40=0
if [[ ${1:-} == --with-dotnet40 ]]; then
    install_dotnet40=1
    shift
fi
(( $# >= 1 && $# <= 2 )) || { usage >&2; exit 1; }

source_dir=$(realpath -e -- "$1")
[[ -d "$source_dir/pfx/drive_c/windows" && ! -L "$source_dir/pfx" ]] ||
    die "Expected a fresh compatdata directory with a real pfx: $source_dir"
proton_dir=$(realpath -e -- "$project_dir/build/build-rigm-test/dist")
wine="$proton_dir/files/bin/wine"
wineserver="$proton_dir/files/bin/wineserver"
winetricks="$proton_dir/protonfixes/files/bin/winetricks"
for executable in "$wine" "$wineserver" "$winetricks" "$script_dir/test-fresh-rig-manager.sh"; do
    [[ -x "$executable" ]] || die "Missing executable: $executable"
done

installer=${2:-"$HOME/.cache/winetricks/dotnet48/ndp48-x86-x64-allos-enu.exe"}
[[ -f "$installer" ]] || die "Missing cached .NET 4.8 offline installer: $installer"
installer=$(realpath -e -- "$installer")
installer_hash=$(sha256sum -- "$installer")
[[ ${installer_hash%% *} == 95889d6de3f2070c07790ad6cf2000d33d9a1bdfc6a381725ab82ab1c314fd53 ]] ||
    die "The .NET 4.8 installer differs from the Winetricks verified download"

mkdir -p -- "$project_dir/build" "$start_dir/rig-manager-logs"
clone_dir=$(mktemp -d -- "$project_dir/build/rigm-direct-dotnet48-XXXXXXXX")
run_dir=$(mktemp -d -- "$start_dir/rig-manager-logs/direct-dotnet48-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXXXX")
printf 'Source prefix: %s\nTest prefix: %s\nLogs: %s\n' "$source_dir" "$clone_dir" "$run_dir"
cp -a --reflink=auto -- "$source_dir/." "$clone_dir/"
[[ -d "$clone_dir/pfx" && ! -L "$clone_dir/pfx" ]] || die "Clone pfx is not private"

export WINEPREFIX="$clone_dir/pfx"
export WINE="$wine"
export WINESERVER="$wineserver"
export WINEARCH=win64
export STEAM_COMPAT_DATA_PATH="$clone_dir"
export WINETRICKS_LATEST_VERSION_CHECK=disabled
export PATH="$proton_dir/files/bin:$PATH"
unset WINEDLLOVERRIDES

printf 'Removing Wine Mono from the clone...\n'
if ! "$winetricks" -q remove_mono > "$run_dir/remove-mono.log" 2>&1; then
    die "remove_mono failed; inspect $run_dir/remove-mono.log"
fi
printf 'Selecting Windows 7 for the offline installer...\n'
if ! "$winetricks" -q win7 > "$run_dir/win7.log" 2>&1; then
    die "win7 setup failed; inspect $run_dir/win7.log"
fi

# Wine seeds these .NET 4 paths with links to its built-in files.  The native
# installer needs to replace them, but MSI's InstallFiles currently gets
# access denied while writing over the links (first seen at diasymreader.dll).
# Only unlink known Wine placeholders in this private test prefix.
for framework in Framework Framework64; do
    for name in diasymreader.dll fusion.dll ngen.exe; do
        placeholder="$clone_dir/pfx/drive_c/windows/Microsoft.NET/$framework/v4.0.30319/$name"
        if [[ -L "$placeholder" ]]; then
            printf '%s -> %s\n' "$placeholder" "$(readlink -- "$placeholder")" >> "$run_dir/removed-wine-placeholders.txt"
            unlink -- "$placeholder"
        fi
    done
done

if (( install_dotnet40 )); then
    # The .NET 4.0 Core MSI also replaces these Windows DLLs. In a fresh Wine
    # prefix they are links to the read-only Wine distribution, so MSI cannot
    # write through them. The MSI target list has no other system DLL link
    # collisions after remove_mono and the .NET 4 links above are handled.
    for system_dir in system32 syswow64; do
        for name in dxva2.dll evr.dll uiautomationcore.dll; do
            placeholder="$clone_dir/pfx/drive_c/windows/$system_dir/$name"
            if [[ -L "$placeholder" ]]; then
                printf '%s -> %s\n' "$placeholder" "$(readlink -- "$placeholder")" >> "$run_dir/removed-wine-placeholders.txt"
                unlink -- "$placeholder"
            fi
        done
    done
    printf 'Installing the official .NET 4.0 prerequisite in the clone...\n'
    if ! WINEDEBUG=-all,+msi "$winetricks" -q dotnet40 > "$run_dir/dotnet40-install.log" 2>&1; then
        rg -n 'err:msi:|warn:msi:cabinet_copy_file|DDSet_Error|returned status' \
            "$run_dir/dotnet40-install.log" | tail -25 >&2 || true
        die "dotnet40 failed; inspect $run_dir/dotnet40-install.log and the clone's Windows Temp directory"
    fi
    for system_dir in system32 syswow64; do
        [[ -f "$clone_dir/pfx/drive_c/windows/$system_dir/mscoree.dll" ]] ||
            die "dotnet40 returned success but did not install $system_dir/mscoree.dll"
    done
    # Winetricks' dotnet40 verb restores win10 on exit. The .NET 4.8 bootstrapper
    # treats Windows 10 as already including 4.8 and returns 0 without installing.
    printf 'Selecting Windows 7 again for the .NET 4.8 installer...\n'
    "$winetricks" -q win7 > "$run_dir/win7-after-dotnet40.log" 2>&1 ||
        die "Could not select Windows 7 after dotnet40; inspect $run_dir/win7-after-dotnet40.log"
fi

printf 'Installing .NET 4.8 directly with MSI tracing...\n'
installer_status=0
WINEDLLOVERRIDES=fusion=b WINEDEBUG=-all,+msi \
    "$wine" "$installer" /q /norestart > "$run_dir/dotnet48-install.log" 2>&1 || installer_status=$?
if (( installer_status != 0 && installer_status != 194 )); then
    printf 'Installer exited with status %s. MSI errors:\n' "$installer_status" >&2
    rg -n 'err:msi:|warn:msi:cabinet_copy_file|DDSet_Error' \
        "$run_dir/dotnet48-install.log" | tail -25 >&2 || true
    die "Inspect $run_dir/dotnet48-install.log and the clone's Windows Temp directory"
fi
if ! "$wineserver" -w > "$run_dir/wineserver-wait.log" 2>&1; then
    die "Wine did not finish the .NET installer; inspect $run_dir/wineserver-wait.log"
fi
if ! "$winetricks" -q win11 > "$run_dir/win11.log" 2>&1; then
    die "Could not restore Windows 11 mode; inspect $run_dir/win11.log"
fi

clr="$clone_dir/pfx/drive_c/windows/Microsoft.NET/Framework64/v4.0.30319/clr.dll"
mscorlib="$clone_dir/pfx/drive_c/windows/Microsoft.NET/Framework64/v4.0.30319/mscorlib.dll"
mscoree="$clone_dir/pfx/drive_c/windows/system32/mscoree.dll"
for runtime_file in "$clr" "$mscorlib"; do
    [[ -f "$runtime_file" && $(stat -c %s -- "$runtime_file") -gt 100000 ]] ||
        die "Installer exited but native .NET is incomplete at $runtime_file; inspect $run_dir/dotnet48-install.log"
done
"$wine" reg query 'HKLM\Software\Microsoft\NET Framework Setup\NDP\v4\Full' /v Release \
    > "$run_dir/dotnet-release.txt" 2>&1 ||
    die ".NET 4.8 installer returned success without setting Release; inspect its setup log in the clone's Windows Temp directory"
release_hex=$(sed -nE 's/.*Release[[:space:]]+REG_DWORD[[:space:]]+0x([0-9a-fA-F]+).*/\1/p' "$run_dir/dotnet-release.txt" | head -1)
[[ -n "$release_hex" ]] || die "Could not read the .NET Release value in $run_dir/dotnet-release.txt"
(( 16#$release_hex >= 528040 )) ||
    die ".NET Release is below 4.8 in $run_dir/dotnet-release.txt"
[[ $(sha256sum -- "$clr" | cut -d' ' -f1) == 99f04b338bbd45708e6a4dc5e1a9dd3dc6b17eaf615210a2d4a9707f4c4568fc ]] ||
    die "The CLR is not the verified .NET 4.8 build; inspect $run_dir/dotnet48-install.log"
if [[ ! -f "$mscoree" ]]; then
    die ".NET 4.8 installed, but mscoree.dll is missing; inspect the .NET 4.0 installer log in $run_dir"
fi
"$wine" reg add 'HKCU\Software\Wine\DllOverrides' /v '*mscoree' /t REG_SZ /d native /f \
    > "$run_dir/mscoree-override.log" 2>&1 ||
    die "Could not set the native mscoree override"
sha256sum -- "$clr" "$mscorlib" "$mscoree" > "$run_dir/runtime-sha256.txt"
printf 'Native CLR installed in the test clone. Launching original Rig Manager.\n'
export RIGM_WINEDEBUG=-all,+timestamp,+pid,+tid,+seh,+mscoree,+loaddll,+winusb,+wineusb
exec "$script_dir/test-fresh-rig-manager.sh" --reuse "$clone_dir"

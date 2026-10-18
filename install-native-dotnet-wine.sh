#!/usr/bin/env bash
# Diagnose Rig Manager with native .NET in a private standalone Wine prefix.
set -euo pipefail

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
usage() {
    cat <<'EOF'
Usage: ./install-native-dotnet-wine.sh [SOURCE_PREFIX] [DOTNET48_OFFLINE_EXE]

Clones a Rig Manager Wine prefix, installs official .NET 4.0 and 4.8 into
the clone, and leaves the source prefix untouched. Uses standalone Winetricks.
The output prefix can then be passed to run-upstream-wine-rig-manager.sh.
EOF
}
if [[ ${1:-} == --help || ${1:-} == -h ]]; then usage; exit 0; fi
(( $# <= 2 )) || { usage >&2; exit 1; }

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
start_dir=$(pwd -P)
default_build_root="$script_dir/build"
if [[ -d "$script_dir/../build/wine-upstream-11.0" ]]; then
    default_build_root=$(realpath -e -- "$script_dir/../build")
fi
build_root=${RIGM_BUILD_DIR:-$default_build_root}
build_root=$(realpath -e -- "$build_root") || die "Build root not found: $build_root"
wine_dir="$build_root/wine-upstream-11.0-dist"
wine="$wine_dir/bin/wine"
wineserver="$wine_dir/bin/wineserver"
[[ -x "$wine" && -x "$wineserver" ]] || die "Standalone Wine is not built at $wine_dir"
if [[ -x "$build_root/winetricks-upstream/src/winetricks" ]]; then
    winetricks="$build_root/winetricks-upstream/src/winetricks"
else
    winetricks=$(command -v winetricks) || die "Install standalone Winetricks first"
fi
source_prefix=$(realpath -e -- "${1:-$build_root/rigm-vanilla-prefix}") ||
    die "Source Wine prefix not found"
[[ -f "$source_prefix/system.reg" && ! -L "$source_prefix" ]] ||
    die "Expected a standalone Wine prefix: $source_prefix"
installer=${2:-"$build_root/winetricks-cache/dotnet48/ndp48-x86-x64-allos-enu.exe"}
installer=$(realpath -e -- "$installer") || die "Cached .NET 4.8 offline installer not found"
installer_hash=$(sha256sum -- "$installer")
[[ ${installer_hash%% *} == 95889d6de3f2070c07790ad6cf2000d33d9a1bdfc6a381725ab82ab1c314fd53 ]] ||
    die ".NET 4.8 installer hash differs from the verified download"

mkdir -p -- "$start_dir/rig-manager-logs"
clone_prefix=$(mktemp -d -- "$build_root/rigm-vanilla-dotnet-XXXXXXXX")
run_dir=$(mktemp -d -- "$start_dir/rig-manager-logs/wine-dotnet-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXXXX")
printf 'Source prefix: %s\nTest prefix: %s\nLogs: %s\n' \
    "$source_prefix" "$clone_prefix" "$run_dir"
cp -a --reflink=auto -- "$source_prefix/." "$clone_prefix/"
for user_dir in "$clone_prefix"/drive_c/users/*; do
    [[ -d "$user_dir" ]] || continue
    # Wine links these shell folders to the host home. In the clone they must
    # be private, or an installer or Rig Manager could write into the source.
    for folder in Desktop Documents Downloads Music Pictures Videos; do
        shell_folder="$user_dir/$folder"
        [[ -L "$shell_folder" ]] || continue
        resolved=$(realpath -m -- "$shell_folder")
        if [[ "$resolved" != "$clone_prefix/"* ]]; then
            printf '%s -> %s\n' "$shell_folder" "$(readlink -- "$shell_folder")" \
                >> "$run_dir/isolated-shell-folders.txt"
            unlink -- "$shell_folder"
            mkdir -- "$shell_folder"
        fi
    done
    for relative in \
        'Documents/Kemper Amps/RigManager' \
        'AppData/Local/Kemper Amps/Rig Editor' \
        'AppData/Roaming/Kemper Amps/RigManager'; do
        user_data=$(realpath -m -- "$user_dir/$relative")
        [[ "$user_data" == "$clone_prefix/"* ]] ||
            die "Cloned user data escapes the test prefix: $user_dir/$relative resolves to $user_data"
    done
done
export WINEPREFIX="$clone_prefix" WINEARCH=win64 WINE="$wine" WINESERVER="$wineserver"
export WINETRICKS_LATEST_VERSION_CHECK=disabled
export W_CACHE=${W_CACHE:-"$build_root/winetricks-cache"}
export PATH="$wine_dir/bin:$PATH"
unset STEAM_COMPAT_DATA_PATH STEAM_COMPAT_CLIENT_INSTALL_PATH PROTON_LOG PROTON_LOG_DIR PROTON_USE_XALIA WINEDLLOVERRIDES WINELOADER

"$winetricks" -q remove_mono > "$run_dir/remove-mono.log" 2>&1 ||
    die "Could not remove Wine Mono; inspect $run_dir/remove-mono.log"
"$winetricks" -q win7 > "$run_dir/win7.log" 2>&1 ||
    die "Could not select Windows 7; inspect $run_dir/win7.log"

# Wine populates these paths with links to its built-in modules. The official
# .NET MSIs cannot replace links to the Wine installation during InstallFiles.
for framework in Framework Framework64; do
    for name in diasymreader.dll fusion.dll ngen.exe; do
        placeholder="$clone_prefix/drive_c/windows/Microsoft.NET/$framework/v4.0.30319/$name"
        if [[ -L "$placeholder" ]]; then
            printf '%s -> %s\n' "$placeholder" "$(readlink -- "$placeholder")" \
                >> "$run_dir/removed-wine-placeholders.txt"
            unlink -- "$placeholder"
        fi
    done
done
for system_dir in system32 syswow64; do
    for name in dxva2.dll evr.dll uiautomationcore.dll; do
        placeholder="$clone_prefix/drive_c/windows/$system_dir/$name"
        if [[ -L "$placeholder" ]]; then
            printf '%s -> %s\n' "$placeholder" "$(readlink -- "$placeholder")" \
                >> "$run_dir/removed-wine-placeholders.txt"
            unlink -- "$placeholder"
        fi
    done
done

WINEDEBUG=-all,+msi "$winetricks" -q dotnet40 > "$run_dir/dotnet40-install.log" 2>&1 ||
    die ".NET 4.0 installation failed; inspect $run_dir/dotnet40-install.log"
for system_dir in system32 syswow64; do
    [[ -f "$clone_prefix/drive_c/windows/$system_dir/mscoree.dll" ]] ||
        die ".NET 4.0 did not install $system_dir/mscoree.dll"
done
"$winetricks" -q win7 > "$run_dir/win7-after-dotnet40.log" 2>&1 ||
    die "Could not select Windows 7 after .NET 4.0"

installer_status=0
WINEDLLOVERRIDES=fusion=b WINEDEBUG=-all,+msi \
    "$wine" "$installer" /q /norestart > "$run_dir/dotnet48-install.log" 2>&1 ||
    installer_status=$?
(( installer_status == 0 || installer_status == 194 )) ||
    die ".NET 4.8 installer exited with $installer_status; inspect $run_dir/dotnet48-install.log"
"$wineserver" -w > "$run_dir/wineserver-wait.log" 2>&1 ||
    die "Wine did not finish the .NET installer"

# Removing Wine Mono leaves its machine.config in place. The native installer
# installs machine.config.default but preserves an existing machine.config;
# native System.Configuration rejects Mono's configProtectedData declaration.
# Restore the native installer copy only when the retained file is Mono's.
for framework in Framework Framework64; do
    config_dir="$clone_prefix/drive_c/windows/Microsoft.NET/$framework/v4.0.30319/Config"
    if [[ -f "$config_dir/machine.config" ]] &&
       grep -Fq '<section name="configProtectedData"' "$config_dir/machine.config"; then
        [[ -f "$config_dir/machine.config.default" ]] ||
            die "Native $framework machine.config.default is missing"
        sha256sum -- "$config_dir/machine.config" >> "$run_dir/retained-mono-config-hashes.txt"
        cp -a --remove-destination -- "$config_dir/machine.config.default" "$config_dir/machine.config"
        printf 'Replaced retained Wine Mono %s machine.config with native .NET copy\n' "$framework"
    fi
done
"$winetricks" -q win11 > "$run_dir/win11.log" 2>&1 ||
    die "Could not restore Windows 11 mode"

clr="$clone_prefix/drive_c/windows/Microsoft.NET/Framework64/v4.0.30319/clr.dll"
[[ -f "$clr" ]] || die "Native CLR is missing after installation"
[[ $(sha256sum -- "$clr" | cut -d' ' -f1) == 99f04b338bbd45708e6a4dc5e1a9dd3dc6b17eaf615210a2d4a9707f4c4568fc ]] ||
    die "The installed CLR is not the verified .NET 4.8 build"
"$wine" reg query 'HKLM\Software\Microsoft\NET Framework Setup\NDP\v4\Full' /v Release \
    > "$run_dir/dotnet-release.txt" 2>&1 || die ".NET 4.8 Release value is missing"
release_hex=$(sed -nE 's/.*Release[[:space:]]+REG_DWORD[[:space:]]+0x([0-9a-fA-F]+).*/\1/p' "$run_dir/dotnet-release.txt" | head -1)
[[ -n "$release_hex" ]] || die "Could not read the .NET Release value"
(( 16#$release_hex >= 528040 )) || die "Installed .NET release is below 4.8"
"$wine" reg add 'HKCU\Software\Wine\DllOverrides' /v '*mscoree' /t REG_SZ /d native /f \
    > "$run_dir/mscoree-override.log" 2>&1 || die "Could not set native mscoree override"

printf 'Native .NET 4.8 is ready in %s\n' "$clone_prefix"
printf 'Run: %q --prefix %q\n' "$script_dir/run-upstream-wine-rig-manager.sh" "$clone_prefix"

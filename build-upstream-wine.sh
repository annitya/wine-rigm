#!/usr/bin/env bash
# Build upstream Wine 11.0 with this repository's patches, without Proton.
set -euo pipefail

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
    cat <<'EOF'
Usage: ./build-upstream-wine.sh

Builds a private upstream Wine 11.0 with the patches in patches/.
RIGM_BUILD_DIR overrides the default build root beside this repository.
The build must have X11 or Wayland, FreeType, libusb, and 64/32-bit MinGW
development files available. Nothing is installed into /usr.
EOF
    exit 0
fi
(( $# == 0 )) || die "Unknown argument: $*"

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
default_build_root="$script_dir/build"
if [[ -d "$script_dir/../build/wine-upstream-11.0" ]]; then
    default_build_root=$(realpath -e -- "$script_dir/../build")
fi
build_root=${RIGM_BUILD_DIR:-$default_build_root}
mkdir -p -- "$build_root"
build_root=$(realpath -e -- "$build_root")
source_dir="$build_root/wine-upstream-11.0"
object_dir="$build_root/wine-upstream-11.0-obj"
install_dir="$build_root/wine-upstream-11.0-dist"

for program in git make pkg-config x86_64-w64-mingw32-gcc i686-w64-mingw32-gcc; do
    command -v "$program" >/dev/null || die "Missing build tool: $program"
done
pkg-config --exists libusb-1.0 || die "Missing libusb-1.0 development files"
pkg-config --exists freetype2 || die "Missing FreeType development files"
if ! pkg-config --exists x11 && ! pkg-config --exists wayland-client; then
    die "Missing X11 and Wayland development files; a GUI Wine build needs at least one"
fi

if [[ ! -d "$source_dir/.git" ]]; then
    [[ ! -e "$source_dir" ]] || die "Source path exists but is not a Git checkout: $source_dir"
    git clone --depth 1 --branch wine-11.0 \
        https://github.com/wine-mirror/wine.git "$source_dir"
fi
[[ $(head -1 "$source_dir/VERSION") == 'Wine version 11.0' ]] ||
    die "Expected upstream Wine 11.0 source at $source_dir"
[[ -z $(git -C "$source_dir" status --porcelain) ]] ||
    die "Wine source has local changes: $source_dir"

last_subject=$(git -C "$source_dir" log -1 --format=%s)
if [[ "$last_subject" != 'd2d1: Apply DPI scaling after clip transform' ]]; then
    printf 'Applying Rig Manager patches to upstream Wine...\n'
    GIT_COMMITTER_NAME='Rig Manager build' \
    GIT_COMMITTER_EMAIL='rigm-build@localhost' \
        git -C "$source_dir" am "$script_dir"/patches/*.patch
fi

mkdir -p -- "$object_dir"
if [[ ! -f "$object_dir/Makefile" ]]; then
    printf 'Configuring upstream Wine in %s...\n' "$object_dir"
    (cd -- "$object_dir" && "$source_dir/configure" \
        --enable-archs=x86_64,i386 --prefix="$install_dir")
fi

jobs=${RIGM_BUILD_JOBS:-8}
[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || die "RIGM_BUILD_JOBS must be a positive integer"
make -C "$object_dir" -j"$jobs"
make -C "$object_dir" install
"$install_dir/bin/wine" --version
printf 'Standalone Wine installed at %s\n' "$install_dir"

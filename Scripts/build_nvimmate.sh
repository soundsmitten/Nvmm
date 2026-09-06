#!/bin/bash
# Build Nvmm with a NvimMate display name and bundle filename.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIGURATION="${1:-Release}"
case "$CONFIGURATION" in
    Debug|Release) ;;
    *) echo "usage: $0 [Debug|Release]" >&2; exit 1 ;;
esac
if [ "$#" -gt 1 ]; then
    echo "usage: $0 [Debug|Release]" >&2
    exit 1
fi

cd "$REPO_DIR"
if [ ! -x build/nvim/bin/nvim ]; then
    echo "Missing bundled Neovim. Run Scripts/download_nvim.sh v0.12.5 first." >&2
    exit 1
fi

OUTPUT_DIR="$REPO_DIR/build/nvimmate/$CONFIGURATION"
# Keep PRODUCT_NAME intact: it also affects the dependent CLI target and
# Swift module name. Set the visible name before Xcode signs the app instead.
xcodebuild -project Nvmm.xcodeproj -scheme Nvmm \
    -configuration "$CONFIGURATION" \
    -derivedDataPath "$REPO_DIR/build/nvimmate/DerivedData" \
    CONFIGURATION_BUILD_DIR="$OUTPUT_DIR" \
    INFOPLIST_KEY_CFBundleDisplayName=NvimMate \
    INFOPLIST_KEY_CFBundleName=NvimMate \
    build

# Renaming the enclosing directory preserves the bundle's code signature.
test -d "$OUTPUT_DIR/Nvmm.app"
rm -rf "$OUTPUT_DIR/NvimMate.app"
mv "$OUTPUT_DIR/Nvmm.app" "$OUTPUT_DIR/NvimMate.app"
printf '\nBuilt %s\n' "$OUTPUT_DIR/NvimMate.app"

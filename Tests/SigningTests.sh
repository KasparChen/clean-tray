#!/bin/bash
# Run against two independently built versions, before replacing the installation.
set -euo pipefail
for app in "$1" "$2"; do
    codesign --verify --deep --strict "$app"
    req=$(codesign -dr - "$app" 2>&1 | sed -n 's/^designated => //p')
    if [[ -z "$req" || "$req" == *cdhash* ]]; then
        echo "Build-specific signing requirement: $app" >&2
        exit 1
    fi
    codesign --verify -R="$req" "$1"
    codesign --verify -R="$req" "$2"
done
echo 'Both builds satisfy each other’s signing requirements.'

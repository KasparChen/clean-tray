#!/bin/bash
# Local Release builds must keep a stable signing identity across upgrades
# so macOS retains Accessibility and Screen Recording privacy grants.
set -euo pipefail
cd "$(dirname "$0")/.."
derived="${DERIVED_DATA:-$PWD/DerivedData}"
product="$derived/Build/Products/Release/Clean Tray.app"
identity="${SIGNING_IDENTITY:-}"

if [[ "$identity" == "-" ]]; then
    echo "Ad hoc builds cannot keep macOS privacy grants across rebuilds." >&2
    echo "Provide a valid local Apple Development signing identity instead." >&2
    exit 1
fi

if [[ -z "$identity" ]]; then
    matches=$(security find-identity -v -p codesigning | grep '"Apple Development:' || true)
    count=$(printf '%s\n' "$matches" | grep -c 'Apple Development:' || true)
    if [[ "$count" -eq 0 ]]; then
        echo "No valid 'Apple Development' signing identity found in keychain." >&2
        echo "Run 'security find-identity -v -p codesigning' and set SIGNING_IDENTITY and DEVELOPMENT_TEAM." >&2
        exit 1
    elif [[ "$count" -gt 1 ]]; then
        echo "Multiple valid 'Apple Development' identities found:" >&2
        printf '%s\n' "$matches" >&2
        echo "Set SIGNING_IDENTITY=<SHA-1 or full name> (and optionally DEVELOPMENT_TEAM) to select one." >&2
        exit 1
    fi
    identity=$(printf '%s\n' "$matches" | awk '{print $2}')
fi

team="${DEVELOPMENT_TEAM:-}"
if [[ -z "$team" ]]; then
    # Resolve certificate subject from either SHA-1 hash or common name
    if [[ "$identity" =~ ^[0-9A-Fa-f]{40}$ ]]; then
        cert_pem=$(security find-certificate -a -Z -p | awk -v hash="$(printf '%s' "$identity" | tr '[:lower:]' '[:upper:]')" '
            /^SHA-1 hash:/ { matched = (toupper($3) == hash) }
            matched && /^-----BEGIN CERTIFICATE-----/ { printing = 1 }
            printing { print }
            printing && /^-----END CERTIFICATE-----/ { exit }
        ')
    else
        cert_pem=$(security find-certificate -c "$identity" -p || true)
    fi
    team=$(printf '%s\n' "$cert_pem" | openssl x509 -noout -subject -nameopt sep_multiline 2>/dev/null | awk -F= '/^ +OU=/{print $2; exit}' || true)
fi
: "${team:?Set DEVELOPMENT_TEAM and SIGNING_IDENTITY for a local Apple signing certificate}"

spm_flags=(-skipPackageUpdates)
if [[ -d "$derived/SourcePackages/checkouts" ]]; then
    spm_flags=(-disableAutomaticPackageResolution -skipPackageUpdates)
fi

xcodebuild -scheme 'Clean Tray' -configuration Release -derivedDataPath "$derived" \
    "${spm_flags[@]}" \
    DEVELOPMENT_TEAM="$team" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$identity" OTHER_CODE_SIGN_FLAGS=--timestamp=none build

codesign --verify --deep --strict "$product"
requirement() { codesign -dr - "$1" 2>&1 | sed -n 's/^designated => //p'; }
req=$(requirement "$product")
if [[ -z "$req" || "$req" == *cdhash* ]]; then
    echo "No stable designated requirement. Do not install this build." >&2
    exit 1
fi
installed="/Applications/Clean Tray.app"
if [[ -d "$installed" ]] && ! codesign --verify -R="$(requirement "$installed")" "$product" 2>/dev/null; then
    echo "The installed identity differs. Existing privacy grants may not carry over." >&2
fi
printf 'Verified %s\n' "$product"

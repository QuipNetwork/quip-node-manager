#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# macOS universal build, Developer ID signing, notarization, and cleanup.
# CI_COMMIT_TAG is set only for a tag build. APPLE_API_KEY_CONTENT is the
# .p8 file body. The script turns it into the path APPLE_API_KEY_FILE.

set -euo pipefail

export CI_PROJECT_DIR="${GITHUB_WORKSPACE}"
export CARGO_HOME="${CARGO_HOME:-${GITHUB_WORKSPACE}/.cargo-cache}"
export PATH="${HOME}/.homebrew/opt/rustup/bin:${HOME}/.homebrew/bin:/opt/homebrew/opt/rustup/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${HOME}/.bun/bin:${CARGO_HOME}/bin:${PATH}"

CERT_DIR=""
CERT_DIR_CA=""
CODESIGN_WRAPPER=""

cleanup() {
    ./scripts/macos-keychain-search-list.sh restore "${CI_PROJECT_DIR}/.keychain-search-list" || true
    security delete-keychain "${HOME}/Library/Keychains/quip-ci.keychain-db" 2>/dev/null || true
    rm -rf "$CERT_DIR" "$CERT_DIR_CA" "$CODESIGN_WRAPPER"
}
trap cleanup EXIT

keep=""
dropped=0
for kc in $(security list-keychains -d user | tr -d '" '); do
    if [ -f "$kc" ]; then
        keep="${keep} ${kc}"
    else
        echo "dropping dangling keychain reference: ${kc}"
        dropped=1
    fi
done
# Each surviving path must be its own argument.
# shellcheck disable=SC2086
[ "$dropped" -eq 0 ] || security list-keychains -d user -s $keep

if ! command -v rustup >/dev/null 2>&1; then
    echo "rustup not found on this runner, installing the stable toolchain"
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs |
        sh -s -- -y --profile minimal --default-toolchain stable --no-modify-path
fi
rustup default stable 2>/dev/null || true
rustup target add x86_64-apple-darwin
curl -fsSL https://bun.sh/install | bash || true
export PATH="${HOME}/.bun/bin:${PATH}"
bun install

rm -rf src-tauri/target/universal-apple-darwin/release/bundle

if [ -n "${CI_COMMIT_TAG:-}" ]; then
    umask 077
    key_path="${RUNNER_TEMP}/AuthKey.p8"
    printf '%s\n' "$APPLE_API_KEY_CONTENT" > "$key_path"
    export APPLE_API_KEY_FILE="$key_path"
    export APPLE_API_KEY_PATH="$APPLE_API_KEY_FILE"

    KEYCHAIN="${HOME}/Library/Keychains/quip-ci.keychain-db"
    KEYCHAIN_PW=$(openssl rand -base64 24)
    CERT_DIR=$(mktemp -d -t quip-cert)
    CERT_DIR_CA=$(mktemp -d -t quip-ca)
    CODESIGN_WRAPPER=$(mktemp -d -t quip-codesign)
    CERT_P12="${CERT_DIR}/cert.p12"

    security delete-keychain "$KEYCHAIN" 2>/dev/null || true
    security create-keychain -p "$KEYCHAIN_PW" "$KEYCHAIN"
    security set-keychain-settings -lut 21600 "$KEYCHAIN"
    security unlock-keychain -p "$KEYCHAIN_PW" "$KEYCHAIN"

    printf '%s' "$APPLE_CERTIFICATE" | openssl base64 -d -A > "$CERT_P12"
    if [ "$(head -c 1 "$CERT_P12" | od -An -tx1 | tr -d '[:space:]')" != "30" ]; then
        echo "APPLE_CERTIFICATE did not decode to DER ($(wc -c < "$CERT_P12") bytes)" >&2
        echo "it must hold the base64 of the .p12 export" >&2
        exit 1
    fi
    security import "$CERT_P12" -f pkcs12 -k "$KEYCHAIN" \
        -P "$APPLE_CERTIFICATE_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security
    rm -rf "$CERT_DIR"
    CERT_DIR=""

    for ca in DeveloperIDG2CA DeveloperIDCA; do
        if curl -fsS --max-time 30 -o "${CERT_DIR_CA}/${ca}.cer" \
            "https://www.apple.com/certificateauthority/${ca}.cer"; then
            security add-certificates -k "$KEYCHAIN" "${CERT_DIR_CA}/${ca}.cer" 2>/dev/null \
                || security import "${CERT_DIR_CA}/${ca}.cer" -k "$KEYCHAIN" 2>/dev/null \
                || echo "note: ${ca} was not added" >&2
        else
            echo "note: ${ca} could not be downloaded" >&2
        fi
    done
    security set-key-partition-list -S apple-tool:,apple:,codesign: \
        -s -k "$KEYCHAIN_PW" "$KEYCHAIN" >/dev/null

    printf '#!/bin/sh\nexec /usr/bin/codesign --keychain "%s" "$@"\n' "$KEYCHAIN" \
        > "${CODESIGN_WRAPPER}/codesign"
    chmod +x "${CODESIGN_WRAPPER}/codesign"

    security find-identity -p codesigning "$KEYCHAIN" > /tmp/quip-identities
    if ! grep -F -q -- "$APPLE_SIGNING_IDENTITY" /tmp/quip-identities; then
        echo "the signing identity is not in this runner's keychain" >&2
        echo "wanted: ${APPLE_SIGNING_IDENTITY}" >&2
        cat /tmp/quip-identities >&2
        echo "certificates present but no identity means the .p12 carried no private key." >&2
        exit 1
    fi
    ./scripts/macos-keychain-search-list.sh push "$KEYCHAIN" "${CI_PROJECT_DIR}/.keychain-search-list"

    security find-identity -v -p codesigning "$KEYCHAIN" > /tmp/quip-trusted
    if ! grep -F -q -- "$APPLE_SIGNING_IDENTITY" /tmp/quip-trusted; then
        echo "the signing identity fails trust evaluation, so codesign cannot use it" >&2
        security find-certificate -c "Developer ID Application" -p "$KEYCHAIN" \
            > "${CERT_DIR_CA}/leaf.pem" 2>/dev/null || true
        security verify-cert -c "${CERT_DIR_CA}/leaf.pem" -p codeSign >&2 || true
        openssl x509 -in "${CERT_DIR_CA}/leaf.pem" -noout -dates -issuer >&2 || true
        security list-keychains >&2 || true
        exit 1
    fi
    unset APPLE_CERTIFICATE APPLE_CERTIFICATE_PASSWORD
    export PATH="${CODESIGN_WRAPPER}:${PATH}"
else
    unset APPLE_CERTIFICATE APPLE_CERTIFICATE_PASSWORD APPLE_SIGNING_IDENTITY || true
    unset APPLE_API_KEY APPLE_API_ISSUER APPLE_API_KEY_PATH || true
fi

bun run tauri build --target universal-apple-darwin
./scripts/macos-keychain-search-list.sh restore "${CI_PROJECT_DIR}/.keychain-search-list" || true

mkdir -p dist
cp src-tauri/target/universal-apple-darwin/release/bundle/dmg/*.dmg dist/quip-node-manager-macos-universal.dmg

if [ -n "${CI_COMMIT_TAG:-}" ]; then
    APP=$(find src-tauri/target/universal-apple-darwin/release/bundle/macos \
        -maxdepth 1 -name '*.app' -print -quit)
    if [ -z "$APP" ]; then
        echo "no .app bundle found after the build" >&2
        exit 1
    fi
    ./scripts/notarize-dmg.sh dist/quip-node-manager-macos-universal.dmg
    ./scripts/verify-macos-signing.sh "$APP" dist/quip-node-manager-macos-universal.dmg
fi

#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Sign the Linux RPMs and write SHA256SUMS plus a detached signature.
# RELEASE_GPG_PRIVATE_KEY is the armored key. RELEASE_GPG_PASSPHRASE is the
# passphrase string. Both are written to files this script removes on exit.

set -euo pipefail

if [ -z "${RELEASE_GPG_PRIVATE_KEY:-}" ]; then
    echo "RELEASE_GPG_PRIVATE_KEY is not set." >&2
    exit 1
fi

key_file=$(mktemp)
pass_file=$(mktemp)
cleanup() {
    rm -f "$key_file" "$pass_file"
    rm -rf "${GNUPGHOME:-}"
}
trap cleanup EXIT

printf '%s\n' "$RELEASE_GPG_PRIVATE_KEY" > "$key_file"
printf '%s' "$RELEASE_GPG_PASSPHRASE" > "$pass_file"

export GNUPGHOME="${GITHUB_WORKSPACE}/.gnupg"
mkdir -p "$GNUPGHOME"
chmod 700 "$GNUPGHOME"
gpg --batch --quiet --import "$key_file"

key_id=$(gpg --batch --list-secret-keys --with-colons | awk -F: '/^fpr/ {print $10; exit}')
echo "signing as ${key_id}"

rpmsign --define "__gpg $(command -v gpg)" \
    --define "_gpg_name ${key_id}" \
    --define "_gpg_sign_cmd_extra_args --batch --pinentry-mode loopback --passphrase-file ${pass_file}" \
    --addsign dist/quip-node-manager-linux-x86_64.rpm \
    dist/quip-node-manager-linux-arm64.rpm

gpg --batch --armor --export "$key_id" > "${GITHUB_WORKSPACE}/release-signing-key.asc"
rpm --import "${GITHUB_WORKSPACE}/release-signing-key.asc"

for rpm in dist/quip-node-manager-linux-x86_64.rpm dist/quip-node-manager-linux-arm64.rpm; do
    report=$(rpm --checksig "$rpm")
    echo "$report"
    case "$report" in
        *"digests signatures OK"*) ;;
        *)
            echo "${rpm} is not signed by ${key_id}" >&2
            exit 1
            ;;
    esac
done

(
    cd dist
    sha256sum quip-node-manager-* > SHA256SUMS
)
cat dist/SHA256SUMS
gpg --batch --pinentry-mode loopback --passphrase-file "$pass_file" \
    --armor --detach-sign --output dist/SHA256SUMS.asc dist/SHA256SUMS
gpg --batch --verify dist/SHA256SUMS.asc dist/SHA256SUMS

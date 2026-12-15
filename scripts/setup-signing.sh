#!/usr/bin/env bash
# Run locally after merging the private signing workflow.
set +x
set -euo pipefail
umask 077
repo=Mihir-Null/emacs-termux-builder
dir="$HOME/.local/share/emacs-termux"
key="$dir/paired.p12"
pass="$dir/password"
export GH_HOST=github.com
for tool in gh openssl keytool base64; do
  command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 1; }
done
gh auth status --hostname github.com >/dev/null 2>&1 || {
  echo "Run gh auth login --hostname github.com first." >&2
  exit 1
}
# Refuse to run the old public-key workflow.
workflow=$(gh api "repos/$repo/contents/.github/workflows/build.yml?ref=main" \
  -H 'Accept: application/vnd.github.raw+json')
[[ $workflow == *'secrets.APK_KEYSTORE_BASE64'* && $workflow == *'secrets.APK_KEYSTORE_PASSWORD'* ]] || {
  echo "Merge the private signing workflow into main first." >&2
  exit 1
}
names=$(gh api --paginate "repos/$repo/actions/secrets" --jq '.secrets[].name')
if grep -qx APK_KEYSTORE_BASE64 <<< "$names"; then
  grep -qx APK_KEYSTORE_PASSWORD <<< "$names" || {
    echo "Existing signing key has no password secret. Restore its original password." >&2
    exit 1
  }
  echo "Existing repository signing secrets left unchanged."
else
  if grep -qx APK_KEYSTORE_PASSWORD <<< "$names"; then
    echo "Only the password secret exists. Check the original key before retrying." >&2
    exit 1
  fi
  if [[ ! -e $dir ]]; then
    mkdir -p "$(dirname "$dir")"
    mkdir -m 700 "$dir"
    openssl rand -hex 32 > "$pass"
    keytool -genkeypair -storetype PKCS12 -keystore "$key" -alias paired \
      -storepass:file "$pass" -keyalg RSA -keysize 4096 -validity 10000 \
      -dname "CN=Emacs Termux" -noprompt
  fi
  # Reuse a local backup after an interrupted setup. Never regenerate it.
  keytool -list -keystore "$key" -storepass:file "$pass" -alias paired >/dev/null
  echo "Back up $dir securely, including the password file."
  gh secret set APK_KEYSTORE_PASSWORD -R "$repo" < "$pass"
  base64 < "$key" | tr -d '\n' | gh secret set APK_KEYSTORE_BASE64 -R "$repo"
fi
gh workflow run build.yml -R "$repo" --ref main -f publish=false
echo "Test build requested. See https://github.com/$repo/actions/workflows/build.yml"

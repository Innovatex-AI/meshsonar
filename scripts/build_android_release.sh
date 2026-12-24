#!/bin/bash
# Builds the Play upload bundle (.aab), signed with the upload key.
# Needs: android/key.properties (storeFile, keyAlias; git-ignored) and the key password in the macOS Keychain under the
# service name "meshsonar-upload-key". The password is never written to a file. See docs/DEVELOPMENT.md "Android release".
set -euo pipefail
cd "$(dirname "$0")/.."
# The .aab exists only to go to Play: same upload gate as iOS (docs/DEVELOPMENT.md "Upload gate"). Side-load builds use flutter build apk.
scripts/upload_gate.sh android || exit 1
[ -f android/key.properties ] || { echo "android/key.properties is missing (see docs/DEVELOPMENT.md)"; exit 1; }
MESHSONAR_UPLOAD_KEY_PASSWORD="$(security find-generic-password -s meshsonar-upload-key -w)" || {
  echo "No Keychain item 'meshsonar-upload-key' (see docs/DEVELOPMENT.md)"; exit 1; }
export MESHSONAR_UPLOAD_KEY_PASSWORD
flutter build appbundle --release "$@"
AAB=build/app/outputs/bundle/release/app-release.aab
# Refuse a bundle signed with the debug key: Play rejects it.
if keytool -printcert -jarfile "$AAB" | grep -q "CN=Android Debug"; then echo "ERROR: $AAB is signed with the DEBUG key"; exit 1; fi
keytool -printcert -jarfile "$AAB" | grep -E "Owner|SHA256" | head -2
echo "OK: $AAB"

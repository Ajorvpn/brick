#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Brick VPN - Automated Release Bundle Staging & Verification Script (P10-T6)
#
# Verifies all 5 release artifacts, SHA256SUMS.txt integrity, 4096-bit RSA
# v2/v3 signatures, certificate fingerprint matching, and compiled manifest
# metadata before publication to GitHub Releases.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

# Ensure Android SDK tools (apksigner, apkanalyzer) are discovered
if [ -n "${ANDROID_HOME:-}" ]; then
  export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/build-tools/36.0.0:$PATH"
elif [ -d "/home/bellard/Android/Sdk" ]; then
  export ANDROID_HOME="/home/bellard/Android/Sdk"
  export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/build-tools/36.0.0:$PATH"
fi

APK_DIR="apps/mobile/build/app/outputs/flutter-apk"
AAB_DIR="apps/mobile/build/app/outputs/bundle/release"
PUBSPEC_FILE="apps/mobile/pubspec.yaml"
EXPECTED_CERT_FINGERPRINT="563daf7196c565ad432bf5800e2a9eaae0a10918b0489e7965e63d973827303b"

if [ ! -f "$PUBSPEC_FILE" ]; then
  echo "ERROR: Missing app pubspec: $PUBSPEC_FILE" >&2
  exit 1
fi

# Single source of truth for the release version: apps/mobile/pubspec.yaml
# (version: X.Y.Z+B). Flutter maps build B to split-ABI versionCodes
# 1000+B (armeabi-v7a), 2000+B (arm64-v8a), 4000+B (x86_64); universal is B.
PUBSPEC_VERSION_LINE="$(grep -E '^version:[[:space:]]*[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+[[:space:]]*$' "$PUBSPEC_FILE" | head -n 1 || true)"
if [ -z "$PUBSPEC_VERSION_LINE" ]; then
  echo "ERROR: $PUBSPEC_FILE must declare 'version: X.Y.Z+B'." >&2
  exit 1
fi
PUBSPEC_VERSION="$(printf '%s\n' "$PUBSPEC_VERSION_LINE" | sed -E 's/^version:[[:space:]]*//; s/[[:space:]]*$//')"
EXPECTED_VERSION_NAME="${PUBSPEC_VERSION%%+*}"
BUILD_NUMBER="${PUBSPEC_VERSION#*+}"
BUILD_NUMBER_DEC=$((10#$BUILD_NUMBER))
if [ "$BUILD_NUMBER_DEC" -le 0 ]; then
  echo "ERROR: $PUBSPEC_FILE build number must be positive (got $BUILD_NUMBER)." >&2
  exit 1
fi
EXPECTED_VERSION_CODE=$((2000 + BUILD_NUMBER_DEC))
EXPECTED_TAG="v${EXPECTED_VERSION_NAME}"

# Optional release notes: root RELEASE_NOTES.md first, then a per-tag note.
RELEASE_NOTES=""
if [ -f "RELEASE_NOTES.md" ]; then
  RELEASE_NOTES="RELEASE_NOTES.md"
elif [ -f "docs/release/github-release-${EXPECTED_TAG}.md" ]; then
  RELEASE_NOTES="docs/release/github-release-${EXPECTED_TAG}.md"
fi

echo "=== BRICK VPN RELEASE BUNDLE STAGING & VERIFICATION ==="

# Step 1: Verify presence and non-emptiness of all 5 release artifacts and docs
REQUIRED_ARTIFACTS=(
  "$APK_DIR/app-arm64-v8a-release.apk"
  "$APK_DIR/app-armeabi-v7a-release.apk"
  "$APK_DIR/app-x86_64-release.apk"
  "$APK_DIR/app-release.apk"
  "$APK_DIR/app-release.aab"
  "$APK_DIR/SHA256SUMS.txt"
)
if [ -n "$RELEASE_NOTES" ]; then
  REQUIRED_ARTIFACTS+=("$RELEASE_NOTES")
fi

echo "[1/5] Verifying release artifact presence and sizes..."
for artifact in "${REQUIRED_ARTIFACTS[@]}"; do
  if [ ! -f "$artifact" ]; then
    echo "ERROR: Missing required artifact: $artifact" >&2
    exit 1
  fi
  size=$(stat -c%s "$artifact")
  if [ "$size" -le 0 ]; then
    echo "ERROR: Artifact is empty (0 bytes): $artifact" >&2
    exit 1
  fi
  printf "  [OK] %-60s (%'d bytes)\n" "$artifact" "$size"
done

# Step 2: Verify SHA256 checksums
echo "[2/5] Verifying SHA256SUMS.txt checksum integrity..."
(
  cd "$APK_DIR"
  sha256sum -c SHA256SUMS.txt
)

# Step 3: Verify APK and AAB signatures and certificate fingerprints
echo "[3/5] Verifying APK v2/v3 signatures and production certificate fingerprints..."
APKS=(
  "$APK_DIR/app-arm64-v8a-release.apk"
  "$APK_DIR/app-armeabi-v7a-release.apk"
  "$APK_DIR/app-x86_64-release.apk"
  "$APK_DIR/app-release.apk"
)

for apk in "${APKS[@]}"; do
  echo "  Verifying $apk..."
  cert_out=$(apksigner verify --print-certs -v "$apk")
  if ! echo "$cert_out" | grep -qi "Verified using v2 scheme (APK Signature Scheme v2): true"; then
    echo "ERROR: $apk was not signed with APK Signature Scheme v2!" >&2
    exit 1
  fi
  if ! echo "$cert_out" | grep -qi "Verified using v3 scheme (APK Signature Scheme v3): true"; then
    echo "ERROR: $apk was not signed with APK Signature Scheme v3!" >&2
    exit 1
  fi
  actual_fingerprint=$(echo "$cert_out" | grep -i "Signer #1 certificate SHA-256 digest:" | awk '{print $NF}' | tr -d ':' | tr '[:upper:]' '[:lower:]')
  if [ "$actual_fingerprint" != "$EXPECTED_CERT_FINGERPRINT" ]; then
    echo "ERROR: Signature certificate mismatch on $apk!" >&2
    echo "  Expected: $EXPECTED_CERT_FINGERPRINT" >&2
    echo "  Actual:   $actual_fingerprint" >&2
    exit 1
  fi
  echo "    -> Verified v2/v3 signing and certificate SHA-256: $actual_fingerprint"
done

echo "  Verifying AAB JAR signature on $APK_DIR/app-release.aab..."
aab_cert_out=$(keytool -printcert -jarfile "$APK_DIR/app-release.aab")
aab_fingerprint=$(echo "$aab_cert_out" | grep -i "SHA256:" | head -n 1 | awk '{print $2}' | tr -d ':' | tr '[:upper:]' '[:lower:]')
if [ "$aab_fingerprint" != "$EXPECTED_CERT_FINGERPRINT" ]; then
  echo "ERROR: AAB signature certificate mismatch!" >&2
  echo "  Expected: $EXPECTED_CERT_FINGERPRINT" >&2
  echo "  Actual:   $aab_fingerprint" >&2
  exit 1
fi
echo "    -> Verified AAB certificate SHA-256: $aab_fingerprint"

# Step 4: Verify compiled binary AndroidManifest.xml metadata
echo "[4/5] Verifying compiled binary AndroidManifest.xml metadata in app-arm64-v8a-release.apk..."
manifest_out=$(apkanalyzer manifest print "$APK_DIR/app-arm64-v8a-release.apk")

if ! echo "$manifest_out" | grep -q 'android:label="Brick VPN"'; then
  echo "ERROR: Compiled manifest does not contain android:label=\"Brick VPN\"!" >&2
  echo "$manifest_out" | grep 'android:label' >&2 || true
  exit 1
fi

if echo "$manifest_out" | grep -q 'android:label="mobile"'; then
  echo "ERROR: Compiled manifest still contains legacy android:label=\"mobile\"!" >&2
  exit 1
fi

if ! echo "$manifest_out" | grep -qF "android:versionName=\"${EXPECTED_VERSION_NAME}\""; then
  echo "ERROR: Compiled manifest does not contain android:versionName=\"${EXPECTED_VERSION_NAME}\"!" >&2
  exit 1
fi

if ! echo "$manifest_out" | grep -qF "android:versionCode=\"${EXPECTED_VERSION_CODE}\""; then
  echo "ERROR: Compiled manifest does not contain android:versionCode=\"${EXPECTED_VERSION_CODE}\"!" >&2
  exit 1
fi
echo "    -> Verified android:label=\"Brick VPN\", versionName=\"${EXPECTED_VERSION_NAME}\", versionCode=\"${EXPECTED_VERSION_CODE}\""

# Step 5: Print commands for human release manager
echo "[5/5] Release bundle successfully verified! Ready for publication."
echo ""
echo "================================================================================"
echo "HUMAN ACTION: Publish Brick VPN ${EXPECTED_TAG} (versionName ${EXPECTED_VERSION_NAME}, versionCode ${EXPECTED_VERSION_CODE}):"
echo "--------------------------------------------------------------------------------"
echo "git tag -a ${EXPECTED_TAG} -m \"Release ${EXPECTED_TAG}\""
echo "git push origin ${EXPECTED_TAG}"
echo ""
echo "Pushing the tag triggers .github/workflows/release.yml, which rebuilds, signs,"
echo "and publishes the GitHub Release with SHA256SUMS.txt and update.json."
echo ""
echo "Manual fallback (only if Actions is unavailable):"
echo "gh release create ${EXPECTED_TAG} \\"
echo "  --title \"Brick VPN ${EXPECTED_TAG}\" \\"
if [ -n "$RELEASE_NOTES" ]; then
  echo "  --notes-file \"$RELEASE_NOTES\" \\"
else
  echo "  --generate-notes \\"
fi
echo "  \"$APK_DIR/app-arm64-v8a-release.apk#app-arm64-v8a-release.apk (arm64-v8a, Recommended)\" \\"
echo "  \"$APK_DIR/app-armeabi-v7a-release.apk#app-armeabi-v7a-release.apk (armeabi-v7a)\" \\"
echo "  \"$APK_DIR/app-x86_64-release.apk#app-x86_64-release.apk (x86_64)\" \\"
echo "  \"$APK_DIR/app-release.apk#app-release.apk (Universal Multi-ABI)\" \\"
echo "  \"$APK_DIR/app-release.aab#app-release.aab (Android App Bundle)\" \\"
echo "  \"$APK_DIR/SHA256SUMS.txt#SHA256SUMS.txt\""
echo "================================================================================"


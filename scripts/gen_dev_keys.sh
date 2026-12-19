#!/usr/bin/env bash
set -euo pipefail

# Config — adjust to your Infisical project
ENV="dev"
INFISICAL_PATH="/ci"
KEY_ALIAS="upload"

# Generate strong passwords in memory
STORE_PASS=$(openssl rand -base64 24)
KEY_PASS="$STORE_PASS"

# Create a temp path strictly in RAM (/dev/shm) and auto-wipe on exit
TMP_DIR=$(mktemp -d -p /dev/shm)
TMP_JKS="$TMP_DIR/upload.jks"
trap 'rm -rf "$TMP_DIR"' EXIT

# 1. Generate the upload keystore in RAM
keytool -genkeypair -v \
  -keystore "$TMP_JKS" \
  -storetype PKCS12 \
  -keyalg RSA \
  -keysize 4096 \
  -sigalg SHA256withRSA \
  -validity 10000 \
  -alias "$KEY_ALIAS" \
  -storepass "$STORE_PASS" \
  -keypass "$KEY_PASS" \
  -dname "CN=Spliqo, O=devakesu.com, L=Kochi, ST=Kerala, C=IN"

# 2. Base64-encode straight from RAM
KEYSTORE_B64=$(base64 -w 0 "$TMP_JKS")

# 3. Push directly to Infisical
infisical secrets set \
  --env="$ENV" \
  --path="$INFISICAL_PATH" \
  "ANDROID_KEYSTORE_BASE64=$KEYSTORE_B64" \
  "ANDROID_STORE_PASSWORD=$STORE_PASS" \
  "ANDROID_KEY_ALIAS=$KEY_ALIAS" \
  "ANDROID_KEY_PASSWORD=$KEY_PASS"

# 4. Print SHA-256 fingerprint (useful for Firebase / Play Console)
keytool -list -v -keystore "$TMP_JKS" -alias "$KEY_ALIAS" -storepass "$STORE_PASS" | grep -E "SHA1:|SHA256:"
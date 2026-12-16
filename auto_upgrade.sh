#!/bin/bash
# Upgrades the Bedrock server. The download is fetched and checked BEFORE the
# server is stopped, VERSION is written only once the new files are in place, and
# the server is started again even if a step fails. A failed upgrade is retried at
# the next daily check.
set -euo pipefail

BEDROCK_SERVER_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" >/dev/null 2>&1 && pwd )"
AUTO_UPGRADE_TEMP_DIR=$(mktemp -d)
EXTRACTED_DIR="$AUTO_UPGRADE_TEMP_DIR/extracted_server_files"
SERVER_STOPPED=false

finish() {
    rm -rf "$AUTO_UPGRADE_TEMP_DIR"
    if [ "$SERVER_STOPPED" = true ]; then
        echo "Starting minecraft service..."
        systemctl --user start minecraft --no-block
    fi
}
trap finish EXIT

# URL from the first argument, or ask for it
BEDROCK_ZIP_URL="${1-}"
while [ -z "$BEDROCK_ZIP_URL" ]; do
    echo "Enter URL for Bedrock Server download:"
    echo "(From https://www.minecraft.net/en-us/download/server/bedrock)"
    read -r BEDROCK_ZIP_URL
done

ZIP_FILE_NAME="${BEDROCK_ZIP_URL##*/}"
VERSION="${ZIP_FILE_NAME#bedrock-server-}"
VERSION="${VERSION%.zip}"
echo "URL: $BEDROCK_ZIP_URL"
echo "Version: $VERSION"

echo "Downloading server zip..."
curl --http1.1 -fL --retry 3 -o "$AUTO_UPGRADE_TEMP_DIR/server.zip" \
    -H "User-Agent: Mozilla/5.0" "$BEDROCK_ZIP_URL"
echo "Extracting..."
unzip -q "$AUTO_UPGRADE_TEMP_DIR/server.zip" -d "$EXTRACTED_DIR"
[ -s "$EXTRACTED_DIR/bedrock_server" ] || { echo "ERROR: bedrock_server missing from zip" >&2; exit 1; }
chmod +x "$EXTRACTED_DIR/bedrock_server"

# Keep our own settings
rm -f "$EXTRACTED_DIR/allowlist.json" "$EXTRACTED_DIR/permissions.json" \
      "$EXTRACTED_DIR/server.properties"

echo "Stopping minecraft service..."
SERVER_STOPPED=true
systemctl --user stop minecraft

# The local commit is required: git clean below must never see an uncommitted world
cd "$BEDROCK_SERVER_DIR"
git add -A
git diff --cached --quiet || git commit -q -m "Before upgrade to $VERSION - $(date "+%Y.%m.%d-%H.%M.%S")"
git push origin main 2>&1 || echo "WARNING: backup push failed; it is retried when the server starts"

echo "Installing new files..."
git clean -df
cp -a "$EXTRACTED_DIR/." "$BEDROCK_SERVER_DIR"
echo "$VERSION" > VERSION

git add -A
git diff --cached --quiet || git commit -q -m "Auto-upgrade to $VERSION"
git tag "release/$VERSION" || true
git push origin main --tags 2>&1 || echo "WARNING: push failed; it is retried when the server starts"
echo "Upgrade complete!"

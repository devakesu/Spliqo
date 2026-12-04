#!/usr/bin/env bash
set -e

source /usr/local/bin/dev-init-common.sh
echo "🚀 Running Spliqo Dev Workspace Initialization..."

TARGET_DIR="${WORKSPACE_DIR:-${containerWorkspaceFolder:-/workspaces/Spliqo}}"
[ ! -d "$TARGET_DIR" ] && [ -d "/workspaces/Spliqo" ] && TARGET_DIR="/workspaces/Spliqo"

dev_init_common "$TARGET_DIR" \
    "/home/vscode/.pub-cache" \
    "/home/vscode/.gradle" \
    "/home/vscode/.npm" \
    "/home/vscode/.cache/pip" \
    "/home/vscode/.cache/uv" \
    "/home/vscode/.android" \
    "$TARGET_DIR/spliqo_client/.dart_tool" \
    "$TARGET_DIR/spliqo_client/build"

git config --global --add safe.directory /spliqo 2>/dev/null || true

VENV_DIR="$TARGET_DIR/.venv"
if [ ! -d "$VENV_DIR" ]; then
    echo "🐍 Initializing Python virtual environment at $VENV_DIR..."
    uv venv "$VENV_DIR" --python python3
fi

REQ_FILE=""
for cand in "$TARGET_DIR/requirements.txt" "$TARGET_DIR/backend/requirements.txt" "$TARGET_DIR/api/requirements.txt"; do
    if [ -f "$cand" ]; then
        REQ_FILE="$cand"
        break
    fi
done

if [ -n "$REQ_FILE" ] && [ -x "$VENV_DIR/bin/pip" ]; then
    echo "📦 Synchronizing Python dependencies from $REQ_FILE..."
    if grep -q "--hash=" "$REQ_FILE" 2>/dev/null; then
        "$VENV_DIR/bin/pip" install --require-hashes -r "$REQ_FILE"
    else
        VIRTUAL_ENV="$VENV_DIR" uv pip install -r "$REQ_FILE"
    fi
elif [ -f "$TARGET_DIR/pyproject.toml" ]; then
    VIRTUAL_ENV="$VENV_DIR" uv pip install -e "$TARGET_DIR" 2>/dev/null || true
fi

if ! grep -qF "$VENV_DIR/bin/activate" "$HOME/.bashrc" 2>/dev/null; then
    echo "if [ -f $VENV_DIR/bin/activate ]; then source $VENV_DIR/bin/activate; fi" >> "$HOME/.bashrc"
fi

if command -v flutter >/dev/null 2>&1; then
    for app_dir in "$TARGET_DIR/spliqo_client" "$TARGET_DIR"; do
        if [ -f "$app_dir/pubspec.yaml" ]; then
            echo "🐦 Synchronizing Flutter packages ($(basename "$app_dir"))..."
            (cd "$app_dir" && flutter pub get) || true
        fi
    done
fi

if [ -f "$TARGET_DIR/package.json" ]; then
    (cd "$TARGET_DIR" && npm install --legacy-peer-deps)
fi

dev_sync_extensions \
    "ms-python.python" \
    "ms-python.debugpy" \
    "charliermarsh.ruff" \
    "tamasfe.even-better-toml" \
    "Dart-Code.flutter" \
    "Dart-Code.dart-code" \
    "cweijan.vscode-database-client2" \
    "esbenp.prettier-vscode" \
    "formulahendry.auto-rename-tag" \
    "christian-kohler.path-intellisense" \
    "davidanson.vscode-markdownlint" \
    "oderwat.indent-rainbow" \
    "usernamehw.errorlens" \
    "swiftlang.swift-vscode" \
    "meezilla.json" \
    "timonwong.shellcheck" \
    "redhat.vscode-yaml" \
    "vscjava.vscode-gradle" \
    "github.vscode-github-actions" \
    "google.google-antigravity" \
    "ms-vscode.cmake-tools" \
    "openai.chatgpt" \
    "mkhl.direnv" \
    "Anthropic.claude-code"

dev_write_mcp_configs '{"dart": {"command": "dart", "args": ["mcp-server"]}}'

if ! grep -q 'adb_forward_bridge.py' "$HOME/.bashrc" 2>/dev/null; then
    cat << 'EOF' >> "$HOME/.bashrc"
if [[ -n "${ADB_SERVER_SOCKET:-}" ]] && [ -f /workspaces/Spliqo/scripts/adb_forward_bridge.py ] && ! pgrep -f "adb_forward_bridge.py" >/dev/null 2>&1; then
  nohup python3 /workspaces/Spliqo/scripts/adb_forward_bridge.py >/tmp/adb_forward_bridge.log 2>&1 &
fi
EOF
fi

if [[ -n "${ADB_SERVER_SOCKET:-}" ]] && [ -f "$TARGET_DIR/scripts/adb_forward_bridge.py" ] && ! pgrep -f "adb_forward_bridge.py" >/dev/null 2>&1; then
    nohup python3 "$TARGET_DIR/scripts/adb_forward_bridge.py" >/tmp/adb_forward_bridge.log 2>&1 &
fi

if [ -x "/usr/local/bin/supabase-proxy" ]; then
    /usr/local/bin/supabase-proxy start >/dev/null 2>&1 || true
fi

echo "🎯 Spliqo Dev Workspace Setup Complete!"

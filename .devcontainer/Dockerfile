# syntax=docker/dockerfile:1@sha256:4edf897a3ffa55b89f906fc8cc78afdb3f1834cc9c7083565e611a8a7d5fe99e
FROM ghcr.io/devakesu/dev-flutter-base:24.04@sha256:012f7b960c1fb40bebc6902b28b3d7a5ec5beffcbf77181182541d119c5f06bb

USER root

# ==============================================================================
# 1. Python + OCR & Media Stack for FastAPI Backend
# ==============================================================================
RUN apt-get update && apt-get install -y --no-install-recommends \
        ffmpeg \
        libgl1 \
        libglib2.0-0 \
        libleptonica-dev \
        libtesseract-dev \
        poppler-utils \
        python3-dev \
        python3-pip \
        python3-venv \
        tesseract-ocr \
        tesseract-ocr-eng \
    && apt-get clean && rm -rf /var/lib/apt/lists/* \
    && ln -sf /usr/bin/python3 /usr/local/bin/python \
    && ln -sf /usr/bin/pip3 /usr/local/bin/pip \
    && env UV_TOOL_DIR="/usr/local/share/uv-tools" UV_TOOL_BIN_DIR="/usr/local/bin" uv tool install --force "pip-tools==7.7.0"

ENV PYTHONUNBUFFERED="1"
ENV PYTHONDONTWRITEBYTECODE="1"

RUN mkdir -p /workspaces/Spliqo/spliqo_client/.dart_tool \
             /workspaces/Spliqo/spliqo_client/build \
    && chown -R vscode:vscode /home/vscode /workspaces \
    && ln -sfn /workspaces/Spliqo /spliqo

USER vscode

RUN SETTINGS='{ \
        "remote.forwardAgent": true, \
        "python.defaultInterpreterPath": "/workspaces/Spliqo/.venv/bin/python", \
        "python.analysis.diagnosticMode": "workspace", \
        "python.analysis.typeCheckingMode": "strict", \
        "python.analysis.inlayHints.variableTypes": true, \
        "python.analysis.inlayHints.functionReturnTypes": true, \
        "python.analysis.diagnosticSeverityOverrides": { \
            "reportMissingTypeStubs": "none", \
            "reportUnknownMemberType": "none", \
            "reportUnknownVariableType": "none", \
            "reportUnknownArgumentType": "none", \
            "reportUnknownReturnType": "none", \
            "reportUnusedImport": "error", \
            "reportUnusedVariable": "error", \
            "reportDuplicateImport": "error", \
            "reportPrivateUsage": "none" \
        }, \
        "ruff.enable": true, \
        "ruff.organizeImports": true, \
        "ruff.fixAll": true, \
        "dart.flutterSdkPath": "/opt/flutter", \
        "editor.formatOnSave": true, \
        "editor.defaultFormatter": "esbenp.prettier-vscode", \
        "[python]": { "editor.defaultFormatter": "charliermarsh.ruff", "editor.formatOnSave": true, "editor.codeActionsOnSave": { "source.fixAll": "explicit", "source.organizeImports": "explicit" } }, \
        "[dart]": { "editor.defaultFormatter": "Dart-Code.dart-code", "editor.formatOnSave": true, "editor.codeActionsOnSave": { "source.fixAll": "explicit", "source.organizeImports": "explicit" } }, \
        "[json]": { "editor.defaultFormatter": "esbenp.prettier-vscode" }, \
        "[jsonc]": { "editor.defaultFormatter": "esbenp.prettier-vscode" }, \
        "[markdown]": { "editor.defaultFormatter": "esbenp.prettier-vscode" }, \
        "[yaml]": { "editor.defaultFormatter": "esbenp.prettier-vscode" }, \
        "[toml]": { "editor.defaultFormatter": "tamasfe.even-better-toml" } \
    }' \
    && for dir in .antigravity-server .antigravity-ide-server .vscode-server .cursor-server; do \
         echo "$SETTINGS" > "$HOME/$dir/data/Machine/settings.json"; \
       done

USER root
COPY --chown=vscode:vscode --chmod=755 init_workspace.sh /home/vscode/init_workspace.sh
COPY --chown=root:root --chmod=755 supabase-proxy.sh /usr/local/bin/supabase-proxy
RUN sed -i 's/\r$//' /home/vscode/init_workspace.sh /usr/local/bin/supabase-proxy

USER vscode
WORKDIR /workspaces/Spliqo
EXPOSE 8000 8181
CMD ["sleep", "infinity"]

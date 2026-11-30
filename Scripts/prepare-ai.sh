#!/bin/bash
set -euo pipefail

SCRIPT_DIRECTORY="$(cd -- "$(dirname -- "$0")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIRECTORY/.." && pwd)"
AI_ROOT="$PROJECT_ROOT/ResourcesAI"
LICENSE_ROOT="$PROJECT_ROOT/LICENSES/AI"
export UV_CACHE_DIR="$PROJECT_ROOT/../../work/eggime-ai-cache"
export UV_PYTHON_INSTALL_DIR="$AI_ROOT/Python"
export HF_HOME="$UV_CACHE_DIR/huggingface"
export HF_HUB_DISABLE_IMPLICIT_TOKEN=1
export HF_HUB_DISABLE_XET=1
export PYTHONDONTWRITEBYTECODE=1
UV_BIN="$(command -v uv)"
PYTHON_VERSION=3.12.13
PYTHON_DIRECTORY="cpython-$PYTHON_VERSION-macos-aarch64-none"

if [[ "$(uname -m)" != arm64 ]]; then
    echo "The bundled AI runtime currently requires an Apple silicon Mac." >&2
    exit 1
fi
mkdir -p "$AI_ROOT/Python/bin" "$LICENSE_ROOT"
"$UV_BIN" --no-config python install --no-bin "$PYTHON_VERSION"
# uv's minor-version alias is absolute by default; make every shipped alias relative.
ln -sfn "$PYTHON_DIRECTORY" "$AI_ROOT/Python/cpython-3.12-macos-aarch64-none"
ln -sfn "../$PYTHON_DIRECTORY/bin/python3.12" "$AI_ROOT/Python/bin/python3"
PYTHON_BIN="$AI_ROOT/Python/bin/python3"
SITE_DIRECTORY="$AI_ROOT/Python/$PYTHON_DIRECTORY/lib/python3.12/site-packages"
REQUIREMENTS="$PROJECT_ROOT/Tools/reranker/requirements.in"
if [[ -f "$PROJECT_ROOT/Tools/reranker/requirements.lock" ]]; then
    REQUIREMENTS="$PROJECT_ROOT/Tools/reranker/requirements.lock"
fi
"$UV_BIN" --no-config pip install --python "$PYTHON_BIN" --target "$SITE_DIRECTORY" \
    --only-binary :all: --index-url https://pypi.org/simple --requirements "$REQUIREMENTS"
"$UV_BIN" --no-config pip freeze --python "$PYTHON_BIN" --exclude pip \
    > "$PROJECT_ROOT/Tools/reranker/requirements.lock"
cp "$PROJECT_ROOT/Tools/reranker/reranker.py" "$AI_ROOT/reranker.py"
cp "$AI_ROOT/Python/$PYTHON_DIRECTORY/lib/python3.12/LICENSE.txt" \
    "$LICENSE_ROOT/CPython-License.txt"
"$PYTHON_BIN" -I "$PROJECT_ROOT/Tools/reranker/download_model.py" \
    --resources "$AI_ROOT" --licenses "$LICENSE_ROOT"
echo "EggIME local AI assets are ready in $AI_ROOT"

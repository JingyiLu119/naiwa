#!/bin/bash
# Run one of this skill's local Python tools. No installation outside the user's cache.
set -euo pipefail
umask 077
script_dir=$(cd "$(dirname "$0")" && pwd)
case "${1:-}" in
  ""|*/*|*\\*|.*) echo "Expected a bundled Python filename." >&2; exit 2 ;;
  *.py) ;;
  *) echo "Expected a bundled Python filename." >&2; exit 2 ;;
esac
script_path="$script_dir/$1"
[[ -f "$script_path" ]] || { echo "Missing bundled script: $1" >&2; exit 2; }
shift

# The system Python shim on a fresh Mac can trigger the developer tools installer.
# Skip that shim if developer tools are missing.
probe='import sys
try:
    from PIL import Image, features
    ready = sys.version_info >= (3, 10) and hasattr(Image, "Resampling") and features.check("webp")
except ImportError:
    ready = False
sys.exit(0 if ready else 1)'
for candidate in "${CODEX_PRIMARY_RUNTIME_PYTHON:-}" "$(command -v python3 || true)" "$(command -v python || true)"; do
  [[ -x "$candidate" ]] || continue
  if [[ "$candidate" == /usr/bin/python* && "$(uname -s)" == Darwin ]] && ! /usr/bin/xcode-select -p >/dev/null 2>&1; then
    continue
  fi
  if "$candidate" -c "$probe" >/dev/null 2>&1; then
    exec "$candidate" "$script_path" "$@"
  fi
done

runtime="$HOME/Library/Caches/naiwa-wardrobe/runtime"
uv_bin=$(command -v uv || true)
if [[ -z "$uv_bin" ]]; then
  [[ "$(uname -s)" == Darwin ]] || { echo "This bootstrap supports macOS." >&2; exit 1; }
  # Official hashes: https://pypi.org/project/uv/0.13.4/#files
  case "$(uname -m)" in
    arm64)
      wheel="26/44/5a8733dd1b2e8d6f9cffd1ff6428a3e11dcc7e146a7657e32cfb8d9fb4a4/uv-0.13.4-py3-none-macosx_11_0_arm64.whl"
      sha="95f4eb2b991b53b50ec2b18ab612fca8ba1e7a75a47af0331fb8bcd21da3eb03"
      ;;
    x86_64)
      wheel="21/f2/0cb77a1ae43959772f8f7873eb1f4061907fbb1694ce55c79b231f639b1d/uv-0.13.4-py3-none-macosx_10_12_x86_64.whl"
      sha="b4bbacea78c9db136cd2ec3147cbfd9ed910b4db5e1877109bd74d0e73bb2eaf"
      ;;
    *) echo "Unsupported macOS architecture: $(uname -m)" >&2; exit 1 ;;
  esac
  uv_bin="$runtime/uv-0.13.4-$(uname -m)"
  if [[ ! -x "$uv_bin" ]]; then
    mkdir -p "$runtime"
    (
      stage=$(mktemp -d "$runtime/setup.XXXXXXXX")
      trap 'rm -rf "$stage"' EXIT
      /usr/bin/curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        --retry 2 --connect-timeout 15 --max-time 180 --output "$stage/uv.whl" "https://files.pythonhosted.org/packages/$wheel"
      actual=$(/usr/bin/shasum -a 256 "$stage/uv.whl" | awk '{print $1}')
      [[ "$actual" == "$sha" ]] || { echo "The uv download failed its SHA-256 check." >&2; exit 1; }
      member=$(/usr/bin/unzip -Z1 "$stage/uv.whl" | awk -F / '$NF == "uv" { print }')
      [[ -n "$member" && "$member" != *$'\n'* ]] || { echo "Unexpected uv wheel layout." >&2; exit 1; }
      /usr/bin/unzip -p "$stage/uv.whl" "$member" > "$stage/uv"
      chmod 700 "$stage/uv"
      mv -f "$stage/uv" "$uv_bin"
    )
  fi
fi

export UV_CACHE_DIR="$runtime/uv-cache"
export UV_PYTHON_INSTALL_DIR="$runtime/python"
exec "$uv_bin" run --no-config --no-project --python 3.12 --with pillow==13.0.0 -- python "$script_path" "$@"

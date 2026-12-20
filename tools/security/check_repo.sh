#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
python3 - << 'PY'
from pathlib import Path
main_dart = Path("lib/main.dart").read_text(encoding="utf-8")
assert "<[]" not in main_dart, "Broken <[] in lib/main.dart"
assert "messages = <[" not in main_dart, "Broken messages = <[ in lib/main.dart"
assert main_dart.count("class _JiHomeScreenState") == 1
print("REPO_GUARD_OK")
PY
if grep -rnE "nvapi-[A-Za-z0-9_-]{10,}|ghp_[A-Za-z0-9]{20,}" lib custom_android tools .github/workflows 2>/dev/null; then
  echo "SECRET_LEAK_DETECTED"
  exit 1
fi
echo "NO_SECRETS_FOUND"

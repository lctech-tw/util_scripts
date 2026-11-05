#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
for tool in bash jq yq; do command -v "$tool" >/dev/null 2>&1 || exit 1; done
while IFS= read -r -d '' file; do
  yq -o=json '.' "$file" | jq -e '
    all(.jobs[]?.steps[]?; if has("run") then (.run|contains("${{")|not) else true end) and
    all(.jobs[]?.steps[]?; if has("uses") and (.uses|startswith("lctech-tw/")|not) then (.uses|test("@[0-9a-f]{40}$")) else true end)' >/dev/null
  while IFS= read -r run; do printf '%s' "$run" | base64 --decode | bash -n; done < <(yq -o=json '.' "$file" | jq -r '.jobs[]?.steps[]?.run // empty | @base64')
  if [[ ${file##*/} != build.python.v1.yaml ]] && yq -o=json '.' "$file" | jq -e 'any(.jobs[]?.steps[]?; has("run") and (.run|test("(^|[[:space:]])python[0-9]*([[:space:]]|$)")))' >/dev/null; then
    printf 'FAIL: custom Python tooling remains active\n' >&2; exit 1
  fi
done < <(find "$ROOT/.github/workflows" -type f -name '*.yaml' -print0)
printf 'UTIL_SCRIPTS_SHELL_CONTRACTS_PASSED\n'

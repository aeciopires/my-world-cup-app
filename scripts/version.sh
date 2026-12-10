#!/usr/bin/env bash
#
# Single source of truth for the my-world-cup-app version: the VERSION file in
# the repository root (plain semver, e.g. 1.5.0, no "v" prefix, no trailing
# newline).
#
# Everything else is derived from it:
#   - the Makefile reads it (binary -ldflags, Docker image tag, Docker label,
#     docker compose through the APP_VERSION variable);
#   - helm/my-world-cup-app/Chart.yaml "appVersion" is written by "set" (Helm
#     cannot read an external file) and values.yaml "image.tag" stays empty,
#     so the chart deploys the image tagged with "appVersion".
#
# The chart has its own "version" in Chart.yaml, bumped by hand when the chart
# changes. It is NOT managed here.
#
# Usage:
#   scripts/version.sh get            # print the version
#   scripts/version.sh set X.Y.Z      # write VERSION and the chart appVersion
#   scripts/version.sh check          # fail if a derived file is out of sync
#
# NOTE: keep this script compatible with Bash 3.2 and BSD sed (macOS).

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION_FILE="${REPO_ROOT}/VERSION"
CHART_FILE="${REPO_ROOT}/helm/my-world-cup-app/Chart.yaml"
VALUES_FILE="${REPO_ROOT}/helm/my-world-cup-app/values.yaml"
CHANGELOG_FILE="${REPO_ROOT}/CHANGELOG.md"
SEMVER_REGEX='^[0-9]+\.[0-9]+\.[0-9]+$'

die() {
  echo "[ERROR] $*" >&2
  exit 1
}

usage() {
  sed -n '18,21p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit 2
}

validate() {
  [[ "$1" =~ ${SEMVER_REGEX} ]] || die "invalid version '$1' (expected X.Y.Z, without the 'v' prefix)"
}

get_version() {
  [ -f "${VERSION_FILE}" ] || die "file not found: ${VERSION_FILE}"
  local version
  version="$(tr -d '[:space:]' < "${VERSION_FILE}")"
  validate "${version}"
  echo "${version}"
}

# Prints the appVersion of Chart.yaml without the quotes
chart_app_version() {
  sed -n 's/^appVersion:[[:space:]]*"\{0,1\}\([^"]*\)"\{0,1\}[[:space:]]*$/\1/p' "${CHART_FILE}"
}

# Prints the image.tag of values.yaml without the quotes
values_image_tag() {
  awk '/^image:/ { in_image = 1; next }
       /^[^[:space:]#]/ { in_image = 0 }
       in_image && /^[[:space:]]+tag:/ { sub(/^[[:space:]]+tag:[[:space:]]*/, ""); gsub(/"/, ""); print; exit }' "${VALUES_FILE}"
}

# Writes appVersion in Chart.yaml (portable in-place sed, GNU and BSD)
sync_chart() {
  sed -i.bak "s/^appVersion:.*/appVersion: \"$1\"/" "${CHART_FILE}"
  rm -f "${CHART_FILE}.bak"
}

cmd_set() {
  local new="${1:-}" old
  [ -n "${new}" ] || usage
  validate "${new}"
  old="$(get_version)"

  # No trailing newline, as documented in CONTRIBUTING.md
  printf '%s' "${new}" > "${VERSION_FILE}"
  sync_chart "${new}"

  echo "[OK] version ${old} -> ${new}: VERSION and helm/my-world-cup-app/Chart.yaml (appVersion)"
  echo "Next steps:"
  echo "  1. Add the '## ${new} - YYYY-MM-DD' section to CHANGELOG.md"
  echo "  2. Bump 'version' in helm/my-world-cup-app/Chart.yaml and run 'make helm-docs'"
  echo "  3. Run 'make check helm-lint helm-test', then 'make docker-push' after the merge"
}

cmd_check() {
  local version errors=0 app_version tag
  version="$(get_version)"

  app_version="$(chart_app_version)"
  if [ "${app_version}" != "${version}" ]; then
    echo "[ERROR] helm/my-world-cup-app/Chart.yaml appVersion is '${app_version}', expected '${version}' (run: make helm-sync-version)" >&2
    errors=$((errors + 1))
  fi

  tag="$(values_image_tag)"
  if [ -n "${tag}" ]; then
    echo "[ERROR] helm/my-world-cup-app/values.yaml image.tag must be empty (it defaults to the chart appVersion), found '${tag}'" >&2
    errors=$((errors + 1))
  fi

  if ! grep -qE "^## \[?${version//./\\.}\]?([[:space:]]|$)" "${CHANGELOG_FILE}"; then
    echo "[ERROR] CHANGELOG.md has no '## ${version} - YYYY-MM-DD' section" >&2
    errors=$((errors + 1))
  fi

  [ "${errors}" -eq 0 ] || die "${errors} file(s) out of sync with VERSION (${version})"
  echo "[OK] every file matches VERSION (${version})"
}

case "${1:-}" in
  get) get_version ;;
  set) shift; cmd_set "$@" ;;
  check) cmd_check ;;
  sync-chart) sync_chart "$(get_version)"; echo "helm/my-world-cup-app/Chart.yaml appVersion set to $(get_version)" ;;
  *) usage ;;
esac

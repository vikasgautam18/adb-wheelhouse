#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# build-and-upload-wheelhouse-v2.sh  (Option B - flat wheelhouse on a Volume)
#
# Downloads wheels for a requirements.txt and uploads them (plus the
# requirements file) into a Unity Catalog Volume. Install on a cluster with:
#   %pip install --no-index --find-links=<volume>/wheelhouse \
#                -r <volume>/wheelhouse/requirements-demo.txt
#
# Prereqs: python3, pip (or a venv), curl, databricks CLI; DATABRICKS_TOKEN set.
# -----------------------------------------------------------------------------
set -euo pipefail

# ----- Config (all values must be supplied via environment) ------------------
# Required env vars (the script exits if any is unset):
#   REQUIREMENTS_FILE   - path to requirements.txt
#   PY_VERSION          - Python version to target, e.g. 3.12
#   PY_PLATFORM         - wheel platform tag, e.g. manylinux2014_x86_64
#   DATABRICKS_HOST     - workspace URL, e.g. https://adb-xxx.azuredatabricks.net
#   DATABRICKS_TOKEN    - PAT (checked separately below)
#   VOLUME_PATH         - Unity Catalog Volume root, e.g. /Volumes/<cat>/<sch>/<vol>
#   REMOTE_SUBDIR       - subfolder inside the Volume for wheels (e.g. wheelhouse)
#   INIT_SCRIPT         - local path to the cluster init script
#   INIT_REMOTE_SUBDIR  - subfolder inside the Volume for the init script (e.g. init)
#   DATABRICKS_PROFILE  - Databricks CLI profile name to write
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REQUIREMENTS_FILE="${REQUIREMENTS_FILE:?Set REQUIREMENTS_FILE to the path of your requirements file.}"
PY_VERSION="${PY_VERSION:?Set PY_VERSION (e.g. 3.12).}"
PY_PLATFORM="${PY_PLATFORM:?Set PY_PLATFORM (e.g. manylinux2014_x86_64).}"

DATABRICKS_HOST="${DATABRICKS_HOST:?Set DATABRICKS_HOST to your workspace URL.}"
VOLUME_PATH="${VOLUME_PATH:?Set VOLUME_PATH to your Unity Catalog Volume root (e.g. /Volumes/<catalog>/<schema>/<volume>).}"
REMOTE_SUBDIR="${REMOTE_SUBDIR:?Set REMOTE_SUBDIR (subfolder inside the Volume for wheels, e.g. wheelhouse).}"
INIT_SCRIPT="${INIT_SCRIPT:?Set INIT_SCRIPT to the local path of the cluster init script.}"
INIT_REMOTE_SUBDIR="${INIT_REMOTE_SUBDIR:?Set INIT_REMOTE_SUBDIR (subfolder inside the Volume for the init script, e.g. init).}"

WORK_DIR="$SCRIPT_DIR/build"
WHEELHOUSE_DIR="$WORK_DIR/wheelhouse"

# ----- Sanity checks ---------------------------------------------------------
[ -n "${DATABRICKS_TOKEN:-}" ] || { echo "ERROR: Set DATABRICKS_TOKEN before running."; exit 1; }
[ -f "$REQUIREMENTS_FILE" ]    || { echo "ERROR: requirements not found: $REQUIREMENTS_FILE"; exit 1; }

missing=()
for cmd in python3 curl databricks; do
  command -v "$cmd" >/dev/null || missing+=("$cmd")
done
# pip can be either standalone or python3 -m pip
if ! python3 -m pip --version >/dev/null 2>&1 \
   && ! command -v pip3 >/dev/null \
   && ! command -v pip  >/dev/null; then
  missing+=("pip")
fi
if [ "${#missing[@]}" -gt 0 ]; then
  echo "ERROR: missing prerequisite(s): ${missing[*]}"
  echo "       Run ./bootstrap-prereqs.sh first to install them."
  exit 1
fi

# ----- Resolve pip -----------------------------------------------------------
if python3 -m pip --version >/dev/null 2>&1; then
  PIP=(python3 -m pip)
elif command -v pip3 >/dev/null; then
  PIP=(pip3)
else
  PIP=(pip)
fi
echo "pip: $("${PIP[@]}" --version)"

# ----- Configure Databricks CLI profile (PAT auth) ---------------------------
PROFILE="${DATABRICKS_PROFILE:?Set DATABRICKS_PROFILE (CLI profile name to write, e.g. wheelhouse-demo).}"
CFG="$HOME/.databrickscfg"
echo "Writing profile [$PROFILE] to $CFG"
CFG_PATH="$CFG" PROFILE_NAME="$PROFILE" DB_HOST="$DATABRICKS_HOST" \
DATABRICKS_TOKEN="$DATABRICKS_TOKEN" \
python3 - <<'PY'
import os, re, pathlib
cfg_path = os.environ["CFG_PATH"]
profile  = os.environ["PROFILE_NAME"]
host     = os.environ["DB_HOST"]
token    = os.environ["DATABRICKS_TOKEN"]
p = pathlib.Path(cfg_path)
text = p.read_text() if p.exists() else ""
text = re.sub(rf"(?ms)^\[{re.escape(profile)}\].*?(?=^\[|\Z)", "", text)
text = (text.rstrip() + "\n\n") if text.strip() else ""
text += f"[{profile}]\nhost  = {host}\ntoken = {token}\n"
p.write_text(text)
os.chmod(cfg_path, 0o600)
PY
export DATABRICKS_CONFIG_PROFILE="$PROFILE"

# ----- Build wheelhouse ------------------------------------------------------
echo "Cleaning previous build dir..."
rm -rf "$WORK_DIR"
mkdir -p "$WHEELHOUSE_DIR"

echo "Downloading wheels for Python $PY_VERSION / $PY_PLATFORM ..."
"${PIP[@]}" download \
  -r "$REQUIREMENTS_FILE" \
  -d "$WHEELHOUSE_DIR" \
  --python-version "$PY_VERSION" \
  --platform "$PY_PLATFORM" \
  --only-binary=:all:

# Drop the requirements file alongside the wheels for convenience
cp "$REQUIREMENTS_FILE" "$WHEELHOUSE_DIR/"

echo "Wheelhouse contents:"
ls -1 "$WHEELHOUSE_DIR"

# ----- Upload each file individually to the Volume ---------------------------
REMOTE_DIR="${VOLUME_PATH}/${REMOTE_SUBDIR}"
echo "Uploading to Volume: $REMOTE_DIR"

# Ensure the subdir exists (idempotent)
databricks fs mkdir "dbfs:${REMOTE_DIR}" 2>/dev/null || \
  databricks fs mkdirs "dbfs:${REMOTE_DIR}" 2>/dev/null || true

for f in "$WHEELHOUSE_DIR"/*; do
  base="$(basename "$f")"
  echo "  uploading: $base"
  databricks fs cp --overwrite "$f" "dbfs:${REMOTE_DIR}/${base}"
done

echo ""
echo "Done. Files uploaded to: $REMOTE_DIR"

# ----- Upload the init script (optional, for cluster-wide installs) ----------
if [ -f "$INIT_SCRIPT" ]; then
  INIT_REMOTE_DIR="${VOLUME_PATH}/${INIT_REMOTE_SUBDIR}"
  INIT_BASE="$(basename "$INIT_SCRIPT")"
  echo ""
  echo "Uploading init script to: ${INIT_REMOTE_DIR}/${INIT_BASE}"
  databricks fs mkdir "dbfs:${INIT_REMOTE_DIR}" 2>/dev/null || \
    databricks fs mkdirs "dbfs:${INIT_REMOTE_DIR}" 2>/dev/null || true
  databricks fs cp --overwrite "$INIT_SCRIPT" "dbfs:${INIT_REMOTE_DIR}/${INIT_BASE}"
fi

echo ""
echo "Verify from the CLI:"
echo "  databricks fs ls dbfs:${REMOTE_DIR}"
echo ""
echo "Notebook-scoped install (per-notebook only):"
echo "  %pip install --no-index \\"
echo "    --find-links=${REMOTE_DIR} \\"
echo "    -r ${REMOTE_DIR}/$(basename "$REQUIREMENTS_FILE")"
echo "  dbutils.library.restartPython()"
echo ""
echo "Cluster-wide install (persists across sessions and restarts):"
echo "  Cluster -> Edit -> Advanced options -> Init Scripts"
echo "    Source: Volume"
echo "    Path:   ${VOLUME_PATH}/${INIT_REMOTE_SUBDIR}/$(basename "$INIT_SCRIPT")"
echo "  Then restart the cluster."

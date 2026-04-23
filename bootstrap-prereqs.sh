#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# bootstrap-prereqs.sh - one-time setup for the wheelhouse workflow
#
# Installs everything the build/upload script needs:
#   - Databricks CLI (official installer)
#   - python3-pip and zip (via apt) if missing
#
# Idempotent: safe to re-run. Will skip anything already installed.
# Requires sudo for apt operations.
# -----------------------------------------------------------------------------
set -euo pipefail

echo "===> Bootstrapping wheelhouse prerequisites"

# ----- Required base tools ---------------------------------------------------
for cmd in python3 curl; do
  if ! command -v "$cmd" >/dev/null; then
    echo "ERROR: '$cmd' must already be installed (install it via your OS package manager)."
    exit 1
  fi
done

# ----- Detect apt vs. other package managers ---------------------------------
HAS_APT=0
command -v apt-get >/dev/null && HAS_APT=1

apt_install() {
  local pkg="$1"
  if [ "$HAS_APT" -eq 1 ]; then
    echo "  installing $pkg via apt..."
    sudo apt-get update -qq
    sudo apt-get install -y -qq "$pkg"
  else
    echo "ERROR: '$pkg' is missing and this script only knows how to install via apt."
    echo "       Please install '$pkg' manually for your OS, then re-run."
    exit 1
  fi
}

# ----- pip -------------------------------------------------------------------
if python3 -m pip --version >/dev/null 2>&1; then
  echo "OK  pip: $(python3 -m pip --version)"
elif command -v pip3 >/dev/null; then
  echo "OK  pip3: $(pip3 --version)"
else
  apt_install python3-pip
  echo "OK  pip: $(python3 -m pip --version)"
fi

# ----- zip -------------------------------------------------------------------
# Not strictly required by Option B (flat upload), but useful if you ever want
# to build a *.wheelhouse.whl archive.
if command -v zip >/dev/null; then
  echo "OK  zip: $(zip -v | head -1)"
else
  apt_install zip
fi

# ----- Databricks CLI --------------------------------------------------------
if command -v databricks >/dev/null; then
  echo "OK  databricks CLI: $(databricks --version)"
else
  echo "  installing Databricks CLI (official installer)..."
  curl -fsSL https://raw.githubusercontent.com/databricks/setup-cli/main/install.sh | sudo sh
  echo "OK  databricks CLI: $(databricks --version)"
fi

echo ""
echo "===> All prerequisites installed."
echo "Next: export DATABRICKS_TOKEN=<your-pat> && ./build-and-upload-wheelhouse-v2.sh"

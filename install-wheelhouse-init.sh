#!/bin/bash
# -----------------------------------------------------------------------------
# install-wheelhouse.sh - Databricks cluster init script
#
# Installs all wheels from a Unity Catalog Volume wheelhouse onto every node
# of the cluster, at cluster-startup time. Survives session detach/reattach
# and is visible to all notebooks and jobs on the cluster.
#
# Setup (one-time per cluster):
#   1. Upload this file to a Volume:
#        /Volumes/learning/public/demo/init/install-wheelhouse.sh
#   2. Cluster -> Edit -> Advanced options -> Init Scripts
#        Source: Volume
#        Path:   /Volumes/learning/public/demo/init/install-wheelhouse.sh
#   3. Restart the cluster.
#
# Requires DBR 13.3 LTS or newer (Volume-backed init scripts).
# -----------------------------------------------------------------------------
set -euo pipefail

# Required env vars (configure via cluster Advanced options -> Spark ->
# Environment variables, or edit this file per cluster):
#   WHEELHOUSE_PATH       - absolute path to the wheelhouse directory on the Volume
#                           (e.g. /Volumes/<catalog>/<schema>/<volume>/wheelhouse)
#   REQUIREMENTS_FILENAME - filename of the requirements file inside that dir
#                           (e.g. requirements-demo.txt)
WHEELHOUSE="${WHEELHOUSE_PATH:?Set WHEELHOUSE_PATH via the cluster environment variables.}"
REQUIREMENTS="${WHEELHOUSE}/${REQUIREMENTS_FILENAME:?Set REQUIREMENTS_FILENAME via the cluster environment variables.}"

echo "[init] Installing wheelhouse from ${WHEELHOUSE}"

if [ ! -d "$WHEELHOUSE" ]; then
  echo "[init] ERROR: wheelhouse directory not found: $WHEELHOUSE" >&2
  exit 1
fi

if [ ! -f "$REQUIREMENTS" ]; then
  echo "[init] ERROR: requirements file not found: $REQUIREMENTS" >&2
  exit 1
fi

/databricks/python/bin/pip install \
  --no-index \
  --find-links="$WHEELHOUSE" \
  -r "$REQUIREMENTS"

echo "[init] Wheelhouse install complete."

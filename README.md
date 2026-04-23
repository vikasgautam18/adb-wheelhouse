# adb-wheelhouse

Build a local Python **wheelhouse** from a `requirements.txt`, upload it to a
Unity Catalog **Volume**, and install it onto a Databricks cluster — either
per-notebook (`%pip`) or cluster-wide (init script).

Useful for air-gapped / offline / egress-restricted clusters where `pip install`
from PyPI is not an option.

## Files

| File | Purpose |
|------|---------|
| `bootstrap-prereqs.sh` | One-time setup. Installs `pip`, `zip`, and the Databricks CLI via `apt` + the official installer. Idempotent; needs `sudo`. |
| `build-and-upload-wheelhouse-v2.sh` | Core workflow. Downloads wheels for the target Python/platform, uploads them and the requirements file to a Volume, and optionally uploads the cluster init script. |
| `install-wheelhouse-init.sh` | Cluster init script. On cluster startup, installs everything from the Volume wheelhouse into the cluster's Python. |
| `requirements-demo.txt` | Example requirements (`praw`, `arrow`) — chosen to pull transitive deps. |

## Prerequisites

- Linux with `python3` and `curl`
- A Databricks workspace with a Unity Catalog Volume you can write to
- A Databricks Personal Access Token (PAT)

```bash
./bootstrap-prereqs.sh
```

## Environment variables

No defaults are baked into the scripts. The following must be exported before
running the build/upload script:

| Variable | Example | Purpose |
|----------|---------|---------|
| `DATABRICKS_HOST` | `https://adb-xxx.azuredatabricks.net` | Workspace URL |
| `DATABRICKS_TOKEN` | `dapi…` | PAT for CLI auth |
| `DATABRICKS_PROFILE` | `wheelhouse-demo` | CLI profile name to write |
| `VOLUME_PATH` | `/Volumes/<cat>/<sch>/<vol>` | Unity Catalog Volume root |
| `REMOTE_SUBDIR` | `wheelhouse` | Subfolder on the Volume for wheels |
| `INIT_REMOTE_SUBDIR` | `init` | Subfolder on the Volume for the init script |
| `REQUIREMENTS_FILE` | `./requirements-demo.txt` | Local requirements file |
| `INIT_SCRIPT` | `./install-wheelhouse-init.sh` | Local init script path |
| `PY_VERSION` | `3.12` | Target Python version (match DBR) |
| `PY_PLATFORM` | `manylinux2014_x86_64` | Target wheel platform tag |

The init script (run on the cluster) additionally requires:

| Variable | Example | Purpose |
|----------|---------|---------|
| `WHEELHOUSE_PATH` | `/Volumes/<cat>/<sch>/<vol>/wheelhouse` | Where wheels live on the Volume |
| `REQUIREMENTS_FILENAME` | `requirements-demo.txt` | File inside `WHEELHOUSE_PATH` |

Set these on the cluster via **Advanced options → Spark → Environment variables**.

## Usage

```bash
# 1. One-time: install tooling
./bootstrap-prereqs.sh

# 2. Export required env vars (see table above)
export DATABRICKS_HOST=https://adb-xxx.azuredatabricks.net
export DATABRICKS_TOKEN=dapiXXXX
export DATABRICKS_PROFILE=wheelhouse-demo
export VOLUME_PATH=/Volumes/learning/public/demo
export REMOTE_SUBDIR=wheelhouse
export INIT_REMOTE_SUBDIR=init
export REQUIREMENTS_FILE=./requirements-demo.txt
export INIT_SCRIPT=./install-wheelhouse-init.sh
export PY_VERSION=3.12
export PY_PLATFORM=manylinux2014_x86_64

# 3. Build + upload
./build-and-upload-wheelhouse-v2.sh
```

## Installing on the cluster

### Option A — notebook-scoped (session only)

```python
%pip install --no-index \
  --find-links=/Volumes/<cat>/<sch>/<vol>/wheelhouse \
  -r /Volumes/<cat>/<sch>/<vol>/wheelhouse/requirements-demo.txt
dbutils.library.restartPython()
```

### Option B — cluster-wide (persists across sessions and restarts)

1. Cluster → Edit → **Advanced options → Spark → Environment variables**:
   ```
   WHEELHOUSE_PATH=/Volumes/<cat>/<sch>/<vol>/wheelhouse
   REQUIREMENTS_FILENAME=requirements-demo.txt
   ```
2. Cluster → Edit → **Advanced options → Init Scripts**:
   - Source: **Volume**
   - Path: `/Volumes/<cat>/<sch>/<vol>/init/install-wheelhouse-init.sh`
3. Restart the cluster.

> On Shared / Standard access-mode clusters, the init script's Volume path must
> be added to the metastore **artifact allowlist** (requires metastore-owner
> role). Example:
> ```bash
> databricks artifact-allowlists update INIT_SCRIPT --json '{
>   "artifact_matchers": [{
>     "artifact": "/Volumes/<cat>/<sch>/<vol>/init/",
>     "match_type": "PREFIX_MATCH"
>   }]
> }'
> ```

## Verifying the install

```python
import praw, arrow   # or whatever your requirements pin
print(praw.__version__, arrow.__version__)
```

## Notes & gotchas

- Databricks does **not** accept `*.wheelhouse.whl` (a zipped bundle) as a
  cluster library when it's on a Volume — pip rejects the filename. The flat
  `--find-links` approach used here is the supported path.
- `%pip` inside a notebook is session-scoped; use the init script for anything
  that should survive a detach/reattach.
- Volume-backed init scripts require **DBR 13.3 LTS or newer**.
- Match `PY_VERSION` / `PY_PLATFORM` to your DBR runtime or `pip download`
  will fail with platform-tag mismatches.

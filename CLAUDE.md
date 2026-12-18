# CLAUDE.md

Host wrapper around [updog](https://github.com/sc0tfree/updog). Same idea as `whisper.sh` in [openai-whisper-docker](https://github.com/frederik-hoeft/openai-whisper-docker): the shell script is the CLI, the image only holds Python.

## Contract

`updog.sh` must keep behaving like upstream `updog`:

- Default directory is the caller's cwd, not the script directory. Do not `cd` in the script body.
- `-d` / `--directory` is bind-mounted into the container. Prefer the same absolute path so the UI and the upload form's hidden `path` field match the host. Fall back to `/serve` only when that mount would hide `/usr`, `/tmp`, `/`, and the other runtime paths listed in `shadows_runtime`.
- `--ssl-cert` and `--ssl-key` are host files, mounted read-only at the same absolute path. Reject missing files before Docker creates a directory where the file should be.
- `-p` / `--port` is published on the host. `-b` / `--bind` is the host publish address. Inside the container the process always listens on `0.0.0.0`, otherwise Docker's proxy cannot connect (a host LAN address or `127.0.0.1` does not exist in the container).
- `--help` and `--version` go straight to updog and must not publish a port or mount a directory.
- Linux and macOS run the container as `$(id -u):$(id -g)` so uploads are not owned by root. Skip that when `cygpath` exists (Docker Desktop on Windows). `UPDOG_DOCKER_ROOT=1` forces root.
- Git Bash: `MSYS_NO_PATHCONV=1`, host side of `-v` via `cygpath -w`, container side stays POSIX. Do not copy the tree to a temp dir; this is a live file server.
- Image tag the script runs is `updog-docker:latest`, produced by `docker compose build`.

## Commands

```bash
bash -n updog.sh
bash tests/wrapper-contract.sh
docker compose build
bash updog.sh --version
bash updog.sh -d . -b 127.0.0.1 -p 9090
```

Upstream CLI and flags: `updog/__main__.py` in sc0tfree/updog. Pinned in the Dockerfile as `UPDOG_VERSION` (currently 2.0.1).

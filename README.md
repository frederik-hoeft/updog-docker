# updog-docker

> **Disclaimer:** Unofficial Docker wrapper around [updog](https://github.com/sc0tfree/updog) by sc0tfree. Not affiliated with or endorsed by the upstream project. The image bundles updog under its own MIT license.

Host wrapper around a containerized [updog](https://github.com/sc0tfree/updog), in the same shape as [openai-whisper-docker](https://github.com/frederik-hoeft/openai-whisper-docker). `updog.sh` parses the normal updog CLI, bind-mounts the directory you asked to serve (and any SSL files), publishes the port on the host, and runs `updog` inside the image. Python dependencies never land on the host.

From the host it behaves like a normal updog install:

- the working directory, or `-d` / `--directory`, is what gets served
- `-p` / `--port` and `-b` / `--bind` are reachable on the host
- `--ssl-cert` and `--ssl-key` are host paths
- uploads are written back onto the host directory, owned by you (not root), on Linux and macOS

## Prerequisites

- [Docker](https://docs.docker.com/get-docker/) with the Compose v2 plugin (`docker compose`)

## Install

```bash
git clone https://github.com/frederik-hoeft/updog-docker.git
cd updog-docker
chmod +x updog.sh
# optional: expose it as `updog` on your PATH
sudo ln -sf "$PWD/updog.sh" /usr/local/bin/updog
```

The first run builds `updog-docker:latest`. Later runs reuse the image. Set `UPDOG_DOCKER_BUILD=1` to force a rebuild.

## Usage

The arguments are updog's. The wrapper only rewrites paths and the listen address so they make sense across the container boundary.

```bash
updog [-d DIRECTORY] [-b ADDRESS] [-p PORT] [--password PASSWORD] [--ssl | --ssl-cert CERT --ssl-key KEY] [--cors] [--hide-base-path]
```

| Argument | Meaning |
| --- | --- |
| `-d`, `--directory` | Host directory to serve. Default: the directory you ran the command from. |
| `-b`, `--bind` | Host address to publish. Default: `0.0.0.0`. Inside the container updog always listens on `0.0.0.0` so Docker can forward the port. |
| `-p`, `--port` | Host and container port. Default: `9090`. |
| `--password` | HTTP basic auth password. Leave the username blank. Visible in `docker ps`, same as a native process list. |
| `--ssl` | Ad-hoc TLS certificate. |
| `--ssl-cert`, `--ssl-key` | Host paths to a certificate and key. Mounted read-only. |
| `--cors` | Send CORS headers. |
| `--hide-base-path` | Show relative paths in the UI. |
| `-h`, `--help`, `--version` | Passed straight through to updog. No port is published. |

### Examples

Serve the current directory on port 9090:

```bash
updog
```

Serve another directory:

```bash
updog -d /another/directory
```

Serve on a specific port, localhost only:

```bash
updog -p 1234 -b 127.0.0.1
```

Password, ad-hoc TLS, or your own certificate:

```bash
updog --password 'examplePassword123!'
updog --ssl
updog --ssl-cert /path/to/cert.pem --ssl-key /path/to/key.pem
```

On Git Bash for Windows the wrapper converts paths with `cygpath` before handing them to Docker Desktop. Network-mapped drives (anything Docker Desktop cannot mount) are not staged through a copy: a copy would break live uploads. Mount a path Docker can see.

Run as root inside the container (Linux/macOS default is your uid/gid):

```bash
UPDOG_DOCKER_ROOT=1 updog -d .
```

## What the wrapper mounts

| Host | Container | Notes |
| --- | --- | --- |
| The served directory | The same absolute path | UI and upload form keep the host path. |
| That directory, if the path would hide `/usr`, `/tmp`, `/`, … | `/serve` | Fallback so the image's Python install stays visible. The wrapper prints a one-line note. |
| `--ssl-cert` / `--ssl-key` | The same absolute path, read-only | Only when those flags are set. |

The listen port is published on the host address you passed to `-b`.

## Prebuilt image

GitHub Actions publishes to GHCR on every push to `main`, and rebuilds monthly:

```bash
docker pull ghcr.io/frederik-hoeft/updog-docker:latest
```

Date-stamped tags (`:20261218`) are pushed alongside `latest`.

The wrapper always runs the local tag `updog-docker:latest` built by Compose. To run a pulled image without the wrapper:

```bash
docker tag ghcr.io/frederik-hoeft/updog-docker:latest updog-docker:latest
```

Or invoke Docker directly:

```bash
docker run --rm -p 9090:9090 \
  -v "$PWD:/serve" \
  -u "$(id -u):$(id -g)" \
  ghcr.io/frederik-hoeft/updog-docker:latest \
  updog -d /serve -p 9090
```

Direct `docker run` shows `/serve` in the UI. `updog.sh` keeps the real host path whenever it can.

## Build

```bash
docker compose build
# or
docker build -t updog-docker:latest .
```

Pin a different upstream release at build time:

```bash
docker compose build --build-arg UPDOG_VERSION=2.0.1
```

## License

The wrapper is [MIT](LICENSE). updog is MIT, Copyright sc0tfree. See [upstream](https://github.com/sc0tfree/updog).

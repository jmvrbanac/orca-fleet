# orca serve spike notes (throwaway)

Date: 2026-12-09. Orca release v1.4.301 (orcad 0.1.0+581613b58a64, Node 24.22.3).

## Install (server-only, Linux; from https://orca.dev/docs/remote-servers)

Needs glibc 2.28 or newer. Run as root in the container (no sudo needed there):

```
arch=$(uname -m | sed 's/x86_64/x64/; s/aarch64/arm64/')
base=https://github.com/stablyai/orca/releases/latest/download
curl -fsSLO "$base/orca-server-linux-$arch.tar.gz" -O "$base/orca-server-sha256sums.txt"
sha256sum --check --ignore-missing orca-server-sha256sums.txt
sudo mkdir -p /opt/orca-server
sudo tar -xzf "orca-server-linux-$arch.tar.gz" -C /opt/orca-server --strip-components=1
/opt/orca-server/bin/orca-ide serve --pairing-address <server-tailscale-ip-or-hostname>
```

- Pin a release: replace `latest/download` with `download/v<version>`.
- The CLI is named `orca-ide` on Linux (not `orca`). The tarball ships orcad, its Node runtime and the CLI.
- Server-only install has no browser panes, dictation or paired web client.
- Needed in the container to install: curl, ca-certificates (debian:stable-slim worked; procps and iproute2 were only for my checks).

## Flags and port (verbatim from `orca-ide serve --help`)

- Usage: `orca-ide serve [--port <port>] [--bind <ip>] [--pairing-address <host>] [--allow-public | --refuse-public] [--mobile-pairing] [--no-pairing] [--grant-desktop-control] [--project-root <path>] [--recipe-json] [--supervise] [--force] [--reclaim-stale-lock [--data-root <dir>] [--yes]] [--json]`
- Default port: "Without it, serve uses 6768 and moves to another port when 6768 is taken." With `--port`, it exits with an error if the port is in use.
- `--pairing-address` "changes only the client-advertised address; use a reachable LAN, Tailscale, SSH-forward, or reverse-proxy endpoint."
- `--bind` "controls the interface the runtime listens on; it accepts a literal IP such as 127.0.0.1, a Tailscale address, or 0.0.0.0."
- Behaviour without `--bind` was not tested; I passed `--bind 0.0.0.0` explicitly. The startup banner's "Advertised endpoint" printed `ws://127.0.0.1:6768`; the pairing link uses the `--pairing-address` value.
- Accepts clients from localhost, LAN (10/8, 172.16/12, 192.168/16, ...) and Tailscale (100.64/10) addresses; public addresses refused unless `--allow-public`.
- `--supervise` is for service managers (restart with backoff). `--data-root <dir>`, `--no-pairing`, `--grant-desktop-control` (off by default) exist.
- Env: `ORCA_SERVE_RUNTIME=orcad` (Node server, no Electron; used here), `ORCA_INSTANCE_ID` (set unique per instance when images are copied; or run `orca-ide serve reset-identity`), `ORCA_TERMINAL_MEMORY_MAX`, `ORCA_TERMINAL_MEMORY_SWAP_MAX`, `ORCA_TERMINAL_PROCESS_CEILING`.
- Pair later without restart: `orca-ide pair --address <address>`. Each start prints a new pairing link and retires the previous unused one.
- `orca-ide environment add` ("Save a remote Orca runtime from a pairing code") also exists in the CLI.

## What was run (Step 1)

Two containers on the default docker bridge, no published ports, no host mounts:

```
docker run -d --name spike-orca-a --hostname spike-orca-a debian:stable-slim sleep 3600   # same for -b
# install as above, then:
ORCA_SERVE_RUNTIME=orcad /opt/orca-server/bin/orca-ide serve --bind 0.0.0.0 --pairing-address <container-ip>
```

Result: both started cleanly ("Orca server ready", PTY self-test passed, terminal daemon live).

| container | hostname | HOME | bridge IP | listen |
|---|---|---|---|---|
| spike-orca-a | spike-orca-a | /root | 172.31.0.2 | 0.0.0.0:6768 (ws://) |
| spike-orca-b | spike-orca-b | /root | 172.31.0.3 | 0.0.0.0:6768 (ws://) |

Both listen on the same port 6768 in separate network namespaces, so no per-instance port is needed inside containers. Startup log warns: "orcad is bound to 0.0.0.0 and is reachable from the network. Anything that can reach this port can attempt pairing." Pairing URL form: `orca://pair?code=...` (secret, not recorded). Credentials are sealed with a key stored beside them in the server's private credential directory.

## Step 2: one IDE, many servers - UNVERIFIED (needs the user's GUI IDE)

Docs imply it is supported ("Adding a server saves it without forcing every new project onto it"; "New projects open on" picks a default server) but do not state it. Manual steps:

1. Start two servers reachable from the IDE machine (for example re-run the two containers with `-p 127.0.0.1:6771:6768` and `-p 127.0.0.1:6772:6768`, with `--pairing-address` set to `127.0.0.1:6771` / `127.0.0.1:6772`; or use the bridge IPs above if the IDE is on this host).
2. In the IDE: Settings -> Remote Orca Servers -> Add Server. Paste server A's `orca://pair?code=...` URL (printed at startup, or from `orca-ide pair --address <addr>` in the container). Name it `spike-a`.
3. Repeat for server B and name it `spike-b`.
4. Observe: are both entries listed and connected at the same time? Open a terminal on each and run `hostname; echo $HOME`. Expect `spike-orca-a` and `spike-orca-b`, each with `/root`.
5. Record failures (second add replacing the first, only one connected, errors) in this file.

## Step 3: native handoff-approval feature - NOT FOUND

- `orca-ide --help` and `agent-context`: no handoff or approval command (grep for handoff/handover/approv returned nothing).
- Docs (remote-servers, orchestration): "browser or mobile handoff" refers only to choosing a default server. Orchestration routes workers to paired servers (`--on`, Dispatch ID) and has coordinator-owned decision gates ("a coordinator-owned question that blocks a task until it is resolved"), but nothing requires a human to approve a cross-server handoff. Human approval exists only for worker permission prompts. Plugin install uses `--approve`, which is unrelated.
- Conclusion: D6 stays (build our own approval step). Decision gates may be a building block but are not a human-approval feature.

# Golden image for the Orca fleet: one `orca-ide serve` per container.
# Contains NO secrets, SSH keys, Tailscale, tailnet credentials or instance state.
# Nothing is COPYed from the fleet dir or host paths (only image/entrypoint.sh).
# Docker CLI + compose plugin only (no daemon). Stage kept as a FROM line so Dependabot tracks it.
FROM docker:29-cli@sha256:f65e9c50deb9606383e317aabf6ea5336a5e81721ff038de7ec988b998a6336c AS docker-cli

FROM debian:stable-slim

ARG TARGETARCH
ARG ORCA_VERSION=v1.4.301
# Claude Code: installed with Anthropic's official native installer (claude.ai/install.sh),
# pinned to an explicit version, then the self-contained binary is placed in /usr/local/bin
# so it is not shadowed by a volume mounted over /home/orca.
ARG CLAUDE_VERSION=2.1.337

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl git openssh-client jq gh neovim \
 && rm -rf /var/lib/apt/lists/*

# Orca server-only tarball, pinned and verified against the release sha256 file.
RUN set -eux; \
    case "${TARGETARCH:-$(dpkg --print-architecture)}" in \
      amd64|x64)   arch=x64 ;; \
      arm64|aarch64) arch=arm64 ;; \
      *) echo "unsupported arch" >&2; exit 1 ;; \
    esac; \
    base="https://github.com/stablyai/orca/releases/download/${ORCA_VERSION}"; \
    cd /tmp; \
    curl -fsSLO "$base/orca-server-linux-$arch.tar.gz" -O "$base/orca-server-sha256sums.txt"; \
    sha256sum --check --ignore-missing orca-server-sha256sums.txt; \
    mkdir -p /opt/orca-server; \
    tar -xzf "orca-server-linux-$arch.tar.gz" -C /opt/orca-server --strip-components=1; \
    rm -f orca-server-linux-*.tar.gz orca-server-sha256sums.txt; \
    ln -s /opt/orca-server/bin/orca-ide /usr/local/bin/orca-ide

# Editor: vi/vim/editor resolve to neovim.
RUN for n in vi vim editor; do update-alternatives --install /usr/bin/$n $n /usr/bin/nvim 60; done

# Claude CLI (installer writes under $HOME; use a scratch HOME and keep only the binary).
RUN set -eux; \
    export HOME=/tmp/claude-home; mkdir -p "$HOME"; \
    curl -fsSL https://claude.ai/install.sh | bash -s "${CLAUDE_VERSION}"; \
    cp -L "$HOME/.local/bin/claude" /usr/local/bin/claude; \
    rm -rf /tmp/claude-home; \
    claude --version

# Docker CLI and compose plugin (client only; DOCKER_HOST is deliberately not set here).
COPY --from=docker-cli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=docker-cli /usr/local/libexec/docker/cli-plugins/docker-compose /usr/local/lib/docker/cli-plugins/docker-compose

# Non-root user. No .ssh, no Orca data dir: identity is created at first start
# in the instance's own volume (see docs/upgrade.md).
RUN useradd -u 1000 -U --create-home --home-dir /home/orca --shell /bin/bash orca \
 && install -d -o orca -g orca -m 0755 /home/orca/.claude /home/orca/worktrees \
 && install -d -o orca -g orca -m 0700 /home/orca/.ssh
# The three empty directories above are mountpoints for compose binds/volumes nested under
# the /home/orca volume; pre-creating them keeps them orca-owned when the volume initializes.

COPY --chmod=0755 entrypoint.sh /usr/local/bin/orca-entrypoint

# Spec: instance-shell-customization. Interactive shells source an optional, read-only
# mounted /etc/orca/bashrc_extra; the image ships no such file. `if` form keeps the
# sourcing of /etc/bash.bashrc returning 0 when the file is absent.
RUN printf '%s\n' \
    '# Per-instance shell customisation: fleet/instances/<name>/bashrc_extra, mounted read-only.' \
    'if [ -r /etc/orca/bashrc_extra ]; then . /etc/orca/bashrc_extra; fi' \
    >> /etc/bash.bashrc

USER orca
WORKDIR /home/orca
ENV ORCA_PORT=6768 \
    ORCA_SERVE_RUNTIME=orcad

EXPOSE 6768
ENTRYPOINT ["/usr/local/bin/orca-entrypoint"]

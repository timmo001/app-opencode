# The OpenCode app for Home Assistant. The Supervisor pulls this image, prebuilt for amd64 and
# aarch64 by the release workflow, and runs it as root, which it needs for /data and apt.
#
# Debian gives the system packages and mise everything else. The tools in image/mise.toml are
# installed here, into mise's system folders, and updated at runtime into $HOME, which is kept
# in /data, so OpenCode and its tools stay current without an app release.

FROM oven/bun:1.4.5@sha256:3aa040e5445efa09d75bb428a64ba50db13e2b3ac9b6b0c7f145615f62b2ee18 AS build

WORKDIR /src

COPY package.json bun.lock ./

RUN bun install --frozen-lockfile

COPY tsconfig.json ./
COPY src src
COPY scripts scripts
COPY opencode/config.yaml opencode/config.yaml

RUN bun run build

FROM jdxcode/mise:2026.12.10@sha256:0749d41c00102a3ae7030fd96789974dab72838b69d013541c651a77b38045ed AS mise

FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS app

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# The packages OpenCode and the agent expect on any machine. The app installs more from its
# system_packages option on start, so these are kept to what most work needs.
# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bash-completion \
        ca-certificates \
        curl \
        git \
        less \
        libatomic1 \
        openssh-client \
        openssh-server \
        procps \
        unzip \
        xz-utils \
    && rm -rf /var/lib/apt/lists/* /etc/ssh/ssh_host_*

# HOME, for sshd as well as Docker, so SSH sessions start in /data/home and read its dotfiles.
# Edited in place, since usermod refuses to change root while the build runs as it.
RUN sed -i 's|^\(root:[^:]*:0:0:[^:]*:\)/root:|\1/data/home:|' /etc/passwd \
    && grep -q '^root:[^:]*:0:0:[^:]*:/data/home:' /etc/passwd

COPY --from=mise /usr/local/bin/mise /usr/local/bin/mise
COPY image/mise.toml /etc/mise/config.toml
COPY image/profile.sh /etc/profile.d/mise.sh
COPY image/bashrc /etc/bash.bashrc
COPY image/inputrc /etc/opencode-app/inputrc
COPY image/gitconfig /etc/gitconfig
COPY image/lazygit.yml /etc/xdg/lazygit/config.yml
# OpenCode's system config folder. It holds the app's skills, and the app links ha-bridge's and
# triage's in.
COPY image/skills /etc/opencode/skills

# Node and aube first, since the npm tools install with them. Caches go with the layer.
RUN HOME=/root mise install --system node aqua:aubepkg/aube \
    && HOME=/root mise install --system \
    && rm -rf /root/.cache /root/.local

# The tools option's default list, so a new install starts without downloading it. They're only
# active while they're in the option; the app removes any you take off it. uv's Python goes in
# the image too, since the pypi tools' environments point at it.
COPY --from=build /src/dist/default-tools.txt /usr/local/share/opencode-app/default-tools.txt
RUN HOME=/root UV_PYTHON_INSTALL_DIR=/usr/local/share/uv/python \
        xargs mise install --system < /usr/local/share/opencode-app/default-tools.txt \
    && HOME=/root mise reshim --system \
    && rm -rf /root/.cache /root/.local

# herdr-core (hc), so the app can be a Herdr machine over SSH, with the terminals in it kept
# running. mise has no backend for it, so its own installer puts the latest release here. A
# client that finds it too old copies its own hc into /data/home/.local/bin, first on PATH.
RUN curl -fsSL https://releases.herdr.dev/core/install.sh | HOME=/root HC_INSTALL_DIR=/usr/local/bin sh \
    && /usr/local/bin/hc --version

COPY --from=build /src/dist/opencode-app /usr/local/bin/opencode-app
COPY --from=build /src/dist/plugin.js /usr/local/share/opencode-app/plugin.js
COPY --from=build /src/dist/web /usr/local/share/opencode-app/web

ENV HOME=/data/home \
    EDITOR=nvim \
    HA_BRIDGE_SOCK=/run/ha-bridge.sock \
    LANG=C.UTF-8 \
    MISE_YES=1 \
    OPENCODE_DISABLE_AUTOUPDATE=1 \
    PATH=/data/home/.local/bin:/data/home/.local/share/mise/shims:/usr/local/share/mise/shims:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

WORKDIR /data/home

EXPOSE 8099 49374

ENTRYPOINT ["/usr/local/bin/opencode-app"]

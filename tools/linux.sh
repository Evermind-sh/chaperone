#!/usr/bin/env bash
# Runs a command in this checkout inside the Linux CI runs on: Ubuntu 24.04 with its LuaJIT and LÖVE 11.5, drawing
# into Xvfb with Mesa's software renderer and no sound card, on x86-64 (.nx/pipelines/ci.yaml). Goldens recorded here
# are what CI compares against, on any machine that has Docker or Podman.
#
#   tools/linux.sh tools/run-dev.sh run --game examples/nectar-drift --out dist/linux/nectar-drift --update-snapshots
#   tools/linux.sh tools/run-dev.sh run --game examples/basic --out dist/linux/basic
#
# The checkout is mounted at /work; its lua_modules/, dist/ and node_modules/ are replaced by the container's own
# volumes, so nothing built for this machine is used there and nothing built there lands here, except what the command
# writes elsewhere in the checkout (goldens). CHAPERONE_CONTAINER picks the engine (default: podman, else docker).
# CHAPERONE_LINUX_PLATFORM picks the machine (default linux/amd64, as CI's): on an Arm machine, x86-64 is emulated and
# slow. linux/arm64 runs natively, but its Mesa blends some edges differently: record CI's goldens on linux/amd64.
set -euo pipefail
cd "$(dirname "$0")/.."
engine="${CHAPERONE_CONTAINER:-$(command -v podman || command -v docker || true)}"
test -n "$engine" || {
  echo "linux: needs podman or docker" >&2
  exit 1
}
test $# -gt 0 || {
  echo "usage: tools/linux.sh <command> [args...]" >&2
  exit 2
}
platform="${CHAPERONE_LINUX_PLATFORM:-linux/amd64}"
arch="${platform#linux/}"
image="chaperone-linux:ubuntu24.04-$arch"
# the image: CI's packages and LuaRocks, built once and reused (rebuilt when this file or the LuaRocks script changes)
"$engine" build -q --platform "$platform" -t "$image" -f - tools > /dev/null <<'DOCKERFILE'
FROM docker.io/library/ubuntu:24.04
# the image leaves out man pages, and the love package's install script links its own (as in CI)
RUN echo 'path-include=/usr/share/man/man6/love*' > /etc/dpkg/dpkg.cfg.d/zz-love-man \
 && mkdir -p /usr/share/man/man6 && apt-get update -q \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends \
    luajit libluajit-5.1-dev build-essential unzip curl ca-certificates love xvfb xauth \
 && rm -rf /var/lib/apt/lists/*
COPY install-luarocks.sh /tmp/install-luarocks.sh
RUN /tmp/install-luarocks.sh && rm /tmp/install-luarocks.sh
DOCKERFILE
tty=()
if [ -t 0 ] && [ -t 1 ]; then tty=(-it); fi
# --init: xvfb-run waits for a signal from Xvfb that never comes when it is the container's first process
exec "$engine" run --rm --init --platform "$platform" ${tty[@]+"${tty[@]}"} \
  -v "$PWD:/work" \
  -v "chaperone-linux-lua-$arch:/work/lua_modules" \
  -v "chaperone-linux-dist-$arch:/work/dist" \
  -v /work/node_modules \
  -w /work \
  -e SDL_AUDIODRIVER=dummy \
  "$image" \
  sh -c 'tools/setup.sh > /tmp/setup.log 2>&1 || { cat /tmp/setup.log >&2; exit 1; }
    luajit tools/compile.lua packages/chaperone > /dev/null
    exec xvfb-run -a -s "-screen 0 1280x1024x24" "$@"' linux "$@"

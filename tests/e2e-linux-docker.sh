#!/bin/bash
# Linux e2e for kilat, run inside a privileged container (real TUN,
# real MASQUE handshake). From the repo root on a Docker-capable host:
#
#   install -m 644 ~/.config/kilat/usque-config.json /tmp/warp-test-config.json
#   docker run --rm --privileged -v "$PWD:/src:ro" -v "/tmp:/e2e:ro" \
#     ubuntu:24.04 bash /e2e/linux-e2e.sh
#   rm /tmp/warp-test-config.json
#
# (the /tmp copy is only needed because Docker Desktop's file sharing
#  can't stat mode-600 files inside the container; it holds the private
#  key, so delete it right after the run)
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
echo "== copy repo + device config into container =="
cp -a /src /work
mkdir -p /root/.config /root/workspace
ln -sfn /work /root/workspace/kilat
mkdir -p /root/.config/kilat
cp /e2e/warp-test-config.json /root/.config/kilat/usque-config.json
chmod 600 /root/.config/kilat/usque-config.json
echo "== deps =="
apt-get update -qq
apt-get install -y -qq --no-install-recommends \
  curl jq openssl iproute2 netcat-openbsd ca-certificates unzip lsof sudo procps >/dev/null
cd /work
echo "== fetch linux engines =="
bash fetch-engines.sh
echo "== verify =="
bash kilat verify
echo "== proxy mode (http) =="
bash kilat up --mode http
bash kilat trace
bash kilat ipinfo
bash kilat down
echo "== TUN mode (system-wide) =="
bash kilat up
bash kilat trace
echo "== routes while tun up =="
ip route show | head -6
bash kilat down
echo "== routes after down =="
ip route show | head -4
bash kilat verify
echo LINUX_E2E_OK

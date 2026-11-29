#!/bin/zsh
set -euo pipefail

# Opens a free, encrypted Cloudflare Tunnel to FlutterPulse's local Web Admin API (127.0.0.1:4890)
# so your hosted Web Admin Panel (https://ismail554.github.io/FlutterPulse/) can manage this Mac remotely.
#
# Tip: Generate an Auth Token in FlutterPulse -> Optimize & Settings -> Web Admin Panel before sharing.

PORT="${1:-4890}"

if ! command -v cloudflared >/dev/null 2>&1; then
  echo "cloudflared not found. Install it via: brew install cloudflared"
  exit 1
fi

echo "Starting free Cloudflare Tunnel to http://127.0.0.1:$PORT ..."
echo "Paste the https://*.trycloudflare.com URL below into https://ismail554.github.io/FlutterPulse/ -> 'API / Cloudflare URL'"
echo "Press Ctrl+C anytime to close the tunnel."
echo ""
exec cloudflared tunnel --url "http://127.0.0.1:$PORT"

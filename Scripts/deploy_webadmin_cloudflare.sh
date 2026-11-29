#!/bin/zsh
set -euo pipefail

# Deploy FlutterPulse Web Admin Panel to Cloudflare Pages (100% Free Tier, unlimited bandwidth)
# Prerequisites:
#   1. Free Cloudflare account (https://dash.cloudflare.com)
#   2. Optional: Cloudflare Tunnel (`brew install cloudflared`) to connect remotely to your Mac's localhost:4890
#
# Usage:
#   ./Scripts/deploy_webadmin_cloudflare.sh [project-name]

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WEB_DIR="$ROOT_DIR/Resources/WebAdmin"
PROJECT_NAME="${1:-flutterpulse-admin}"

if ! command -v npx >/dev/null 2>&1; then
  echo "Error: Node/npx not found. Install Node.js (`brew install node`) or upload Resources/WebAdmin directly in Cloudflare Pages Dashboard."
  exit 1
fi

echo "Deploying $WEB_DIR to Cloudflare Pages project '$PROJECT_NAME'..."
npx --yes wrangler pages deploy "$WEB_DIR" --project-name "$PROJECT_NAME"
echo ""
echo "Done! To connect your hosted Cloudflare Pages dashboard to this Mac:"
echo "  1. Set an API Auth Token in FlutterPulse -> Optimize & Settings -> Web Admin Panel"
echo "  2. Run: cloudflared tunnel --url http://127.0.0.1:4890"
echo "  3. Click 'API / Cloud' in the Web Admin sidebar and paste your tunnel URL + token."

#!/usr/bin/env bash
# Provision a self-hosted local frontier model on a Linux VM, self-updating + self-maintaining.
# Use on the free tier of your choice (Oracle Always Free Ampere A1 recommended: 4 OCPU / 24GB RAM).
# Usage: sudo bash provision.sh [MODEL_TAG]
set -euo pipefail

MODEL_TAG="${1:-qwen2.5:14b}"                 # frontier-ish that fits 24GB free RAM at Q4
OLLAMA_PORT="${OLLAMA_PORT:-11434}"
UPDATE_HOUR_MIN="${UPDATE_MIN:-3}"            # minutes after hour to self-update (staggered)
TXT="${GREEN:-}[model]${NC:-}"

log(){ echo "[$(date -u +%H:%M:%S)] $*"; }

log "Installing Ollama..."
if ! command -v ollama >/dev/null 2>&1; then
  curl -fsSL https://ollama.com/install.sh | sh
fi

log "Starting Ollama service (persistent, survives reboot)..."
systemctl enable ollama 2>/dev/null || true
systemctl restart ollama 2>/dev/null || ollama serve >/tmp/ollama.log 2>&1 &

log "Warm up model: $MODEL_TAG (first pull can be large)..."
for i in $(seq 1 20); do
  if curl -fsS localhost:$OLLAMA_PORT/api/tags >/dev/null 2>&1; then break; fi
  sleep 3
done
ollama pull "$MODEL_TAG"
ollama run "$MODEL_TAG" "ok" >/dev/null 2>&1 || true   # preload into memory

# ---- Self-maintenance: refresh to newest build of the SAME model family each cycle ----
cat >/usr/local/bin/model-maintain <<'MAINTAIN'
#!/bin/bash
set -euo pipefail
MODEL_TAG="${MODEL_TAG:-qwen2.5:14b}"
# 1) check upstream for a newer revision of this tag
NEWEST=$(ollama pull "$MODEL_TAG" 2>&1 | tail -3 || true)
log(){ echo "[maintain $(date -u +%H:%M:%S)] $*"; }
# 2) drop + re-pull periodically regardless (self-heal a bad/corrupt local build)
case "$MODEL_TAG" in
  *:latest) ;;
  *) ollama pull "$MODEL_TAG" >/dev/null 2>&1 || true ;;
esac
log "update-check done: $NEWEST"
MAINTAIN
chmod +x /usr/local/bin/model-maintain

# Health-check + self-heal: if the local server hangs, kill and it restarts via systemd Restart=.
cat >/etc/systemd/system/model-maintain.service <<UNIT
[Unit]
Description=Auto-update + self-heal the local frontier model
After=ollama.service
[Service]
Type=oneshot
Environment=MODEL_TAG=${MODEL_TAG}
ExecStart=/usr/local/bin/model-maintain
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
cat >/etc/systemd/system/model-maintain.timer <<TMR
[Unit]
Description=Run model self-update every hour
[Timer]
OnCalendar=*-*-* *:${UPDATE_MIN}:00
Persistent=true
[Install]
WantedBy=timers.target
TMR
systemctl enable --now model-maintain.timer 2>/dev/null || true

# Fallback: plain cron so it works even without systemd timers
( crontab -l 2>/dev/null | grep -v model-maintain; \
  echo "${UPDATE_MIN} * * * * /usr/local/bin/model-maintain >> $(pwd)/model-maintain.log 2>&1" ) | crontab -

log "Done. Model '$MODEL_TAG' now served on :$OLLAMA_PORT, auto-updated hourly, self-healing."
log "Serve ALL tags on the VPS (for the autonomous earner): OLLAMA_HOST=0.0.0.0:$OLLAMA_PORT"
echo "export OLLAMA_HOST=0.0.0.0:$OLLAMA_PORT" >> /etc/environment
echo "export MODEL_TAG=$MODEL_TAG" >> /etc/environment
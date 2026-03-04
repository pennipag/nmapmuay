#!/usr/bin/env bash
# Safe Nmap (Target-only) - scans ONLY your own host IPs or localhost
# Usage:
#   ./nmap_safe_target_only.sh <TARGET_IP>

set -euo pipefail

if ! command -v nmap >/dev/null 2>&1; then
  echo "nmap not found. Install it first (e.g., sudo apt install nmap)."
  exit 1
fi

TARGET="${1:-}"
if [[ -z "${TARGET}" ]]; then
  echo "Usage: $0 <TARGET_IP>"
  exit 1
fi

# Gather local IPv4 addresses (including 127.0.0.1)
mapfile -t LOCAL_IPS < <(ip -o -4 addr show | awk '{print $4}' | cut -d/ -f1)
LOCAL_IPS+=("127.0.0.1" "localhost")

is_local_ip=false
for ip in "${LOCAL_IPS[@]}"; do
  if [[ "$TARGET" == "$ip" ]]; then
    is_local_ip=true
    break
  fi
done

if [[ "$is_local_ip" != true ]]; then
  echo "❌ Refusing to scan non-local IP: $TARGET"
  echo "   Allowed targets are only your own host IPs: ${LOCAL_IPS[*]}"
  exit 1
fi

TS="$(date +'%Y%m%d_%H%M%S')"
OUTROOT="nmap"
mkdir -p "$OUTROOT"
BASENAME="nmap_${TARGET}_${TS}"
OUTDIR="${OUTROOT}/${BASENAME}"
mkdir -p "$OUTDIR"

PORTS="$OUTDIR/${BASENAME}_01_port_scan.txt"
SERVS="$OUTDIR/${BASENAME}_02_service_enum.txt"
OSDET="$OUTDIR/${BASENAME}_03_os_detection.txt"
SAFE="$OUTDIR/${BASENAME}_04_safe_scripts.txt"
SUMMARY="$OUTDIR/${BASENAME}_99_summary.txt"
COMBINED="$OUTDIR/${BASENAME}_all_steps_combined.txt"
: > "$COMBINED"

append() {
  local title="$1"
  {
    echo "============================================================"
    echo "[$(date -Is)] $title"
    echo "============================================================"
  } | tee -a "$COMBINED" >/dev/null
}

append "Scope (Target-only)"
{
  echo "Target: $TARGET"
  echo "Mode: SAFE (no subnet discovery)"
  echo "Local IPs: ${LOCAL_IPS[*]}"
} | tee -a "$COMBINED" >/dev/null

append "Step 1: Port Scan (TCP Connect) - nmap -sT $TARGET"
nmap -sT "$TARGET" -oN "$PORTS" | tee -a "$COMBINED" >/dev/null || true

append "Step 2: Service/Version - sudo nmap -sC -sV $TARGET"
if sudo -n true 2>/dev/null; then
  sudo nmap -sC -sV "$TARGET" -oN "$SERVS" | tee -a "$COMBINED" >/dev/null || true
else
  echo "(!) Tip: Run with sudo for best results on -sC/-sV." | tee -a "$COMBINED" >/dev/null
  nmap -sC -sV "$TARGET" -oN "$SERVS" | tee -a "$COMBINED" >/dev/null || true
fi

append "Step 3: OS Detection - sudo nmap -O $TARGET"
if sudo -n true 2>/dev/null; then
  sudo nmap -O "$TARGET" -oN "$OSDET" | tee -a "$COMBINED" >/dev/null || true
else
  echo "(!) Skipping OS detection without sudo (less accurate)." | tee -a "$COMBINED" >/dev/null
fi

append "Step 4: Safe Scripts - sudo nmap --script safe $TARGET"
if sudo -n true 2>/dev/null; then
  sudo nmap --script safe "$TARGET" -oN "$SAFE" | tee -a "$COMBINED" >/dev/null || true
else
  nmap --script safe "$TARGET" -oN "$SAFE" | tee -a "$COMBINED" >/dev/null || true
fi

# Summary
{
  echo "=== Open Ports ==="
  grep -E '^[0-9]+/tcp.*open' "$PORTS" || true
  echo
  echo "=== Services ==="
  grep -E '^[0-9]+/tcp' "$SERVS" || true
} > "$SUMMARY"
append "Summary"
cat "$SUMMARY" | tee -a "$COMBINED" >/dev/null

echo "✅ Done. Output in: $OUTDIR"
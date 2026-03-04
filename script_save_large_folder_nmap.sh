#!/usr/bin/env bash
# Safe Nmap one-shot runner (Interactive folder & filename)
# - Automatically saves under the root folder: nmap/
# - Prompts for a subfolder name and a file basename
# Usage:
#   1) Fully interactive:       ./run_nmap_safe_interactive.sh
#   2) With SUBNET & TARGET:    ./run_nmap_safe_interactive.sh <SUBNET/CIDR> <TARGET_IP>

set -euo pipefail

# ----- Check if nmap is installed -----
if ! command -v nmap >/dev/null 2>&1; then
  echo "nmap command not found. Please install it first (e.g., sudo apt install nmap)."
  exit 1
fi

# ----- Read SUBNET / TARGET (from args or interactively) -----
SUBNET="${1:-}"
TARGET="${2:-}"

read_subnet_target() {
  while [[ -z "${SUBNET}" ]]; do
    read -rp "Enter SUBNET/CIDR (e.g., 192.168.1.0/24): " SUBNET
  done
  while [[ -z "${TARGET}" ]]; do
    read -rp "Enter TARGET IP (e.g., 192.168.1.10): " TARGET
  done
}

if [[ -z "${SUBNET}" || -z "${TARGET}" ]]; then
  read_subnet_target
fi

# Basic format checks
if ! [[ "$SUBNET" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/.+ ]]; then
  echo "Invalid SUBNET format (example: 192.168.1.0/24)"
  exit 1
fi
if ! [[ "$TARGET" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Invalid TARGET IP format (example: 192.168.1.10)"
  exit 1
fi

# ----- Timestamp -----
TS="$(date +'%Y%m%d_%H%M%S')"

# ----- Root output folder: nmap/ -----
OUTROOT="nmap"
mkdir -p "$OUTROOT"

# ----- Ask for subfolder name under nmap/ -----
DEFAULT_SUBDIR="lab_${TARGET}_${TS}"
read -rp "Subfolder under 'nmap/' (Press Enter to use default: ${DEFAULT_SUBDIR}): " SUBDIR
SUBDIR="${SUBDIR:-$DEFAULT_SUBDIR}"

# Final output directory
OUTDIR="${OUTROOT}/${SUBDIR}"
mkdir -p "$OUTDIR"

# ----- Ask for file basename -----
DEFAULT_BASENAME="nmap_${TARGET}_${TS}"
read -rp "File basename (without .txt) (Press Enter to use: ${DEFAULT_BASENAME}): " BASENAME
BASENAME="${BASENAME:-$DEFAULT_BASENAME}"

echo "==> Root folder:     $OUTROOT"
echo "==> Subfolder:       $SUBDIR"
echo "==> Output directory: $OUTDIR"
echo "==> Subnet: $SUBNET | Target: $TARGET"
echo "==> Basename: $BASENAME"
echo

# ----- Output files -----
SCOPE="$OUTDIR/${BASENAME}_00_scope.txt"
HOSTS="$OUTDIR/${BASENAME}_01_host_discovery.txt"
PORTS="$OUTDIR/${BASENAME}_02_port_scan.txt"
SERVS="$OUTDIR/${BASENAME}_03_service_enum.txt"
OSDET="$OUTDIR/${BASENAME}_04_os_detection.txt"
SAFE="$OUTDIR/${BASENAME}_05_safe_scripts.txt"
SUMMARY="$OUTDIR/${BASENAME}_99_summary.txt"
COMBINED="$OUTDIR/${BASENAME}_all_steps_combined.txt"
: > "$COMBINED"

append_section () {
  local title="$1"
  {
    echo "============================================================"
    echo "[$(date -Is)] $title"
    echo "============================================================"
  } | tee -a "$COMBINED" >/dev/null
}

# ----- Step 1: Scope -----
{
  echo "Scope definition"
  echo "Date: $(date -Is)"
  echo "Subnet: $SUBNET"
  echo "Target: $TARGET"
  echo "Mode: SAFE (non-intrusive)"
} > "$SCOPE"
append_section "Step 1: Define Scope"
cat "$SCOPE" | tee -a "$COMBINED" >/dev/null
echo | tee -a "$COMBINED" >/dev/null

# ----- Step 2: Host Discovery -----
append_section "Step 2: Host Discovery: nmap -sn $SUBNET"
echo "[Step 2] Host Discovery: nmap -sn $SUBNET"
nmap -sn "$SUBNET" -oN "$HOSTS" | tee -a "$COMBINED" >/dev/null
echo | tee -a "$COMBINED" >/dev/null

# ----- Step 3: Port Scan -----
append_section "Step 3: Port Scan: nmap -sT $TARGET"
echo "[Step 3] Port Scan: nmap -sT $TARGET"
nmap -sT "$TARGET" -oN "$PORTS" | tee -a "$COMBINED" >/dev/null
echo | tee -a "$COMBINED" >/dev/null

# ----- Step 4: Service Enumeration -----
append_section "Step 4: Service Enumeration: nmap -sV $TARGET"
echo "[Step 4] Service Enumeration: nmap -sV $TARGET"
nmap -sV "$TARGET" -oN "$SERVS" | tee -a "$COMBINED" >/dev/null
echo | tee -a "$COMBINED" >/dev/null

# ----- Step 5: OS Detection -----
append_section "Step 5: OS Detection: nmap -O $TARGET"
echo "[Step 5] OS Detection: nmap -O $TARGET"
# Note: -O is often more accurate with sudo
sudo -n true 2>/dev/null || echo "(!) Tip: Run the script with sudo for better -O accuracy." | tee -a "$COMBINED" >/dev/null
nmap -O "$TARGET" -oN "$OSDET" | tee -a "$COMBINED" >/dev/null || true
echo | tee -a "$COMBINED" >/dev/null

# ----- Step 6: Safe NSE Scripts -----
append_section "Step 6: Safe Scripts: nmap --script safe $TARGET"
echo "[Step 6] Safe Scripts: nmap --script safe $TARGET"
nmap --script safe "$TARGET" -oN "$SAFE" | tee -a "$COMBINED" >/dev/null
echo | tee -a "$COMBINED" >/dev/null

# ----- Summary (short) -----
echo "[Summary] Key results overview" | tee "$SUMMARY" >/dev/null
{
  echo "=== Top Ports (from Step 3) ==="
  grep -E '^[0-9]+/tcp' "$PORTS" || true
  echo
  echo "=== Services (from Step 4) ==="
  grep -E '^[0-9]+/tcp' "$SERVS" || true
  echo
  echo "=== OS Guess (from Step 5) ==="
  grep -iE 'os details|running:|agg.*os' "$OSDET" || true
} >> "$SUMMARY"

append_section "Summary Snapshot"
cat "$SUMMARY" | tee -a "$COMBINED" >/dev/null
echo | tee -a "$COMBINED" >/dev/null

echo "✅ Done! Results are in: $OUTDIR"
echo "   - Per step: ${BASENAME}_00..05_*.txt"
echo "   - Summary:  ${BASENAME}_99_summary.txt"
echo "   - Combined: ${BASENAME}_all_steps_combined.txt"
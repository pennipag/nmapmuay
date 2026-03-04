#!/usr/bin/env bash
# scripts_nmap.sh — SAFE, step-by-step Nmap runner (patched + sudo for -sV/-O)
# - บันทึกผลภายใต้: /home/kali3/test_nmap/<subfolder>
# - ถามชื่อโฟลเดอร์ย่อย (ไม่มี -> ถามว่าจะสร้างใหม่ไหม)
# - คง Step 1–6 + Summary แบบอ่านง่าย
# - เพิ่มความทนทาน: trap Ctrl+C + fallback ในสรุป
# - ใช้ sudo อัตโนมัติสำหรับ Step 4 (-sV) และ Step 5 (-O) ผ่านตัวแปร SUDO

set -euo pipefail

# ---------- ตรวจว่า nmap มีหรือไม่ ----------
if ! command -v nmap >/dev/null 2>&1; then
  echo "ERROR: nmap not found. Please install: sudo apt-get install -y nmap"
  exit 1
fi

# ---------- ออปชันบรรทัดคำสั่ง ----------
TARGET=""
SUBNET=""

while (( "$#" )); do
  case "${1:-}" in
    -t|--target)   TARGET="${2:-}"; shift 2;;
    -n|--network)  SUBNET="${2:-}"; shift 2;;
    -h|--help)
      cat <<'EOF'
Usage:
  scripts_nmap.sh -t <target_ip_or_host> [-n <cidr>]

Notes:
  - Results will be saved under: /home/kali3/test_nmap/<your_subfolder>
  - Step 2 (Host Discovery) runs only if -n <cidr> is provided.
  - Run with sudo for better accuracy on -O / some NSE scripts.
EOF
      exit 0
      ;;
    *) echo "Unknown argument: $1"; exit 1;;
  esac
done

# ---------- ตัวช่วยทั่วไป ----------
timestamp() { date +%Y-%m-%dT%H:%M:%S%:z; }
banner() {
  local title="$1"
  echo "============================================================"
  echo "[$(timestamp)] $title"
  echo "============================================================"
}

# ---------- กำหนด root และถามโฟลเดอร์ย่อย ----------
ROOT="/home/kali3/test_nmap"

echo
echo "📁 Root output folder is fixed to: $ROOT"
read -rp "Enter EXISTING subfolder name under root (or type a new name to create): " SUBDIR

# ถ้าไม่พิมพ์ชื่อโฟลเดอร์ ให้ตั้งชื่อดีฟอลต์จากเวลา
if [[ -z "${SUBDIR:-}" ]]; then
  TS=$(date +'%Y%m%d_%H%M%S')
  SUBDIR="lab_${TS}"
  echo "→ No name provided. Using default subfolder: $SUBDIR"
fi

OUTDIR="${ROOT}/${SUBDIR}"

if [[ -d "$OUTDIR" ]]; then
  echo "ℹ️  Using existing folder: $OUTDIR"
else
  read -rp "Folder does not exist. Create it now? [y/N]: " ans
  ans="${ans:-N}"
  if [[ "$ans" =~ ^[Yy]$ ]]; then
    mkdir -p "$OUTDIR"
    echo "✅ Created: $OUTDIR"
  else
    echo "❌ Cancelled (folder not created)."
    exit 1
  fi
fi

# ---------- ตั้งชื่อไฟล์ ----------
TS=$(date +'%Y%m%d_%H%M%S')
BASENAME="nmap_${TARGET:-no_target}_${TS}"

SCOPE="$OUTDIR/${BASENAME}_00_scope.txt"
HOSTS="$OUTDIR/${BASENAME}_01_host_discovery.txt"
PORTS="$OUTDIR/${BASENAME}_02_port_scan.txt"
SERVS="$OUTDIR/${BASENAME}_03_service_enum.txt"
OSDET="$OUTDIR/${BASENAME}_04_os_detection.txt"
SAFE="$OUTDIR/${BASENAME}_05_safe_scripts.txt"
SUMMARY="$OUTDIR/${BASENAME}_99_summary.txt"
COMBINED="$OUTDIR/${BASENAME}_all_steps_combined.txt"
: > "$COMBINED"

# ---------- trap: จัดการ Ctrl+C (SIGINT) ----------
cleanup_on_int() {
  local _combined="${COMBINED:-}"
  echo
  echo "[Cancelled] Scan stopped by user at $(date -Is)" >&2
  if [[ -n "$_combined" ]]; then
    {
      echo "============================================================"
      echo "[$(date -Is)] Scan Cancelled by user (SIGINT)"
      echo "============================================================"
    } >> "$_combined"
  fi
  echo "Partial results (if any) are in: ${OUTDIR:-<unknown_outdir>}" >&2
  exit 130
}
trap cleanup_on_int INT

# ---------- ห่อ sudo แบบยืดหยุ่น ----------
SUDO=""
if [[ $(id -u) -eq 0 ]]; then
  SUDO=""                       # already root
elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
  SUDO="sudo"                   # sudo available (no password prompt right now)
else
  SUDO="sudo"                   # will prompt for password when needed
fi

# ---------- พารามิเตอร์ความสุภาพ/เวลา ----------
SPEED="-T3 --max-retries 2 --host-timeout 60s"

# ---------- Step 1: Scope ----------
{
  banner "Step 1: Define Scope"
  echo "Scope definition"
  echo "Date: $(timestamp)"
  echo "Subnet: ${SUBNET:-N/A}"
  echo "Target: ${TARGET:-N/A}"
  echo "Mode: SAFE (non-intrusive)"
} | tee "$SCOPE"
{
  echo "============================================================"
  echo "[$(date -Is)] Step 1: Define Scope"
  echo "============================================================"
} | tee -a "$COMBINED" >/dev/null
cat "$SCOPE" | tee -a "$COMBINED" >/dev/null
echo | tee -a "$COMBINED" >/dev/null

# ---------- Step 2: Host Discovery (เมื่อระบุ -n) ----------
if [[ -n "${SUBNET:-}" ]]; then
  {
    echo "============================================================"
    echo "[$(date -Is)] Step 2: Host Discovery: nmap -sn $SUBNET"
    echo "============================================================"
  } | tee -a "$COMBINED" >/dev/null
  echo "[Step 2] Host Discovery: nmap -sn $SUBNET"
  nmap -sn $SPEED "$SUBNET" -oN "$HOSTS" | tee -a "$COMBINED" >/dev/null || true
  echo | tee -a "$COMBINED" >/dev/null
fi

# ---------- ถ้าไม่มี TARGET ให้หยุดหลัง Step 1–2 ----------
if [[ -z "${TARGET:-}" ]]; then
  echo "[INFO] No target (-t). Stopping after Step 1–2." | tee -a "$COMBINED" >/dev/null
  echo "Results saved at: $OUTDIR"
  exit 0
fi

# ---------- Step 3: Port Scan ----------
{
  echo "============================================================"
  echo "[$(date -Is)] Step 3: Port Scan: nmap -sT $TARGET"
  echo "============================================================"
} | tee -a "$COMBINED" >/dev/null
echo "[Step 3] Port Scan: nmap -sT $TARGET"
nmap -sT $SPEED "$TARGET" -oN "$PORTS" | tee -a "$COMBINED" >/dev/null || true
echo | tee -a "$COMBINED" >/dev/null

# ---------- Step 4: Service Enumeration (ใช้ sudo อัตโนมัติ) ----------
{
  echo "============================================================"
  echo "[$(date -Is)] Step 4: Service Enumeration: nmap -sV $TARGET"
  echo "============================================================"
} | tee -a "$COMBINED" >/dev/null
echo "[Step 4] Service Enumeration: nmap -sV $TARGET"
${SUDO} nmap -sV $SPEED "$TARGET" -oN "$SERVS" | tee -a "$COMBINED" >/dev/null || true
echo | tee -a "$COMBINED" >/dev/null

# ---------- Step 5: OS Detection (ใช้ sudo อัตโนมัติ) ----------
{
  echo "============================================================"
  echo "[$(date -Is)] Step 5: OS Detection: nmap -O $TARGET"
  echo "============================================================"
} | tee -a "$COMBINED" >/dev/null
echo "[Step 5] OS Detection: nmap -O $TARGET"
echo "(!) Tip: Running with sudo improves -O accuracy." | tee -a "$COMBINED" >/dev/null
${SUDO} nmap -O $SPEED "$TARGET" -oN "$OSDET" | tee -a "$COMBINED" >/dev/null || true
echo | tee -a "$COMBINED" >/dev/null

# ---------- Step 6: Safe NSE Scripts ----------
{
  echo "============================================================"
  echo "[$(date -Is)] Step 6: Safe Scripts: nmap --script safe $TARGET"
  echo "============================================================"
} | tee -a "$COMBINED" >/dev/null
echo "[Step 6] Safe Scripts: nmap --script safe $TARGET"
nmap --script safe $SPEED "$TARGET" -oN "$SAFE" | tee -a "$COMBINED" >/dev/null || true
echo | tee -a "$COMBINED" >/dev/null

# ---------- Summary (มี fallback กัน pattern ต่าง) ----------
echo "[Summary] Key results overview" | tee "$SUMMARY" >/dev/null
{
  echo "=== Top Ports (from Step 3) ==="
  grep -E '^[0-9]+/tcp' "$PORTS" || echo "(no open tcp ports parsed)"
  echo
  echo "=== Services (from Step 4) ==="
  grep -E '^[0-9]+/tcp' "$SERVS" || echo "(no service lines parsed)"
  echo
  echo "=== OS Guess (from Step 5) ==="
  grep -E '^(Running:|OS details:|Aggressive OS guesses:)' "$OSDET" || echo "(no OS guess parsed)"
} >> "$SUMMARY"

{
  echo "============================================================"
  echo "[$(date -Is)] Summary Snapshot"
  echo "============================================================"
} | tee -a "$COMBINED" >/dev/null
cat "$SUMMARY" | tee -a "$COMBINED" >/dev/null
echo | tee -a "$COMBINED" >/dev/null

echo "✅ Done! Results are in: $OUTDIR"
echo " - Per step: ${BASENAME}_00..05_*.txt"
echo " - Summary:  ${BASENAME}_99_summary.txt"
echo " - Combined: ${BASENAME}_all_steps_combined.txt"
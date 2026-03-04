#!/usr/bin/env bash
# scripts_nmap.sh — SAFE, step-by-step Nmap runner (hardened & fixed -oN order)
# - Root output: /home/kali3/nmap/test_nmap/<subfolder>
# - รองรับ: positional target หรือ -t/--target, และ network -n/--network
# - เลือกสแกน: -p (ports), -F (fast), -U (UDP เพิ่ม), -Pn (no ping)
# - เลือก subfolder โดยไม่ถาม: --subdir <name>
# - Step 1–6 ครบ + สรุปผลอ่านง่าย
# - ใช้ sudo อัตโนมัติสำหรับ -sV/-O (แม่นยำกว่า)
# - trap Ctrl+C พร้อมรวมผลที่ทำไปแล้วลงไฟล์ combined

set -euo pipefail

# ---------- ตรวจว่า nmap มีหรือไม่ ----------
if ! command -v nmap >/dev/null 2>&1; then
  echo "ERROR: nmap not found. Please install: sudo apt-get install -y nmap" >&2
  exit 1
fi

SCRIPT_NAME="$(basename "$0")"
ROOT="/home/kali3/nmap/test_nmap"

usage() {
  cat <<EOF
Usage:
  $SCRIPT_NAME [options] [target]

Positional:
  target                  IP หรือ hostname เป้าหมาย (ถ้าไม่ใส่ จะจบหลัง Step 1–2)

Options:
  -t, --target <t>        กำหนด target (ทางเลือกของ positional)
  -n, --network <cidr>    สแกนเครือข่ายแบบ Host Discovery (เช่น 192.168.1.0/24)
  -p, --ports <spec>      ระบุพอร์ต เช่น "22,80,443" หรือ "1-1024"
  -F, --fast              Fast scan (พอร์ตยอดนิยม)
  -U, --udp               สแกน UDP เพิ่ม (คู่กับ TCP)
  -Pn, --no-ping          ข้าม host discovery (ถือว่า host ขึ้น)
  --subdir <name>         โฟลเดอร์ย่อยใต้ $ROOT (ไม่ถาม, สร้างอัตโนมัติถ้าไม่มี)
  --include-broadcast     เปิดใช้สคริปต์ broadcast/external ใน Step 6 (ค่าเริ่มต้น: ปิด)
  --script-timeout <dur>  จำกัดเวลาสคริปต์ Step 6 (เช่น 20s) (default: 20s)
  -h, --help              แสดงวิธีใช้

Notes:
  - ผลลัพธ์จะถูกบันทึกใต้: $ROOT/<your_subfolder>
  - Step 2 (Host Discovery) จะรันต่อเมื่อระบุ -n <cidr>
  - ใช้ sudo จะช่วยให้ -O / บาง NSE scripts แม่นยำขึ้น

ตัวอย่าง:
  $SCRIPT_NAME 172.27.30.29
  $SCRIPT_NAME -t kali3.mshome.net
  $SCRIPT_NAME -n 172.27.30.0/24
  $SCRIPT_NAME -n 172.27.30.0/24 -t 172.27.30.29
  $SCRIPT_NAME -p 22,80 -F -Pn --subdir lab_ssh 172.27.30.29
EOF
}

# ---------- ฟังก์ชันช่วย ----------
timestamp() { date +%Y-%m-%dT%H:%M:%S%:z; }
banner() {
  local title="$1"
  echo "============================================================"
  echo "[$(timestamp)] $title"
  echo "============================================================"
}
is_tty() { [[ -t 0 && -t 1 ]]; } # stdin/out เป็น TTY หรือไม่

# ---------- ค่าปริยาย ----------
TARGET=""
SUBNET=""
PORTS=""
USE_FAST=0
USE_UDP=0
USE_PN=0
SUBDIR=""
INCLUDE_BCAST=0
SCRIPT_TIMEOUT="20s"

# ---------- พาร์สอาร์กิวเมนต์ ----------
while [[ $# -gt 0 ]]; do
  case "$1" in
    -t|--target)        [[ $# -ge 2 ]] || { echo "Error: $1 requires an argument"; usage; exit 1; }
                        TARGET="$2"; shift 2;;
    -n|--network)       [[ $# -ge 2 ]] || { echo "Error: $1 requires an argument"; usage; exit 1; }
                        SUBNET="$2"; shift 2;;
    -p|--ports)         [[ $# -ge 2 ]] || { echo "Error: $1 requires an argument"; usage; exit 1; }
                        PORTS="$2"; shift 2;;
    -F|--fast)          USE_FAST=1; shift;;
    -U|--udp)           USE_UDP=1; shift;;
    -Pn|--no-ping)      USE_PN=1; shift;;
    --subdir)           [[ $# -ge 2 ]] || { echo "Error: $1 requires an argument"; usage; exit 1; }
                        SUBDIR="$2"; shift 2;;
    --include-broadcast)INCLUDE_BCAST=1; shift;;
    --script-timeout)   [[ $# -ge 2 ]] || { echo "Error: $1 requires an argument"; usage; exit 1; }
                        SCRIPT_TIMEOUT="$2"; shift 2;;
    -h|--help)          usage; exit 0;;
    --)                 shift; break;;
    -*)
      echo "Unknown option: $1" >&2; usage; exit 1;;
    *)
      # positional target (รับเฉพาะตัวแรก)
      if [[ -z "$TARGET" ]]; then
        TARGET="$1"; shift
      else
        echo "Unexpected argument: $1" >&2; usage; exit 1
      fi
      ;;
  esac
done

# ---------- เตรียมโฟลเดอร์ ----------
mkdir -p "$ROOT"

if [[ -z "${SUBDIR:-}" ]]; then
  if is_tty; then
    echo
    echo "📁 Root output folder is fixed to: $ROOT"
    read -rp "Enter EXISTING subfolder name under root (or type a new name to create): " SUBDIR
    if [[ -z "${SUBDIR:-}" ]]; then
      TS_DEF=$(date +'%Y%m%d_%H%M%S')
      SUBDIR="lab_${TS_DEF}"
      echo "→ No name provided. Using default subfolder: $SUBDIR"
    fi
  else
    TS_DEF=$(date +'%Y%m%d_%H%M%S')
    SUBDIR="lab_${TS_DEF}"
    echo "→ Non-interactive. Using default subfolder: $SUBDIR"
  fi
fi

OUTDIR="${ROOT}/${SUBDIR}"
if [[ -d "$OUTDIR" ]]; then
  echo "ℹ️  Using existing folder: $OUTDIR"
else
  if is_tty; then
    read -rp "Folder does not exist. Create it now? [y/N]: " ans
    ans="${ans:-N}"
    if [[ "$ans" =~ ^[Yy]$ ]]; then
      mkdir -p "$OUTDIR"
      echo "✅ Created: $OUTDIR"
    else
      echo "❌ Cancelled (folder not created)." >&2
      exit 1
    fi
  else
    mkdir -p "$OUTDIR"
    echo "✅ Created (non-interactive): $OUTDIR"
  fi
fi

# ---------- ตั้งชื่อไฟล์ ----------
TS=$(date +'%Y%m%d_%H%M%S')
SANITIZED_TARGET="${TARGET//\//_}"
BASENAME="nmap_${SANITIZED_TARGET:-no_target}_${TS}"

SCOPE="$OUTDIR/${BASENAME}_00_scope.txt"
HOSTS="$OUTDIR/${BASENAME}_01_host_discovery.txt"
PORTS_F="$OUTDIR/${BASENAME}_02_port_scan.txt"
SERVS="$OUTDIR/${BASENAME}_03_service_enum.txt"
OSDET="$OUTDIR/${BASENAME}_04_os_detection.txt"
SAFE="$OUTDIR/${BASENAME}_05_safe_scripts.txt"
SUMMARY="$OUTDIR/${BASENAME}_99_summary.txt"
COMBINED="$OUTDIR/${BASENAME}_all_steps_combined.txt"
: > "$COMBINED"

# ---------- trap: จัดการ Ctrl+C ----------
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
  SUDO="sudo"                   # sudo available (no prompt)
else
  SUDO="sudo"                   # will prompt when needed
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
  nmap -sn $SPEED -oN "$HOSTS" -- "$SUBNET" | tee -a "$COMBINED" >/dev/null || true
  echo | tee -a "$COMBINED" >/dev/null
fi

# ---------- ถ้าไม่มี TARGET ให้หยุดหลัง Step 1–2 ----------
if [[ -z "${TARGET:-}" ]]; then
  echo "[INFO] No target (-t or positional). Stopping after Step 1–2." | tee -a "$COMBINED" >/dev/null
  echo "Results saved at: $OUTDIR"
  exit 0
fi

# ---------- Step 3: Port Scan ----------
if [[ -n "$SUDO" ]]; then
  SCAN3="-sS"    # SYN scan (require root) — เร็ว/เงียบกว่า
else
  SCAN3="-sT"    # TCP connect() — ใช้ได้ทุก user
fi

declare -a NMAP3_ARGS
NMAP3_ARGS+=("$SCAN3")
[[ $USE_FAST -eq 1 ]] && NMAP3_ARGS+=("-F")
[[ $USE_PN  -eq 1 ]] && NMAP3_ARGS+=("-Pn")
[[ -n "$PORTS" ]] && NMAP3_ARGS+=("-p" "$PORTS")
[[ $USE_UDP -eq 1 ]] && NMAP3_ARGS+=("-sU")

{
  echo "============================================================"
  echo "[$(date -Is)] Step 3: Port Scan: nmap ${NMAP3_ARGS[*]} $TARGET"
  echo "============================================================"
} | tee -a "$COMBINED" >/dev/null
echo "[Step 3] Port Scan: nmap ${NMAP3_ARGS[*]} $TARGET"
nmap "${NMAP3_ARGS[@]}" $SPEED -oN "$PORTS_F" -- "$TARGET" | tee -a "$COMBINED" >/dev/null || true
echo | tee -a "$COMBINED" >/dev/null

# ---------- Step 4: Service Enumeration ----------
{
  echo "============================================================"
  echo "[$(date -Is)] Step 4: Service Enumeration: nmap -sV $TARGET"
  echo "============================================================"
} | tee -a "$COMBINED" >/dev/null
echo "[Step 4] Service Enumeration: nmap -sV $TARGET"
${SUDO} nmap -sV $SPEED -oN "$SERVS" -- "$TARGET" | tee -a "$COMBINED" >/dev/null || true
echo | tee -a "$COMBINED" >/dev/null

# ---------- Step 5: OS Detection ----------
{
  echo "============================================================"
  echo "[$(date -Is)] Step 5: OS Detection: nmap -O $TARGET"
  echo "============================================================"
} | tee -a "$COMBINED" >/dev/null
echo "[Step 5] OS Detection: nmap -O $TARGET"
echo "(!) Tip: Running with sudo improves -O accuracy." | tee -a "$COMBINED" >/dev/null
${SUDO} nmap -O $SPEED -oN "$OSDET" -- "$TARGET" | tee -a "$COMBINED" >/dev/null || true
echo | tee -a "$COMBINED" >/dev/null

# ---------- Step 6: Safe NSE Scripts ----------
declare -a NMAP6_ARGS
if [[ $INCLUDE_BCAST -eq 1 ]]; then
  # รวม broadcast/external (อาจมี noise)
  NMAP6_ARGS+=(--script "safe")
else
  # โฟกัสที่ target เท่านั้น เพื่อลด noise
  NMAP6_ARGS+=(--script "safe and not broadcast and not external")
fi
NMAP6_ARGS+=(--script-timeout "$SCRIPT_TIMEOUT")

{
  echo "============================================================"
  echo "[$(date -Is)] Step 6: Safe Scripts: nmap ${NMAP6_ARGS[*]} $TARGET"
  echo "============================================================"
} | tee -a "$COMBINED" >/dev/null
echo "[Step 6] Safe Scripts: nmap ${NMAP6_ARGS[*]} $TARGET"
nmap "${NMAP6_ARGS[@]}" $SPEED -oN "$SAFE" -- "$TARGET" | tee -a "$COMBINED" >/dev/null || true
echo | tee -a "$COMBINED" >/dev/null

# ---------- Summary ----------
echo "[Summary] Key results overview" | tee "$SUMMARY" >/dev/null
{
  echo "=== Hostnames (from Step 4) ==="
  grep -E '^Nmap scan report for ' "$SERVS" | sed 's/^Nmap scan report for //g' || echo "(no hostnames parsed)"
  echo
  echo "=== Top Ports (from Step 3) ==="
  grep -E '^[0-9]+/(tcp|udp)' "$PORTS_F" || echo "(no open ports parsed)"
  echo
  echo "=== Services (from Step 4) ==="
  grep -E '^[0-9]+/(tcp|udp)' "$SERVS" || echo "(no service lines parsed)"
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

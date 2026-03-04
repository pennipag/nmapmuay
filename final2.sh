#!/usr/bin/env bash
# final2.sh — SAFE Nmap runner (NO Host Discovery; renumbered steps)
# - Output root: /home/kali3/nmap/test_nmap/<subfolder>
# - Run once: final2.sh <target>  → สแกนครบ 00,01,02,03,04 + 99 + combined
# - ตัด Step 2 (Host Discovery) ออกถาวร และไม่รองรับ -n/--network
# - รองรับ: -p/--ports, -F, -U, -Pn, --subdir, --include-broadcast, --script-timeout, --deep-safe
# - ปรับ Step 04 ให้ “เสถียร”: ยิงเป็นโปรไฟล์ย่อย (SSH-only, RDP-only) และปลายทาง safe-all (ถ้าล้มก็ไม่กระทบผลก่อนหน้า)

set -euo pipefail

# ---------- Require ----------
if ! command -v nmap >/dev/null 2>&1; then
  echo "ERROR: nmap not found. Install: sudo apt-get install -y nmap" >&2
  exit 1
fi

SCRIPT_NAME="$(basename "$0")"
ROOT="/home/kali3/nmap/test_nmap"

usage() {
  cat <<'EOF'
Usage:
  final2.sh [options] [target]

Positional:
  target                  IP/hostname เป้าหมาย (ถ้าไม่ใส่ จะจบหลัง Scope)

Options:
  -t, --target <t>        กำหนด target (แทน positional)
  -p, --ports <spec>      ระบุพอร์ต เช่น "22,80,443" หรือ "1-1024"
  -F, --fast              Fast scan (พอร์ตยอดนิยม)
  -U, --udp               เพิ่ม UDP scan
  -Pn, --no-ping          ข้าม ping (ถือว่า host ขึ้น)
  --subdir <name>         ตั้งชื่อโฟลเดอร์ผลลัพธ์ (ใต้ /home/kali3/nmap/test_nmap)
  --include-broadcast     รวมสคริปต์ broadcast/external ใน Step 04 (NSE safe)
  --script-timeout <dur>  จำกัดเวลา NSE script (default: 60s; เช่น 60s/90s/2m)
  --deep-safe             โหมด Safe แบบเจาะลึก (เพิ่ม -sV ให้ Step 04 และใช้สคริปต์ SSH/RDP เสริม)
  -h, --help              แสดงวิธีใช้

Notes:
  - เวอร์ชันนี้ “ไม่มี Step 2 (Host Discovery)” และไม่รองรับ -n/--network
  - ไฟล์ผลลัพธ์: 00_scope, 01_port_scan, 02_service_enum, 03_os_detection, 04_safe_scripts, 99_summary, all_steps_combined
EOF
}

# ---------- Helpers ----------
timestamp() { date +%Y-%m-%dT%H:%M:%S%:z; }
banner() { echo "============================================================"; echo "[$(timestamp)] $1"; echo "============================================================"; }
is_tty() { [[ -t 0 && -t 1 ]]; }

# ---------- Defaults ----------
TARGET=""
PORTS=""
USE_FAST=0
USE_UDP=0
USE_PN=0
SUBDIR=""
INCLUDE_BCAST=0
SCRIPT_TIMEOUT="60s"   # default 60s (จากเดิม 20s) เพื่อให้ NSE มีเวลาพอ
DEEP_SAFE=0

# ---------- Parse args ----------
while [[ $# -gt 0 ]]; do
  case "$1" in
    -t|--target)        TARGET="${2:?}"; shift 2;;
    -p|--ports)         PORTS="${2:?}"; shift 2;;
    -F|--fast)          USE_FAST=1; shift;;
    -U|--udp)           USE_UDP=1; shift;;
    -Pn|--no-ping)      USE_PN=1; shift;;
    --subdir)           SUBDIR="${2:?}"; shift 2;;
    --include-broadcast)INCLUDE_BCAST=1; shift;;
    --script-timeout)   SCRIPT_TIMEOUT="${2:?}"; shift 2;;
    --deep-safe)        DEEP_SAFE=1; shift;;
    -h|--help)          usage; exit 0;;
    -n|--network)       echo "ERROR: -n/--network is not supported in this version (Step 2 removed)." >&2; exit 2;;
    --)                 shift; break;;
    -*)
      echo "Unknown option: $1" >&2; usage; exit 1;;
    *)
      if [[ -z "$TARGET" ]]; then TARGET="$1"; shift; else echo "Unexpected arg: $1" >&2; usage; exit 1; fi;;
  esac
done

# ---------- Prepare OUTDIR ----------
mkdir -p "$ROOT"
if [[ -z "${SUBDIR:-}" ]]; then
  if is_tty; then
    echo; echo "📁 Output root: $ROOT"
    read -rp "Enter subfolder name (leave blank for auto): " SUBDIR
    if [[ -z "${SUBDIR:-}" ]]; then SUBDIR="lab_$(date +'%Y%m%d_%H%M%S')"; echo "→ Using: $SUBDIR"; fi
  else
    SUBDIR="lab_$(date +'%Y%m%d_%H%M%S')"; echo "→ Non-interactive: using $SUBDIR"
  fi
fi
OUTDIR="${ROOT}/${SUBDIR}"
mkdir -p "$OUTDIR"

# ---------- Filenames ----------
TS=$(date +'%Y%m%d_%H%M%S')
SANITIZED_TARGET="${TARGET//\//_}"
BASENAME="nmap_${SANITIZED_TARGET:-no_target}_${TS}"

SCOPE="$OUTDIR/${BASENAME}_00_scope.txt"
PORTS_F="$OUTDIR/${BASENAME}_01_port_scan.txt"
SERVS="$OUTDIR/${BASENAME}_02_service_enum.txt"
OSDET="$OUTDIR/${BASENAME}_03_os_detection.txt"
SAFE="$OUTDIR/${BASENAME}_04_safe_scripts.txt"
SUMMARY="$OUTDIR/${BASENAME}_99_summary.txt"
COMBINED="$OUTDIR/${BASENAME}_all_steps_combined.txt"
: > "$COMBINED"

# ---------- Trap Ctrl+C ----------
trap '{
  echo; echo "[Cancelled] $(date -Is)" >&2
  { echo "============================================================"; echo "[$(date -Is)] Scan Cancelled (SIGINT)"; echo "============================================================"; } >> "$COMBINED"
  echo "Partial results in: $OUTDIR" >&2; exit 130; }' INT

# ---------- sudo wrapper ----------
SUDO=""
if [[ $(id -u) -ne 0 ]]; then SUDO="sudo"; fi

# ---------- Timing/Safety ----------
SPEED="-T3 --max-retries 2 --host-timeout 60s"

# ---------- Step 00: Scope ----------
{
  banner "Step 00: Define Scope"
  echo "Date: $(timestamp)"
  echo "Target: ${TARGET:-N/A}"
  echo "Ports: ${PORTS:-(default)}"
  echo "Fast: $([[ $USE_FAST -eq 1 ]] && echo yes || echo no)"
  echo "UDP: $([[ $USE_UDP -eq 1 ]] && echo yes || echo no)"
  echo "No-ping (-Pn): $([[ $USE_PN -eq 1 ]] && echo yes || echo no)"
  echo "Include broadcast: $([[ $INCLUDE_BCAST -eq 1 ]] && echo yes || echo no)"
  echo "Script timeout: ${SCRIPT_TIMEOUT}"
  echo "Deep-safe: $([[ $DEEP_SAFE -eq 1 ]] && echo yes || echo no)"
  echo "Mode: SAFE (non-intrusive)"
} | tee "$SCOPE" >/dev/null
cat "$SCOPE" >> "$COMBINED"; echo >> "$COMBINED"

# ---------- If no TARGET, stop after scope ----------
if [[ -z "${TARGET:-}" ]]; then
  echo "[INFO] No target provided. Stopping after Step 00." | tee -a "$COMBINED" >/dev/null
  echo "Results: $OUTDIR"; exit 0
fi

# ---------- Step 01: Port Scan ----------
SCAN3="-sT"; [[ -z "$SUDO" ]] || SCAN3="-sS"
declare -a NMAP3_ARGS; NMAP3_ARGS+=("$SCAN3")
[[ $USE_FAST -eq 1 ]] && NMAP3_ARGS+=("-F")
[[ $USE_PN  -eq 1 ]] && NMAP3_ARGS+=("-Pn")
[[ -n "$PORTS" ]] && NMAP3_ARGS+=("-p" "$PORTS")
[[ $USE_UDP -eq 1 ]] && NMAP3_ARGS+=("-sU")

{
  echo "============================================================"
  echo "[$(date -Is)] Step 01: Port Scan: nmap ${NMAP3_ARGS[*]} $TARGET"
  echo "============================================================"
} >> "$COMBINED"
echo "[Step 01] Port Scan: nmap ${NMAP3_ARGS[*]} $TARGET"
nmap "${NMAP3_ARGS[@]}" $SPEED -oN "$PORTS_F" -- "$TARGET" 2>&1 | tee -a "$COMBINED" >/dev/null || true
echo >> "$COMBINED"

# ---------- Step 02: Service Enumeration ----------
{
  echo "============================================================"
  echo "[$(date -Is)] Step 02: Service Enumeration: nmap -sV $TARGET"
  echo "============================================================"
} >> "$COMBINED"
echo "[Step 02] Service Enumeration: nmap -sV $TARGET"
$SUDO nmap -sV $SPEED -oN "$SERVS" -- "$TARGET" 2>&1 | tee -a "$COMBINED" >/dev/null || true
echo >> "$COMBINED"

# ---------- Step 03: OS Detection ----------
{
  echo "============================================================"
  echo "[$(date -Is)] Step 03: OS Detection: nmap -O $TARGET"
  echo "============================================================"
} >> "$COMBINED"
echo "[Step 03] OS Detection: nmap -O $TARGET"
echo "(!) Tip: Running with sudo improves -O accuracy." | tee -a "$COMBINED" >/dev/null
$SUDO nmap -O $SPEED -oN "$OSDET" -- "$TARGET" 2>&1 | tee -a "$COMBINED" >/dev/null || true
echo >> "$COMBINED"

# ---------- Step 04: Safe NSE Scripts (stable, per-profile) ----------
# 1) สร้างลิสต์พอร์ตที่ 'open' จาก Step 01 (fallback: 22,3389,80,443)
OPEN_PORTS_CSV=""
if [[ -s "$PORTS_F" ]]; then
  OPEN_PORTS_CSV="$(awk '/^[0-9]+\/(tcp|udp)[[:space:]]+open/ {split($1,p,"/"); print p[1]}' "$PORTS_F" | paste -sd, -)"
fi
[[ -z "$OPEN_PORTS_CSV" ]] && OPEN_PORTS_CSV="22,3389,80,443"

# 2) โปรไฟล์สคริปต์ที่เสถียร (จากผลทดสอบของคุณ)
SSH_PORTS="22"
SSH_SCRIPTS="ssh-hostkey,ssh2-enum-algos"

RDP_PORTS="3389"
RDP_SCRIPTS="rdp-ntlm-info,rdp-enum-encryption"

SAFE_ALL_PORTS="$OPEN_PORTS_CSV"
SAFE_ALL_SCRIPTS="safe and not broadcast and not external"
[[ ${INCLUDE_BCAST:-0} -eq 1 ]] && SAFE_ALL_SCRIPTS="safe"

# 3) ฟังก์ชันยิง nmap ทีละโปรไฟล์ (เก็บ stdout+stderr ลง COMBINED และต่อไฟล์ SAFE)
run_nse_profile() {
  local title="$1" ports="$2" scripts="$3"
  local extra=()
  [[ ${DEEP_SAFE:-0} -eq 1 ]] && extra+=(-sV)

  {
    echo "============================================================"
    echo "[$(date -Is)] Step 04 ($title): nmap -p ${ports} --script \"${scripts}\" --script-timeout ${SCRIPT_TIMEOUT} ${extra[*]} $TARGET"
    echo "============================================================"
  } >> "$COMBINED"

  echo "[Step 04] ($title) running..."
  if ! $SUDO nmap -p "${ports}" "${extra[@]}" \
        --script "${scripts}" --script-timeout "${SCRIPT_TIMEOUT}" \
        $SPEED -oN "$SAFE" --append-output -- "$TARGET" \
        2>&1 | tee -a "$COMBINED" >/dev/null; then
    echo "[WARN] Step 04 ($title) failed (see logs above)" | tee -a "$COMBINED" >/dev/null
    return 1
  fi
  echo >> "$COMBINED"
  return 0
}

# 4) ยิงทีละโปรไฟล์ (กันล้มทั้งก้อน)
run_nse_profile "SSH-only" "$SSH_PORTS" "$SSH_SCRIPTS" || true
run_nse_profile "RDP-only" "$RDP_PORTS" "$RDP_SCRIPTS" || true

# 5) (ทางเลือก) ยิงชุด safe-all ปิดท้าย — ถ้าล้มก็ไม่เป็นไร
run_nse_profile "SAFE-all" "$SAFE_ALL_PORTS" "$SAFE_ALL_SCRIPTS" || true
echo >> "$COMBINED"

# ---------- Summary ----------
echo "[Summary] Key results overview" | tee "$SUMMARY" >/dev/null
{
  echo "=== Hostnames (from Step 02) ==="
  grep -E '^Nmap scan report for ' "$SERVS" | sed 's/^Nmap scan report for //g' || echo "(no hostnames parsed)"
  echo
  echo "=== Top/Open Ports (from Step 01) ==="
  grep -E '^[0-9]+/(tcp|udp)[[:space:]]+open' "$PORTS_F" || echo "(no open ports parsed)"
  echo
  echo "=== Services (from Step 02) ==="
  grep -E '^[0-9]+/(tcp|udp)' "$SERVS" || echo "(no service lines parsed)"
  echo
  echo "=== OS Guess (from Step 03) ==="
  grep -E '^(Running:|OS details:|Aggressive OS guesses:|Device type:)' "$OSDET" || echo "(no OS guess parsed)"
} >> "$SUMMARY"

{
  echo "============================================================"
  echo "[$(date -Is)] Summary Snapshot"
  echo "============================================================"
} >> "$COMBINED"
cat "$SUMMARY" >> "$COMBINED"; echo >> "$COMBINED"

echo "✅ Done! Results are in: $OUTDIR"
echo " - Per step: ${BASENAME}_00_scope.txt"
echo "             ${BASENAME}_01_port_scan.txt"
echo "             ${BASENAME}_02_service_enum.txt"
echo "             ${BASENAME}_03_os_detection.txt"
echo "             ${BASENAME}_04_safe_scripts.txt"
echo " - Summary:  ${BASENAME}_99_summary.txt"
echo " - Combined: ${BASENAME}_all_steps_combined.txt"

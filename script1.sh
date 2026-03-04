#!/usr/bin/env bash
# Safe Nmap one-shot runner (Interactive filename)
# - ถามชื่อไฟล์/โฟลเดอร์ที่ต้องการบันทึกเองได้
# Usage (2 แบบ):
#   1) โหมดโต้ตอบเต็ม: ./run_nmap_safe_interactive.sh
#   2) ส่งค่าเครือข่าย: ./run_nmap_safe_interactive.sh <SUBNET/CIDR> <TARGET_IP>
#      แล้วจะถามเฉพาะชื่อไฟล์
set -euo pipefail

# ----- ตรวจว่า nmap มีหรือยัง -----
if ! command -v nmap >/dev/null 2>&1; then
  echo "ไม่พบคำสั่ง nmap ในระบบ กรุณาติดตั้งก่อน (เช่น sudo apt install nmap)"
  exit 1
fi

# ----- รับค่า SUBNET / TARGET -----
SUBNET="${1:-}"
TARGET="${2:-}"

read_subnet_target() {
  # ขอ SUBNET
  while [[ -z "${SUBNET}" ]]; do
    read -rp "กรอก SUBNET/CIDR (เช่น 192.168.1.0/24): " SUBNET
  done
  # ขอ TARGET
  while [[ -z "${TARGET}" ]]; do
    read -rp "กรอก TARGET IP (เช่น 192.168.1.10): " TARGET
  done
}

# ถ้าไม่ได้ส่งมาเป็นอาร์กิวเมนต์ ให้ถามแบบ interactive
if [[ -z "${SUBNET}" || -z "${TARGET}" ]]; then
  read_subnet_target
fi

# ตรวจรูปแบบคร่าว ๆ
if ! [[ "$SUBNET" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/.+ ]]; then
  echo "รูปแบบ SUBNET ไม่ถูกต้อง (ตัวอย่างที่ถูก: 192.168.1.0/24)"
  exit 1
fi
if ! [[ "$TARGET" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "รูปแบบ TARGET IP ไม่ถูกต้อง (ตัวอย่างที่ถูก: 192.168.1.10)"
  exit 1
fi

# ----- รับชื่อไฟล์ฐาน (basename) จากผู้ใช้ -----
# สคริปต์จะสร้างโฟลเดอร์ชื่อเดียวกับ basename และเขียนไฟล์ .txt ลงในนั้น
TS="$(date +'%Y%m%d_%H%M%S')"
DEFAULT_BASENAME="nmap_${TARGET}_${TS}"
read -rp "ตั้งชื่อไฟล์ฐาน (ไม่ต้องมี .txt) เช่น 'pentest_lab1' (กด Enter เพื่อใช้ค่าเริ่มต้น: ${DEFAULT_BASENAME}): " BASENAME
BASENAME="${BASENAME:-$DEFAULT_BASENAME}"

OUTDIR="$BASENAME"
mkdir -p "$OUTDIR"

echo "==> โฟลเดอร์ผลลัพธ์: $OUTDIR"
echo "==> Subnet: $SUBNET | Target: $TARGET"
echo "==> Basename: $BASENAME"
echo

# ไฟล์ออกหลัก
SCOPE="$OUTDIR/${BASENAME}_00_scope.txt"
HOSTS="$OUTDIR/${BASENAME}_01_host_discovery.txt"
PORTS="$OUTDIR/${BASENAME}_02_port_scan.txt"
SERVS="$OUTDIR/${BASENAME}_03_service_enum.txt"
OSDET="$OUTDIR/${BASENAME}_04_os_detection.txt"
SAFE="$OUTDIR/${BASENAME}_05_safe_scripts.txt"
SUMMARY="$OUTDIR/${BASENAME}_99_summary.txt"
COMBINED="$OUTDIR/${BASENAME}_all_steps_combined.txt"
touch "$COMBINED"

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
sudo -n true 2>/dev/null || echo "(!) แนะนำให้รันสคริปต์ด้วย sudo เพื่อความแม่นยำของ -O" | tee -a "$COMBINED" >/dev/null
nmap -O "$TARGET" -oN "$OSDET" | tee -a "$COMBINED" >/dev/null || true
echo | tee -a "$COMBINED" >/dev/null

# ----- Step 6: Safe NSE Scripts -----
append_section "Step 6: Safe Scripts: nmap --script safe $TARGET"
echo "[Step 6] Safe Scripts: nmap --script safe $TARGET"
nmap --script safe "$TARGET" -oN "$SAFE" | tee -a "$COMBINED" >/dev/null
echo | tee -a "$COMBINED" >/dev/null

# ----- Summary (สรุปย่อ) -----
echo "[Summary] สรุปรวมผลลัพธ์ที่สำคัญ" | tee "$SUMMARY" >/dev/null
{
  echo "=== Top Ports (จาก Step 3) ==="
  grep -E '^[0-9]+/tcp' "$PORTS" || true
  echo
  echo "=== Services (จาก Step 4) ==="
  grep -E '^[0-9]+/tcp' "$SERVS" || true
  echo
  echo "=== OS Guess (จาก Step 5) ==="
  grep -iE 'os details|running:|agg.*os' "$OSDET" || true
} >> "$SUMMARY"

append_section "Summary Snapshot"
cat "$SUMMARY" | tee -a "$COMBINED" >/dev/null
echo | tee -a "$COMBINED" >/dev/null

echo "✅ เสร็จสิ้น! ผลลัพธ์อยู่ในโฟลเดอร์: $OUTDIR"
echo "   - รายสเต็ป: ${BASENAME}_00..05_*.txt"
echo "   - สรุป:     ${BASENAME}_99_summary.txt"
echo "   - ไฟล์รวม:  ${BASENAME}_all_steps_combined.txt"
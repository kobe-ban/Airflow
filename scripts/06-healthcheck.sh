#!/usr/bin/env bash
# =============================================================================
# สคริปต์ที่ 6: Health Check & Monitoring
# =============================================================================
#
# คำอธิบาย:
#   สคริปต์นี้ตรวจสอบสุขภาพของระบบทั้งหมด:
#   - ตรวจ PostgreSQL status และ connection
#   - ตรวจ Airflow services (webserver, scheduler, triggerer)
#   - ตรวจ disk space, memory, CPU
#   - ตรวจ Airflow Web UI response
#   - ตรวจ database connectivity จาก Airflow
#
#   ใช้สคริปต์นี้ได้ทุกเมื่อเพื่อตรวจสอบระบบ
#   สามารถตั้ง cron job ให้รันอัตโนมัติได้
#
# วิธีใช้:
#   sudo bash 06-healthcheck.sh
#
# =============================================================================

set -uo pipefail

# ------------------------------------------
# โหลดค่าจาก .env
# ------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${SCRIPT_DIR}/.env"

if [ ! -f "${ENV_FILE}" ]; then
    echo "ERROR: ไม่พบไฟล์ ${ENV_FILE}"
    echo "กรุณา copy .env.example เป็น .env แล้วแก้ไขค่าก่อนรัน:"
    echo "  cp ${SCRIPT_DIR}/.env.example ${ENV_FILE}"
    exit 1
fi

set -a
source "${ENV_FILE}"
set +a

# สี สำหรับ output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

PASS=0
FAIL=0
WARN=0

check_pass() {
    echo -e "  ${GREEN}[PASS]${NC} $1"
    ((PASS++))
}

check_fail() {
    echo -e "  ${RED}[FAIL]${NC} $1"
    ((FAIL++))
}

check_warn() {
    echo -e "  ${YELLOW}[WARN]${NC} $1"
    ((WARN++))
}

echo "============================================"
echo "  Airflow Production Health Check"
echo "  $(date '+%Y-%m-%d %H:%M:%S')"
echo "============================================"
echo ""

# ------------------------------------------
# 1. ตรวจ System Resources
# ------------------------------------------
# ตรวจ CPU, RAM, Disk เพื่อให้แน่ใจว่าระบบมี resource เพียงพอ
echo "--- System Resources ---"

# CPU load
LOAD=$(cat /proc/loadavg | awk '{print $1}')
CORES=$(nproc)
if (( $(echo "${LOAD} < ${CORES}" | bc -l) )); then
    check_pass "CPU Load: ${LOAD} (${CORES} cores)"
else
    check_warn "CPU Load: ${LOAD} (${CORES} cores) - สูง!"
fi

# Memory
MEM_TOTAL=$(free -m | awk '/^Mem:/{print $2}')
MEM_USED=$(free -m | awk '/^Mem:/{print $3}')
MEM_PCT=$((MEM_USED * 100 / MEM_TOTAL))
if [ "${MEM_PCT}" -lt 85 ]; then
    check_pass "Memory: ${MEM_USED}MB / ${MEM_TOTAL}MB (${MEM_PCT}%)"
else
    check_warn "Memory: ${MEM_USED}MB / ${MEM_TOTAL}MB (${MEM_PCT}%) - สูง!"
fi

# Disk space (root partition)
DISK_PCT=$(df / | awk 'NR==2{print $5}' | tr -d '%')
if [ "${DISK_PCT}" -lt 80 ]; then
    check_pass "Disk Usage: ${DISK_PCT}%"
elif [ "${DISK_PCT}" -lt 90 ]; then
    check_warn "Disk Usage: ${DISK_PCT}% - ใกล้เต็ม!"
else
    check_fail "Disk Usage: ${DISK_PCT}% - วิกฤต!"
fi

# Airflow logs size
if [ -d "${AIRFLOW_LOGS_FOLDER}" ]; then
    LOG_SIZE=$(du -sh "${AIRFLOW_LOGS_FOLDER}" 2>/dev/null | awk '{print $1}')
    echo "  [INFO] Airflow logs size: ${LOG_SIZE}"
fi

echo ""

# ------------------------------------------
# 2. ตรวจ PostgreSQL
# ------------------------------------------
# ตรวจว่า PostgreSQL service ทำงานอยู่และ connect ได้
echo "--- PostgreSQL 17 ---"

# Service status
if systemctl is-active --quiet postgresql; then
    check_pass "PostgreSQL service is running"
else
    check_fail "PostgreSQL service is NOT running"
fi

# Connection test
if sudo -u postgres psql -c "SELECT 1;" &>/dev/null; then
    check_pass "PostgreSQL accepts connections"
else
    check_fail "PostgreSQL does NOT accept connections"
fi

# Database exists
if sudo -u postgres psql -lqt | cut -d \| -f 1 | grep -qw "${AIRFLOW_DB_NAME}"; then
    check_pass "Database '${AIRFLOW_DB_NAME}' exists"
else
    check_fail "Database '${AIRFLOW_DB_NAME}' NOT found"
fi

# Active connections
ACTIVE_CONN=$(sudo -u postgres psql -t -c \
    "SELECT count(*) FROM pg_stat_activity WHERE datname = '${AIRFLOW_DB_NAME}';" 2>/dev/null | tr -d ' ')
if [ -n "${ACTIVE_CONN}" ]; then
    echo "  [INFO] Active connections to ${AIRFLOW_DB_NAME}: ${ACTIVE_CONN}"
fi

echo ""

# ------------------------------------------
# 3. ตรวจ Airflow Services
# ------------------------------------------
# ตรวจว่า Airflow components ทั้ง 3 ตัวทำงานอยู่
echo "--- Airflow Services ---"

for SERVICE in airflow-webserver airflow-scheduler airflow-triggerer; do
    if systemctl is-active --quiet "${SERVICE}"; then
        check_pass "${SERVICE} is running"
    else
        check_fail "${SERVICE} is NOT running"
    fi

    # ตรวจว่า service มี restart ผิดปกติหรือไม่
    RESTART_COUNT=$(systemctl show "${SERVICE}" -p NRestarts --value 2>/dev/null)
    if [ -n "${RESTART_COUNT}" ] && [ "${RESTART_COUNT}" -gt 0 ]; then
        check_warn "${SERVICE} has restarted ${RESTART_COUNT} time(s)"
    fi
done

echo ""

# ------------------------------------------
# 4. ตรวจ Airflow Web UI
# ------------------------------------------
# ส่ง HTTP request ไปที่ webserver เพื่อตรวจว่าตอบสนองได้
echo "--- Airflow Web UI ---"

HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:${AIRFLOW_WEBSERVER_PORT}/health" 2>/dev/null || echo "000")
if [ "${HTTP_CODE}" = "200" ]; then
    check_pass "Web UI health endpoint responds (HTTP ${HTTP_CODE})"
elif [ "${HTTP_CODE}" = "302" ] || [ "${HTTP_CODE}" = "401" ]; then
    check_pass "Web UI responds (HTTP ${HTTP_CODE} - auth redirect)"
else
    check_fail "Web UI not responding (HTTP ${HTTP_CODE})"
fi

echo ""

# ------------------------------------------
# 5. ตรวจ Airflow Database Connectivity
# ------------------------------------------
# ใช้ airflow CLI ตรวจว่า connect database ได้
echo "--- Airflow Database ---"

if sudo -u "${AIRFLOW_USER}" bash -c "
    source ${AIRFLOW_HOME_DIR}/.env
    export AIRFLOW_HOME=${AIRFLOW_HOME}
    ${VENV_PATH}/bin/airflow db check
" &>/dev/null; then
    check_pass "Airflow can connect to database"
else
    check_fail "Airflow CANNOT connect to database"
fi

echo ""

# ------------------------------------------
# 6. ตรวจ DAGs
# ------------------------------------------
# ตรวจว่ามี DAGs และไม่มี import errors
echo "--- Airflow DAGs ---"

DAG_COUNT=$(find "${AIRFLOW_DAGS_FOLDER}" -name "*.py" -not -name "__*" 2>/dev/null | wc -l)
echo "  [INFO] DAG files found: ${DAG_COUNT}"

# ตรวจ import errors
IMPORT_ERRORS=$(sudo -u "${AIRFLOW_USER}" bash -c "
    source ${AIRFLOW_HOME_DIR}/.env
    export AIRFLOW_HOME=${AIRFLOW_HOME}
    ${VENV_PATH}/bin/airflow dags list-import-errors 2>/dev/null
" | grep -c "ERROR" 2>/dev/null || echo "0")

if [ "${IMPORT_ERRORS}" = "0" ]; then
    check_pass "No DAG import errors"
else
    check_warn "Found ${IMPORT_ERRORS} DAG import error(s)"
fi

echo ""

# ------------------------------------------
# สรุปผล
# ------------------------------------------
echo "============================================"
echo "  Health Check Summary"
echo "============================================"
echo -e "  ${GREEN}PASS: ${PASS}${NC}"
echo -e "  ${YELLOW}WARN: ${WARN}${NC}"
echo -e "  ${RED}FAIL: ${FAIL}${NC}"
echo ""

if [ "${FAIL}" -gt 0 ]; then
    echo -e "  ${RED}STATUS: UNHEALTHY - มีปัญหาที่ต้องแก้ไข!${NC}"
    exit 1
elif [ "${WARN}" -gt 0 ]; then
    echo -e "  ${YELLOW}STATUS: WARNING - ควรตรวจสอบ${NC}"
    exit 0
else
    echo -e "  ${GREEN}STATUS: HEALTHY - ระบบปกติ${NC}"
    exit 0
fi

#!/usr/bin/env bash
# =============================================================================
# สคริปต์ที่ 1: เตรียมระบบ (System Preparation)
# =============================================================================
#
# คำอธิบาย:
#   สคริปต์นี้ทำหน้าที่เตรียมความพร้อมของ OS ก่อนติดตั้ง Airflow ได้แก่:
#   - อัปเดตแพ็กเกจระบบให้เป็นเวอร์ชันล่าสุด
#   - ติดตั้ง system dependencies ที่ Airflow ต้องการ (build tools, libraries)
#   - ติดตั้ง Python 3.12 และ pip
#   - สร้าง user "airflow" สำหรับรัน service แยกจาก root (security best practice)
#   - สร้างโครงสร้างโฟลเดอร์สำหรับ Airflow
#   - ตั้งค่า firewall อนุญาตเฉพาะ port ที่จำเป็น
#
# วิธีใช้:
#   sudo bash 01-system-prep.sh
#
# =============================================================================

set -euo pipefail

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

echo "============================================"
echo "  Step 1: System Preparation"
echo "  Config loaded from: ${ENV_FILE}"
echo "============================================"

# ------------------------------------------
# 1.1 อัปเดตแพ็กเกจระบบ
# ------------------------------------------
# อัปเดต package index และอัปเกรดแพ็กเกจที่มีอยู่ให้เป็นเวอร์ชันล่าสุด
# เพื่อปิดช่องโหว่ด้านความปลอดภัยและให้ได้ dependency ที่ถูกต้อง
echo "[1.1] Updating system packages..."
apt-get update -y
apt-get upgrade -y

# ------------------------------------------
# 1.2 ติดตั้ง System Dependencies
# ------------------------------------------
# แพ็กเกจเหล่านี้จำเป็นสำหรับ:
# - build-essential, gcc: compile C extensions ของ Python packages
# - libpq-dev: PostgreSQL client library (psycopg2 ต้องการ)
# - libffi-dev, libssl-dev: cryptography libraries
# - python3.12-dev: Python headers สำหรับ compile extensions
# - python3.12-venv: สร้าง virtual environment
# - git: ดึง DAGs จาก repository
# - curl, wget: ดาวน์โหลดไฟล์
# - redis-tools: สำหรับ monitoring (optional, ถ้าใช้ CeleryExecutor ในอนาคต)
echo "[1.2] Installing system dependencies..."
apt-get install -y \
    build-essential \
    gcc \
    g++ \
    libpq-dev \
    libffi-dev \
    libssl-dev \
    libsasl2-dev \
    libldap2-dev \
    default-libmysqlclient-dev \
    python3.12 \
    python3.12-dev \
    python3.12-venv \
    python3-pip \
    git \
    curl \
    wget \
    unzip \
    apt-transport-https \
    ca-certificates \
    gnupg \
    lsb-release \
    logrotate

# ------------------------------------------
# 1.3 ตั้ง Python 3.12 เป็น default
# ------------------------------------------
# ใช้ update-alternatives เพื่อให้คำสั่ง python3 ชี้ไปที่ Python 3.12
echo "[1.3] Setting Python 3.12 as default..."
update-alternatives --install /usr/bin/python3 python3 /usr/bin/python3.12 1

# ตรวจสอบเวอร์ชัน
python3 --version

# ------------------------------------------
# 1.4 สร้าง User สำหรับ Airflow
# ------------------------------------------
# สร้าง system user "airflow" แยกจาก root เพื่อความปลอดภัย:
# - --system: สร้างเป็น system account (UID ต่ำ)
# - --group: สร้าง group ชื่อเดียวกัน
# - --home: กำหนด home directory
# - --shell /bin/bash: ให้ใช้ bash shell
# - --no-create-home: ยังไม่สร้าง home (เราจะสร้างเอง)
echo "[1.4] Creating ${AIRFLOW_USER} user..."
if ! id "${AIRFLOW_USER}" &>/dev/null; then
    groupadd "${AIRFLOW_GROUP}"
    useradd --system \
        --gid "${AIRFLOW_GROUP}" \
        --home "${AIRFLOW_HOME_DIR}" \
        --shell /bin/bash \
        "${AIRFLOW_USER}"
    echo "User '${AIRFLOW_USER}' created."
else
    echo "User '${AIRFLOW_USER}' already exists. Skipping."
fi

# ------------------------------------------
# 1.5 สร้างโครงสร้างโฟลเดอร์
# ------------------------------------------
# โครงสร้างโฟลเดอร์สำหรับ Airflow:
#   /home/airflow/           - Home directory ของ airflow user
#   /home/airflow/airflow/   - AIRFLOW_HOME (ที่เก็บ config, DAGs, logs)
#   /home/airflow/airflow/dags/    - เก็บไฟล์ DAG
#   /home/airflow/airflow/logs/    - เก็บ log files
#   /home/airflow/airflow/plugins/ - เก็บ custom plugins
#   /home/airflow/airflow/config/  - เก็บ configuration เพิ่มเติม
echo "[1.5] Creating directory structure..."
mkdir -p "${AIRFLOW_DAGS_FOLDER}" "${AIRFLOW_LOGS_FOLDER}" "${AIRFLOW_PLUGINS_FOLDER}" "${AIRFLOW_HOME}/config"
chown -R "${AIRFLOW_USER}:${AIRFLOW_GROUP}" "${AIRFLOW_HOME_DIR}"
chmod -R 750 "${AIRFLOW_HOME_DIR}"

# ------------------------------------------
# 1.6 ตั้งค่า Environment Variables
# ------------------------------------------
# เขียน environment variables ลงไฟล์ /home/airflow/.env
# เพื่อให้ทุก service ใช้ค่าเดียวกัน
# สร้างไฟล์ .env สำหรับ Airflow runtime (systemd จะโหลดไฟล์นี้)
# ค่าจะถูกเพิ่มเติมโดยสคริปต์ 03 และ 04
echo "[1.6] Setting up environment variables..."
cat > "${AIRFLOW_HOME_DIR}/.env" << EOF
# Airflow Runtime Environment Variables
# (สร้างโดย setup script - ค่าจาก .env.example)
AIRFLOW_HOME=${AIRFLOW_HOME}
AIRFLOW__CORE__DAGS_FOLDER=${AIRFLOW_DAGS_FOLDER}
AIRFLOW__CORE__BASE_LOG_FOLDER=${AIRFLOW_LOGS_FOLDER}
AIRFLOW__CORE__PLUGINS_FOLDER=${AIRFLOW_PLUGINS_FOLDER}

# ป้องกันไม่ให้โหลด example DAGs ใน production
AIRFLOW__CORE__LOAD_EXAMPLES=False

# Python path
PATH=${VENV_PATH}/bin:\$PATH
EOF

chown "${AIRFLOW_USER}:${AIRFLOW_GROUP}" "${AIRFLOW_HOME_DIR}/.env"

# เพิ่ม environment variables ใน .bashrc ของ airflow user
# เพื่อให้ทำงานเมื่อ login ด้วย airflow user
cat >> "${AIRFLOW_HOME_DIR}/.bashrc" << EOF

# Load Airflow environment
set -a
source ${AIRFLOW_HOME_DIR}/.env
set +a
EOF

chown "${AIRFLOW_USER}:${AIRFLOW_GROUP}" "${AIRFLOW_HOME_DIR}/.bashrc"

# ------------------------------------------
# 1.7 ตั้งค่า Firewall (UFW)
# ------------------------------------------
# เปิดเฉพาะ port ที่จำเป็น:
# - 22: SSH access
# - 8080: Airflow Webserver
# - 5432: PostgreSQL (เฉพาะ localhost เท่านั้น - ไม่เปิดจากภายนอก)
echo "[1.7] Configuring firewall..."
ufw allow "${FIREWALL_SSH_PORT}/tcp" comment 'SSH'
ufw allow "${FIREWALL_WEBSERVER_PORT}/tcp" comment 'Airflow Webserver'
# PostgreSQL ไม่ต้อง allow เพราะจะ bind เฉพาะ localhost
ufw --force enable
ufw status verbose

# ------------------------------------------
# 1.8 ตั้งค่า System Limits
# ------------------------------------------
# เพิ่ม file descriptor limits สำหรับ airflow user
# Airflow อาจเปิดไฟล์จำนวนมาก (logs, connections)
echo "[1.8] Configuring system limits..."
cat >> /etc/security/limits.conf << EOF

# Airflow production limits
${AIRFLOW_USER} soft nofile 65536
${AIRFLOW_USER} hard nofile 65536
${AIRFLOW_USER} soft nproc 65536
${AIRFLOW_USER} hard nproc 65536
EOF

# ------------------------------------------
# 1.9 ตั้งค่า Log Rotation
# ------------------------------------------
# ตั้ง logrotate สำหรับ Airflow logs เพื่อไม่ให้ disk เต็ม
# - rotate 30: เก็บ log 30 ไฟล์ (30 วัน)
# - daily: หมุน log ทุกวัน
# - compress: บีบอัด log เก่า
echo "[1.9] Setting up log rotation..."
cat > /etc/logrotate.d/airflow << EOF
${AIRFLOW_LOGS_FOLDER}/*.log {
    daily
    missingok
    rotate ${AIRFLOW_LOG_ROTATE_DAYS}
    compress
    delaycompress
    notifempty
    create 0640 ${AIRFLOW_USER} ${AIRFLOW_GROUP}
    sharedscripts
}
EOF

echo ""
echo "============================================"
echo "  System preparation completed!"
echo "  Next: Run 02-install-postgresql.sh"
echo "============================================"

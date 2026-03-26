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

echo "============================================"
echo "  Step 1: System Preparation"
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
echo "[1.4] Creating airflow user..."
if ! id "airflow" &>/dev/null; then
    groupadd airflow
    useradd --system \
        --gid airflow \
        --home /home/airflow \
        --shell /bin/bash \
        airflow
    echo "User 'airflow' created."
else
    echo "User 'airflow' already exists. Skipping."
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
mkdir -p /home/airflow/airflow/{dags,logs,plugins,config}
chown -R airflow:airflow /home/airflow
chmod -R 750 /home/airflow

# ------------------------------------------
# 1.6 ตั้งค่า Environment Variables
# ------------------------------------------
# เขียน environment variables ลงไฟล์ /home/airflow/.env
# เพื่อให้ทุก service ใช้ค่าเดียวกัน
echo "[1.6] Setting up environment variables..."
cat > /home/airflow/.env << 'EOF'
# Airflow Environment Variables
AIRFLOW_HOME=/home/airflow/airflow
AIRFLOW__CORE__DAGS_FOLDER=/home/airflow/airflow/dags
AIRFLOW__CORE__BASE_LOG_FOLDER=/home/airflow/airflow/logs
AIRFLOW__CORE__PLUGINS_FOLDER=/home/airflow/airflow/plugins

# ป้องกันไม่ให้โหลด example DAGs ใน production
AIRFLOW__CORE__LOAD_EXAMPLES=False

# Python path
PATH=/home/airflow/venv/bin:$PATH
EOF

chown airflow:airflow /home/airflow/.env

# เพิ่ม environment variables ใน .bashrc ของ airflow user
# เพื่อให้ทำงานเมื่อ login ด้วย airflow user
cat >> /home/airflow/.bashrc << 'EOF'

# Load Airflow environment
set -a
source /home/airflow/.env
set +a
EOF

chown airflow:airflow /home/airflow/.bashrc

# ------------------------------------------
# 1.7 ตั้งค่า Firewall (UFW)
# ------------------------------------------
# เปิดเฉพาะ port ที่จำเป็น:
# - 22: SSH access
# - 8080: Airflow Webserver
# - 5432: PostgreSQL (เฉพาะ localhost เท่านั้น - ไม่เปิดจากภายนอก)
echo "[1.7] Configuring firewall..."
ufw allow 22/tcp comment 'SSH'
ufw allow 8080/tcp comment 'Airflow Webserver'
# PostgreSQL ไม่ต้อง allow เพราะจะ bind เฉพาะ localhost
ufw --force enable
ufw status verbose

# ------------------------------------------
# 1.8 ตั้งค่า System Limits
# ------------------------------------------
# เพิ่ม file descriptor limits สำหรับ airflow user
# Airflow อาจเปิดไฟล์จำนวนมาก (logs, connections)
echo "[1.8] Configuring system limits..."
cat >> /etc/security/limits.conf << 'EOF'

# Airflow production limits
airflow soft nofile 65536
airflow hard nofile 65536
airflow soft nproc 65536
airflow hard nproc 65536
EOF

# ------------------------------------------
# 1.9 ตั้งค่า Log Rotation
# ------------------------------------------
# ตั้ง logrotate สำหรับ Airflow logs เพื่อไม่ให้ disk เต็ม
# - rotate 30: เก็บ log 30 ไฟล์ (30 วัน)
# - daily: หมุน log ทุกวัน
# - compress: บีบอัด log เก่า
echo "[1.9] Setting up log rotation..."
cat > /etc/logrotate.d/airflow << 'EOF'
/home/airflow/airflow/logs/*.log {
    daily
    missingok
    rotate 30
    compress
    delaycompress
    notifempty
    create 0640 airflow airflow
    sharedscripts
}
EOF

echo ""
echo "============================================"
echo "  System preparation completed!"
echo "  Next: Run 02-install-postgresql.sh"
echo "============================================"

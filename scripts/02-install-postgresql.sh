#!/usr/bin/env bash
# =============================================================================
# สคริปต์ที่ 2: ติดตั้งและตั้งค่า PostgreSQL 17
# =============================================================================
#
# คำอธิบาย:
#   สคริปต์นี้ทำหน้าที่ติดตั้ง PostgreSQL 17 จาก official repository
#   และตั้งค่าให้พร้อมใช้งานกับ Airflow ใน production ได้แก่:
#   - เพิ่ม PostgreSQL official APT repository
#   - ติดตั้ง PostgreSQL 17 server
#   - สร้าง database และ user สำหรับ Airflow
#   - ปรับแต่ง postgresql.conf สำหรับ production
#   - ตั้งค่า pg_hba.conf ให้ปลอดภัย
#
# วิธีใช้:
#   sudo bash 02-install-postgresql.sh
#
# ⚠️ สำคัญ: เปลี่ยน password ก่อนรัน!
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
echo "  Step 2: Install PostgreSQL ${PG_VERSION}"
echo "  Config loaded from: ${ENV_FILE}"
echo "============================================"

# ------------------------------------------
# 2.1 เพิ่ม PostgreSQL Official Repository
# ------------------------------------------
# ใช้ repository อย่างเป็นทางการจาก PostgreSQL เพื่อให้ได้เวอร์ชัน 17
# เพราะ Ubuntu default repository อาจมีแค่เวอร์ชันเก่ากว่า
echo "[2.1] Adding PostgreSQL 17 official repository..."
curl -fsSL https://www.postgresql.org/media/keys/ACCC4CF8.asc | \
    gpg --dearmor -o /usr/share/keyrings/postgresql-keyring.gpg

echo "deb [signed-by=/usr/share/keyrings/postgresql-keyring.gpg] \
http://apt.postgresql.org/pub/repos/apt $(lsb_release -cs)-pgdg main" \
    > /etc/apt/sources.list.d/pgdg.list

apt-get update -y

# ------------------------------------------
# 2.2 ติดตั้ง PostgreSQL 17
# ------------------------------------------
# ติดตั้ง:
# - postgresql-17: ตัว database server
# - postgresql-client-17: command-line tools (psql, pg_dump, etc.)
# - postgresql-contrib-17: extensions เพิ่มเติม
echo "[2.2] Installing PostgreSQL ${PG_VERSION}..."
apt-get install -y \
    "postgresql-${PG_VERSION}" \
    "postgresql-client-${PG_VERSION}" \
    "postgresql-contrib-${PG_VERSION}"

# เปิดใช้งาน service
systemctl enable postgresql
systemctl start postgresql

# ตรวจสอบเวอร์ชัน
echo "PostgreSQL version:"
sudo -u postgres psql -c "SELECT version();"

# ------------------------------------------
# 2.3 สร้าง Database และ User สำหรับ Airflow
# ------------------------------------------
# สร้าง user และ database แยกสำหรับ Airflow:
# - ไม่ใช้ postgres superuser โดยตรง (security best practice)
# - ให้สิทธิ์เฉพาะ database ที่จำเป็น
# - ตั้ง encoding UTF-8 เพื่อรองรับภาษาไทยและอื่นๆ
echo "[2.3] Creating Airflow database and user..."
sudo -u postgres psql << EOSQL
-- สร้าง user สำหรับ Airflow (ไม่มีสิทธิ์ superuser)
CREATE USER ${AIRFLOW_DB_USER} WITH PASSWORD '${AIRFLOW_DB_PASSWORD}';

-- สร้าง database
CREATE DATABASE ${AIRFLOW_DB_NAME}
    OWNER ${AIRFLOW_DB_USER}
    ENCODING 'UTF8'
    LC_COLLATE 'en_US.UTF-8'
    LC_CTYPE 'en_US.UTF-8'
    TEMPLATE template0;

-- ให้สิทธิ์ทั้งหมดใน database นี้แก่ airflow user
GRANT ALL PRIVILEGES ON DATABASE ${AIRFLOW_DB_NAME} TO ${AIRFLOW_DB_USER};

-- เข้า database และสร้าง schema
\c ${AIRFLOW_DB_NAME}
GRANT ALL ON SCHEMA public TO ${AIRFLOW_DB_USER};
EOSQL

echo "Database '${AIRFLOW_DB_NAME}' created successfully."

# ------------------------------------------
# 2.4 ปรับแต่ง postgresql.conf สำหรับ Production
# ------------------------------------------
# ค่าเหล่านี้ปรับจาก default เพื่อรองรับ production workload:
#
# shared_buffers: หน่วยความจำที่ PostgreSQL ใช้ cache ข้อมูล
#   - แนะนำ 25% ของ RAM ทั้งหมด
#   - ตั้ง 2GB สำหรับเครื่อง 8GB RAM
#
# effective_cache_size: บอก query planner ว่ามี memory cache เท่าไร
#   - แนะนำ 50-75% ของ RAM
#   - ตั้ง 4GB สำหรับเครื่อง 8GB RAM
#
# work_mem: หน่วยความจำต่อ operation (sort, hash)
#   - ตั้งมากไปอาจทำให้ OOM ถ้ามีหลาย connection พร้อมกัน
#
# maintenance_work_mem: หน่วยความจำสำหรับ maintenance (VACUUM, CREATE INDEX)
#
# wal_buffers: buffer สำหรับ Write-Ahead Log
#
# max_connections: จำนวน connection สูงสุด
#   - Airflow ต้องการหลาย connections (webserver + scheduler + workers)
#   - ตั้ง 200 เพียงพอสำหรับ production ขนาดกลาง
#
# listen_addresses: bind เฉพาะ localhost เพื่อความปลอดภัย
#   - ถ้า DB อยู่คนละเครื่อง ให้เปลี่ยนเป็น IP ของ server
echo "[2.4] Tuning PostgreSQL for production..."

PG_CONF="/etc/postgresql/${PG_VERSION}/main/postgresql.conf"

# สำรองไฟล์ config ก่อนแก้ไข
cp "${PG_CONF}" "${PG_CONF}.backup.$(date +%Y%m%d)"

cat >> "${PG_CONF}" << EOF

# =============================================================================
# Airflow Production Tuning (appended by setup script)
# =============================================================================

# --- Connection Settings ---
listen_addresses = 'localhost'        # bind เฉพาะ localhost (ปลอดภัย)
max_connections = ${PG_MAX_CONNECTIONS}                 # รองรับ Airflow components ทั้งหมด
port = ${PG_PORT}

# --- Memory Settings ---
# ปรับตามขนาด RAM ของเครื่อง
shared_buffers = ${PG_SHARED_BUFFERS}                  # 25% ของ RAM
effective_cache_size = ${PG_EFFECTIVE_CACHE_SIZE}            # 50% ของ RAM
work_mem = ${PG_WORK_MEM}                       # ต่อ operation
maintenance_work_mem = ${PG_MAINTENANCE_WORK_MEM}          # สำหรับ VACUUM, INDEX
wal_buffers = ${PG_WAL_BUFFERS}

# --- WAL (Write-Ahead Log) Settings ---
wal_level = replica                   # รองรับ replication ในอนาคต
max_wal_size = 2GB
min_wal_size = 512MB
checkpoint_completion_target = 0.9    # กระจาย checkpoint I/O

# --- Query Planner ---
random_page_cost = 1.1                # สำหรับ SSD storage
effective_io_concurrency = 200        # สำหรับ SSD storage

# --- Logging ---
log_destination = 'stderr'
logging_collector = on
log_directory = 'log'
log_filename = 'postgresql-%Y-%m-%d.log'
log_rotation_age = 1d
log_rotation_size = 100MB
log_min_duration_statement = 1000     # log queries ที่ใช้เวลา > 1 วินาที
log_line_prefix = '%m [%p] %q%u@%d '
log_timezone = '${TIMEZONE}'

# --- Locale ---
timezone = '${TIMEZONE}'

# --- Autovacuum (ทำความสะอาด dead tuples อัตโนมัติ) ---
autovacuum = on
autovacuum_max_workers = 3
autovacuum_naptime = 60               # ตรวจทุก 60 วินาที
EOF

# ------------------------------------------
# 2.5 ตั้งค่า pg_hba.conf (Authentication)
# ------------------------------------------
# pg_hba.conf ควบคุมว่าใครเข้าถึง database ได้อย่างไร:
#
# - local: connection ผ่าน Unix socket (จากเครื่องเดียวกัน)
# - host 127.0.0.1: connection ผ่าน TCP จาก localhost
# - scram-sha-256: วิธี authentication ที่ปลอดภัยที่สุด
#
# ⚠️ ไม่ควรเปิด 0.0.0.0/0 ใน production
echo "[2.5] Configuring pg_hba.conf..."

PG_HBA="/etc/postgresql/${PG_VERSION}/main/pg_hba.conf"
cp "${PG_HBA}" "${PG_HBA}.backup.$(date +%Y%m%d)"

cat > "${PG_HBA}" << 'EOF'
# PostgreSQL Client Authentication Configuration
# ================================================
# TYPE  DATABASE        USER            ADDRESS         METHOD

# "local" = Unix-domain socket connections only
local   all             postgres                        peer

# Airflow user ผ่าน local socket
local   airflow_db      airflow_user                    scram-sha-256

# Airflow user ผ่าน TCP localhost (IPv4)
host    airflow_db      airflow_user    127.0.0.1/32    scram-sha-256

# Airflow user ผ่าน TCP localhost (IPv6)
host    airflow_db      airflow_user    ::1/128         scram-sha-256

# Default: ปฏิเสธ connection อื่นทั้งหมด
# (ถ้าต้องการเพิ่ม ให้เพิ่มก่อนบรรทัดนี้)
local   all             all                             peer
host    all             all             127.0.0.1/32    scram-sha-256
host    all             all             ::1/128         scram-sha-256
EOF

# ------------------------------------------
# 2.6 Restart PostgreSQL
# ------------------------------------------
echo "[2.6] Restarting PostgreSQL..."
systemctl restart postgresql

# ตรวจสอบ status
systemctl status postgresql --no-pager

# ------------------------------------------
# 2.7 ทดสอบ Connection
# ------------------------------------------
# ทดสอบว่า airflow_user สามารถเชื่อมต่อ database ได้
echo "[2.7] Testing database connection..."
PGPASSWORD="${AIRFLOW_DB_PASSWORD}" psql \
    -h 127.0.0.1 \
    -U "${AIRFLOW_DB_USER}" \
    -d "${AIRFLOW_DB_NAME}" \
    -c "SELECT current_database(), current_user, version();"

echo ""
echo "============================================"
echo "  PostgreSQL 17 installation completed!"
echo ""
echo "  Connection string for Airflow:"
echo "  postgresql+psycopg2://${AIRFLOW_DB_USER}:****@${PG_HOST}:${PG_PORT}/${AIRFLOW_DB_NAME}"
echo ""
echo "  Next: Run 03-install-airflow.sh"
echo "============================================"

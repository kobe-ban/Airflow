#!/usr/bin/env bash
# =============================================================================
# สคริปต์ที่ 5: สร้าง Systemd Services
# =============================================================================
#
# คำอธิบาย:
#   สคริปต์นี้สร้าง systemd service files สำหรับ Airflow components:
#   - airflow-webserver.service: Web UI (port 8080)
#   - airflow-scheduler.service: DAG scheduling & task execution
#   - airflow-triggerer.service: Deferrable operator triggers
#
#   การใช้ systemd ทำให้:
#   - Services เริ่มทำงานอัตโนมัติเมื่อ boot
#   - Restart อัตโนมัติเมื่อ crash
#   - จัดการ start/stop/status ได้ง่าย
#   - Log ส่งไป journald อัตโนมัติ
#
# วิธีใช้:
#   sudo bash 05-setup-systemd.sh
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
echo "  Step 5: Setup Systemd Services"
echo "  Config loaded from: ${ENV_FILE}"
echo "============================================"

# ------------------------------------------
# 5.1 Airflow Webserver Service
# ------------------------------------------
# Webserver คือ Web UI ของ Airflow:
# - แสดง DAGs, Task Instances, Logs
# - จัดการ Connections, Variables
# - Trigger DAG runs
#
# การตั้งค่า systemd ที่สำคัญ:
# - Restart=on-failure: restart เฉพาะเมื่อ crash (exit code != 0)
# - RestartSec=10: รอ 10 วินาทีก่อน restart (ไม่ให้ restart loop เร็วเกินไป)
# - EnvironmentFile: โหลด environment variables จากไฟล์
# - LimitNOFILE=65536: เพิ่ม file descriptor limit
echo "[5.1] Creating airflow-webserver.service..."

cat > /etc/systemd/system/airflow-webserver.service << EOF
[Unit]
Description=Apache Airflow Webserver
# ต้องรอให้ network และ PostgreSQL พร้อมก่อน
After=network.target postgresql.service
Wants=postgresql.service

[Service]
# รันด้วย user airflow (ไม่ใช่ root)
User=${AIRFLOW_USER}
Group=${AIRFLOW_GROUP}
Type=simple

# โหลด environment variables
EnvironmentFile=${AIRFLOW_HOME_DIR}/.env
Environment="AIRFLOW_HOME=${AIRFLOW_HOME}"
Environment="PATH=${VENV_PATH}/bin:/usr/local/bin:/usr/bin:/bin"

# คำสั่ง start webserver
ExecStart=${VENV_PATH}/bin/airflow webserver --port ${AIRFLOW_WEBSERVER_PORT}

# Restart policy
Restart=on-failure
RestartSec=10
StartLimitInterval=300
StartLimitBurst=5

# Security hardening
PrivateTmp=true
NoNewPrivileges=true

# Resource limits
LimitNOFILE=65536
TimeoutStopSec=60

# Logging goes to journald
StandardOutput=journal
StandardError=journal
SyslogIdentifier=airflow-webserver

[Install]
# เริ่มเมื่อ boot (multi-user.target = runlevel 3)
WantedBy=multi-user.target
EOF

# ------------------------------------------
# 5.2 Airflow Scheduler Service
# ------------------------------------------
# Scheduler คือหัวใจหลักของ Airflow:
# - Parse DAG files จาก dags folder
# - สร้าง DAG runs ตาม schedule
# - จัดคิว task instances เพื่อรัน
# - Monitor task execution
#
# ⚠️ ถ้า scheduler หยุดทำงาน, DAGs ทั้งหมดจะไม่ถูก schedule
echo "[5.2] Creating airflow-scheduler.service..."

cat > /etc/systemd/system/airflow-scheduler.service << EOF
[Unit]
Description=Apache Airflow Scheduler
After=network.target postgresql.service
Wants=postgresql.service

[Service]
User=${AIRFLOW_USER}
Group=${AIRFLOW_GROUP}
Type=simple

EnvironmentFile=${AIRFLOW_HOME_DIR}/.env
Environment="AIRFLOW_HOME=${AIRFLOW_HOME}"
Environment="PATH=${VENV_PATH}/bin:/usr/local/bin:/usr/bin:/bin"

# คำสั่ง start scheduler
ExecStart=${VENV_PATH}/bin/airflow scheduler

# Restart ทันทีเมื่อ crash (scheduler สำคัญมาก)
Restart=always
RestartSec=5
StartLimitInterval=300
StartLimitBurst=10

# Security hardening
PrivateTmp=true
NoNewPrivileges=true

# Resource limits
LimitNOFILE=65536
TimeoutStopSec=120

StandardOutput=journal
StandardError=journal
SyslogIdentifier=airflow-scheduler

[Install]
WantedBy=multi-user.target
EOF

# ------------------------------------------
# 5.3 Airflow Triggerer Service
# ------------------------------------------
# Triggerer คือ component สำหรับ deferrable operators:
# - รัน async triggers (เช่น รอ external event)
# - ลด resource usage เพราะไม่ต้อง occupy worker slot
# - จำเป็นถ้าใช้ deferrable operators เช่น
#   TimeDeltaSensorAsync, HttpSensorAsync
echo "[5.3] Creating airflow-triggerer.service..."

cat > /etc/systemd/system/airflow-triggerer.service << EOF
[Unit]
Description=Apache Airflow Triggerer
After=network.target postgresql.service
Wants=postgresql.service

[Service]
User=${AIRFLOW_USER}
Group=${AIRFLOW_GROUP}
Type=simple

EnvironmentFile=${AIRFLOW_HOME_DIR}/.env
Environment="AIRFLOW_HOME=${AIRFLOW_HOME}"
Environment="PATH=${VENV_PATH}/bin:/usr/local/bin:/usr/bin:/bin"

# คำสั่ง start triggerer
ExecStart=${VENV_PATH}/bin/airflow triggerer

Restart=always
RestartSec=5
StartLimitInterval=300
StartLimitBurst=10

PrivateTmp=true
NoNewPrivileges=true

LimitNOFILE=65536
TimeoutStopSec=60

StandardOutput=journal
StandardError=journal
SyslogIdentifier=airflow-triggerer

[Install]
WantedBy=multi-user.target
EOF

# ------------------------------------------
# 5.4 Reload Systemd และ Enable Services
# ------------------------------------------
echo "[5.4] Enabling services..."

# Reload systemd เพื่ออ่าน service files ใหม่
systemctl daemon-reload

# Enable services (เริ่มเมื่อ boot)
systemctl enable airflow-webserver
systemctl enable airflow-scheduler
systemctl enable airflow-triggerer

# ------------------------------------------
# 5.5 Start Services
# ------------------------------------------
echo "[5.5] Starting Airflow services..."

# เริ่ม services ตามลำดับ:
# 1. Scheduler ก่อน (ต้องพร้อมก่อน webserver)
# 2. Triggerer
# 3. Webserver
systemctl start airflow-scheduler
echo "  - Scheduler started"
sleep 3

systemctl start airflow-triggerer
echo "  - Triggerer started"
sleep 2

systemctl start airflow-webserver
echo "  - Webserver started"
sleep 3

# ------------------------------------------
# 5.6 ตรวจสอบ Status
# ------------------------------------------
echo ""
echo "[5.6] Service status:"
echo "---"
echo "Scheduler:"
systemctl status airflow-scheduler --no-pager -l | head -5
echo ""
echo "Triggerer:"
systemctl status airflow-triggerer --no-pager -l | head -5
echo ""
echo "Webserver:"
systemctl status airflow-webserver --no-pager -l | head -5

echo ""
echo "============================================"
echo "  Systemd services setup completed!"
echo ""
echo "  คำสั่งที่ใช้บ่อย:"
echo "  sudo systemctl status airflow-webserver"
echo "  sudo systemctl restart airflow-scheduler"
echo "  sudo systemctl stop airflow-triggerer"
echo "  sudo journalctl -u airflow-scheduler -f"
echo ""
echo "  Web UI: http://<server-ip>:8080"
echo ""
echo "  Next: Run 06-healthcheck.sh"
echo "============================================"

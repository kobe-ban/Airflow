#!/usr/bin/env bash
# =============================================================================
# สคริปต์ที่ 3: ติดตั้ง Apache Airflow 3.1.8
# =============================================================================
#
# คำอธิบาย:
#   สคริปต์นี้ทำหน้าที่ติดตั้ง Apache Airflow 3.1.8 ในแบบที่เหมาะกับ production:
#   - สร้าง Python virtual environment แยก (ไม่ปนกับ system Python)
#   - ติดตั้ง Airflow พร้อม provider packages ที่จำเป็น
#   - ใช้ constraint file เพื่อ pin dependency versions (ป้องกัน incompatibility)
#   - Initialize database schema
#   - สร้าง admin user สำหรับเข้า Web UI
#
# วิธีใช้:
#   sudo bash 03-install-airflow.sh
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
echo "  Step 3: Install Apache Airflow ${AIRFLOW_VERSION}"
echo "  Config loaded from: ${ENV_FILE}"
echo "============================================"

# ------------------------------------------
# 3.1 สร้าง Python Virtual Environment
# ------------------------------------------
# ใช้ venv แยกจาก system Python เพราะ:
# - ป้องกัน dependency conflicts กับ system packages
# - สามารถลบและสร้างใหม่ได้ง่าย
# - ควบคุม version ของทุก package ได้แม่นยำ
echo "[3.1] Creating Python virtual environment..."
sudo -u "${AIRFLOW_USER}" python3 -m venv "${VENV_PATH}"

# ------------------------------------------
# 3.2 อัปเดต pip, setuptools, wheel
# ------------------------------------------
# อัปเดต build tools ให้เป็นเวอร์ชันล่าสุดก่อนติดตั้ง Airflow
# เพื่อให้ compile packages ได้ถูกต้อง
echo "[3.2] Upgrading pip, setuptools, wheel..."
sudo -u "${AIRFLOW_USER}" "${VENV_PATH}/bin/pip" install --upgrade pip setuptools wheel

# ------------------------------------------
# 3.3 ติดตั้ง Apache Airflow พร้อม Providers
# ------------------------------------------
# Constraint file คือไฟล์ที่ Airflow team จัดทำเพื่อ pin dependency versions
# ที่ทดสอบแล้วว่าทำงานร่วมกันได้ ป้องกันปัญหา incompatible versions
#
# Provider packages ที่ติดตั้ง:
# - apache-airflow-providers-postgres: สำหรับเชื่อมต่อ PostgreSQL
# - apache-airflow-providers-http: สำหรับ HTTP operators/sensors
# - apache-airflow-providers-ssh: สำหรับรัน commands ผ่าน SSH
# - apache-airflow-providers-common-sql: SQL operators พื้นฐาน
#
# [extras]:
# - password: สำหรับ password hashing (bcrypt)
echo "[3.3] Installing Apache Airflow ${AIRFLOW_VERSION}..."

CONSTRAINT_URL="https://raw.githubusercontent.com/apache/airflow/constraints-${AIRFLOW_VERSION}/constraints-${PYTHON_VERSION}.txt"

sudo -u "${AIRFLOW_USER}" "${VENV_PATH}/bin/pip" install \
    "apache-airflow[password]==${AIRFLOW_VERSION}" \
    --constraint "${CONSTRAINT_URL}"

# ติดตั้ง Provider packages แยก (เพื่อให้เห็นชัดว่าติดตั้งอะไรบ้าง)
echo "[3.3b] Installing Airflow providers..."
sudo -u "${AIRFLOW_USER}" "${VENV_PATH}/bin/pip" install \
    "apache-airflow-providers-postgres" \
    "apache-airflow-providers-http" \
    "apache-airflow-providers-ssh" \
    "apache-airflow-providers-common-sql" \
    --constraint "${CONSTRAINT_URL}"

# ติดตั้ง psycopg2-binary สำหรับ PostgreSQL adapter
# (psycopg2-binary ง่ายกว่า psycopg2 เพราะไม่ต้อง compile)
sudo -u "${AIRFLOW_USER}" "${VENV_PATH}/bin/pip" install psycopg2-binary

# ------------------------------------------
# 3.4 ตรวจสอบเวอร์ชันที่ติดตั้ง
# ------------------------------------------
echo "[3.4] Verifying installation..."
sudo -u "${AIRFLOW_USER}" "${VENV_PATH}/bin/airflow" version

echo ""
echo "Installed providers:"
sudo -u "${AIRFLOW_USER}" "${VENV_PATH}/bin/pip" list | grep apache-airflow

# ------------------------------------------
# 3.5 ตั้งค่า Database Connection
# ------------------------------------------
# Export environment variable สำหรับ database connection
# ต้องตั้งก่อน airflow db migrate
echo "[3.5] Setting database connection..."

# เขียน connection string ลงไฟล์ .env (เพิ่มเติมจาก script ที่ 1)
cat >> "${AIRFLOW_HOME_DIR}/.env" << EOF

# Database connection
AIRFLOW__DATABASE__SQL_ALCHEMY_CONN=postgresql+psycopg2://${AIRFLOW_DB_USER}:${AIRFLOW_DB_PASSWORD}@${PG_HOST}:${PG_PORT}/${AIRFLOW_DB_NAME}
EOF

chown "${AIRFLOW_USER}:${AIRFLOW_GROUP}" "${AIRFLOW_HOME_DIR}/.env"
# จำกัดสิทธิ์อ่านไฟล์ .env เฉพาะ owner (มี password อยู่)
chmod 600 "${AIRFLOW_HOME_DIR}/.env"

# ------------------------------------------
# 3.6 Initialize Database (Migrate Schema)
# ------------------------------------------
# airflow db migrate: สร้างตาราง schema ทั้งหมดที่ Airflow ต้องการใน database
# ครั้งแรกจะสร้างตารางใหม่ทั้งหมด ครั้งถัดไปจะ migrate เฉพาะที่เปลี่ยน
echo "[3.6] Initializing Airflow database..."
sudo -u "${AIRFLOW_USER}" bash -c "
    source ${AIRFLOW_HOME_DIR}/.env
    export AIRFLOW_HOME=${AIRFLOW_HOME}
    ${VENV_PATH}/bin/airflow db migrate
"

echo "Database migration completed."

# ------------------------------------------
# 3.7 สร้าง Admin User
# ------------------------------------------
# สร้าง user สำหรับเข้า Web UI
# Role: Admin = เข้าถึงได้ทุกส่วน
echo "[3.7] Creating admin user..."
sudo -u "${AIRFLOW_USER}" bash -c "
    source ${AIRFLOW_HOME_DIR}/.env
    export AIRFLOW_HOME=${AIRFLOW_HOME}
    ${VENV_PATH}/bin/airflow users create \
        --username '${ADMIN_USER}' \
        --password '${ADMIN_PASSWORD}' \
        --firstname '${ADMIN_FIRSTNAME}' \
        --lastname '${ADMIN_LASTNAME}' \
        --email '${ADMIN_EMAIL}' \
        --role Admin
"

echo "Admin user '${ADMIN_USER}' created."

# ------------------------------------------
# 3.8 สร้าง Example DAG สำหรับทดสอบ
# ------------------------------------------
# สร้าง DAG ง่ายๆ เพื่อทดสอบว่า Airflow ทำงานได้
echo "[3.8] Creating test DAG..."
cat > "${AIRFLOW_DAGS_FOLDER}/test_dag.py" << 'DAGEOF'
"""
Test DAG - ใช้ทดสอบว่า Airflow ทำงานปกติ
ลบไฟล์นี้ได้หลังจากทดสอบเสร็จ
"""
from datetime import datetime, timedelta
from airflow import DAG
from airflow.operators.bash import BashOperator
from airflow.operators.python import PythonOperator

default_args = {
    "owner": "admin",
    "depends_on_past": False,
    "email_on_failure": False,
    "email_on_retry": False,
    "retries": 1,
    "retry_delay": timedelta(minutes=5),
}

def _print_hello():
    print("Hello from Airflow! System is working correctly.")
    return "success"

with DAG(
    dag_id="test_installation",
    default_args=default_args,
    description="Test DAG to verify Airflow installation",
    schedule=timedelta(days=1),
    start_date=datetime(2026, 1, 1),
    catchup=False,
    tags=["test"],
) as dag:

    task_bash = BashOperator(
        task_id="bash_test",
        bash_command='echo "Airflow Bash Operator works! Date: $(date)"',
    )

    task_python = PythonOperator(
        task_id="python_test",
        python_callable=_print_hello,
    )

    task_bash >> task_python
DAGEOF

chown "${AIRFLOW_USER}:${AIRFLOW_GROUP}" "${AIRFLOW_DAGS_FOLDER}/test_dag.py"

echo ""
echo "============================================"
echo "  Apache Airflow ${AIRFLOW_VERSION} installed!"
echo ""
echo "  AIRFLOW_HOME: ${AIRFLOW_HOME}"
echo "  Virtual Env:  ${VENV_PATH}"
echo ""
echo "  Next: Run 04-configure-airflow.sh"
echo "============================================"

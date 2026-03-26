#!/usr/bin/env bash
# =============================================================================
# คำสั่งที่ใช้บ่อยในการจัดการ Airflow Production
# =============================================================================
# ไฟล์นี้เป็น reference ไม่ใช่สคริปต์ที่รันทั้งไฟล์
# ให้ copy คำสั่งที่ต้องการไปรันทีละคำสั่ง
# =============================================================================

# =============================================
# 1. จัดการ Services
# =============================================

# ดู status ทั้งหมด
sudo systemctl status airflow-webserver airflow-scheduler airflow-triggerer

# Stop ทุก service
sudo systemctl stop airflow-webserver airflow-scheduler airflow-triggerer

# Start ทุก service (เริ่ม scheduler ก่อน)
sudo systemctl start airflow-scheduler
sudo systemctl start airflow-triggerer
sudo systemctl start airflow-webserver

# Restart ทุก service
sudo systemctl restart airflow-scheduler airflow-triggerer airflow-webserver

# ดู logs แบบ real-time
sudo journalctl -u airflow-scheduler -f          # scheduler logs
sudo journalctl -u airflow-webserver -f           # webserver logs
sudo journalctl -u airflow-triggerer -f           # triggerer logs
sudo journalctl -u airflow-scheduler --since "1 hour ago"  # ย้อนหลัง 1 ชม.

# =============================================
# 2. จัดการ DAGs
# =============================================

# List DAGs ทั้งหมด
sudo -u airflow bash -c 'source /home/airflow/.env; /home/airflow/venv/bin/airflow dags list'

# Trigger DAG run (รันทันที)
sudo -u airflow bash -c 'source /home/airflow/.env; /home/airflow/venv/bin/airflow dags trigger <dag_id>'

# Pause/Unpause DAG
sudo -u airflow bash -c 'source /home/airflow/.env; /home/airflow/venv/bin/airflow dags pause <dag_id>'
sudo -u airflow bash -c 'source /home/airflow/.env; /home/airflow/venv/bin/airflow dags unpause <dag_id>'

# ดู import errors
sudo -u airflow bash -c 'source /home/airflow/.env; /home/airflow/venv/bin/airflow dags list-import-errors'

# =============================================
# 3. จัดการ Users
# =============================================

# List users
sudo -u airflow bash -c 'source /home/airflow/.env; /home/airflow/venv/bin/airflow users list'

# สร้าง user ใหม่
sudo -u airflow bash -c 'source /home/airflow/.env; /home/airflow/venv/bin/airflow users create \
    --username newuser \
    --password CHANGE_ME \
    --firstname New \
    --lastname User \
    --email newuser@example.com \
    --role Viewer'

# =============================================
# 4. Database Maintenance
# =============================================

# ตรวจสอบ DB connection
sudo -u airflow bash -c 'source /home/airflow/.env; /home/airflow/venv/bin/airflow db check'

# Migrate DB (หลังอัปเกรด Airflow version)
sudo -u airflow bash -c 'source /home/airflow/.env; /home/airflow/venv/bin/airflow db migrate'

# ลบ data เก่า (task instances, DAG runs เก่ากว่า 30 วัน)
sudo -u airflow bash -c 'source /home/airflow/.env; /home/airflow/venv/bin/airflow db clean --clean-before-timestamp "$(date -d "30 days ago" +%Y-%m-%d)" --yes'

# Backup PostgreSQL database
sudo -u postgres pg_dump airflow_db | gzip > /backup/airflow_db_$(date +%Y%m%d_%H%M%S).sql.gz

# Restore PostgreSQL database
# gunzip -c /backup/airflow_db_YYYYMMDD_HHMMSS.sql.gz | sudo -u postgres psql airflow_db

# =============================================
# 5. อัปเกรด Airflow
# =============================================

# ขั้นตอน:
# 1. Backup database ก่อน!
# 2. Stop services
# 3. Upgrade Airflow
# 4. Run db migrate
# 5. Start services

# sudo -u postgres pg_dump airflow_db > /backup/airflow_pre_upgrade.sql
# sudo systemctl stop airflow-webserver airflow-scheduler airflow-triggerer
# sudo -u airflow /home/airflow/venv/bin/pip install "apache-airflow==NEW_VERSION" --constraint "https://..."
# sudo -u airflow bash -c 'source /home/airflow/.env; /home/airflow/venv/bin/airflow db migrate'
# sudo systemctl start airflow-scheduler airflow-triggerer airflow-webserver

# =============================================
# 6. Monitoring
# =============================================

# รัน health check
sudo bash /path/to/06-healthcheck.sh

# ดู PostgreSQL active connections
sudo -u postgres psql -c "SELECT * FROM pg_stat_activity WHERE datname = 'airflow_db';"

# ดู PostgreSQL database size
sudo -u postgres psql -c "SELECT pg_size_pretty(pg_database_size('airflow_db'));"

# ดู PostgreSQL slow queries
sudo -u postgres psql -c "SELECT pid, now() - pg_stat_activity.query_start AS duration, query
FROM pg_stat_activity WHERE state = 'active' ORDER BY duration DESC LIMIT 10;"

# =============================================
# 7. Troubleshooting
# =============================================

# ตรวจ port ที่ Airflow ใช้
sudo ss -tlnp | grep -E '8080|5432'

# ตรวจ process ของ Airflow
ps aux | grep airflow

# ดู file descriptors ที่เปิดอยู่
sudo lsof -u airflow | wc -l

# ตรวจ Airflow config ที่ effective (รวม env overrides)
sudo -u airflow bash -c 'source /home/airflow/.env; /home/airflow/venv/bin/airflow config list'

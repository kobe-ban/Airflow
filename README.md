# แนวทางติดตั้ง Apache Airflow 3.1.8 + PostgreSQL 17 บน Production

## สถาปัตยกรรมระบบ

```
┌─────────────────────────────────────────────────┐
│                Production Server                 │
│                                                  │
│  ┌──────────────┐  ┌──────────────────────────┐ │
│  │ PostgreSQL 17 │  │   Apache Airflow 3.1.8   │ │
│  │  (Metadata)   │◄─┤                          │ │
│  └──────────────┘  │  ┌────────┐ ┌─────────┐  │ │
│                     │  │Webserver│ │Scheduler│  │ │
│                     │  └────────┘ └─────────┘  │ │
│                     │  ┌─────────┐             │ │
│                     │  │Triggerer│             │ │
│                     │  └─────────┘             │ │
│                     └──────────────────────────┘ │
└─────────────────────────────────────────────────┘
```

## ลำดับการติดตั้ง

**ก่อนเริ่ม:** คัดลอกและแก้ไขไฟล์ config
```bash
cd scripts/
cp .env.example .env
nano .env   # แก้ไข password, paths, tuning ทั้งหมดในไฟล์นี้
```

| ลำดับ | สคริปต์ | คำอธิบาย |
|-------|--------|----------|
| 0 | `.env.example` → `.env` | **ตั้งค่าทั้งหมดในไฟล์เดียว** (passwords, paths, tuning) |
| 1 | `01-system-prep.sh` | เตรียมระบบ OS, ติดตั้ง dependencies |
| 2 | `02-install-postgresql.sh` | ติดตั้งและตั้งค่า PostgreSQL 17 |
| 3 | `03-install-airflow.sh` | ติดตั้ง Apache Airflow 3.1.8 |
| 4 | `04-configure-airflow.sh` | ตั้งค่า Airflow สำหรับ Production |
| 5 | `05-setup-systemd.sh` | สร้าง systemd services |
| 6 | `06-healthcheck.sh` | สคริปต์ตรวจสอบสุขภาพระบบ |

## ความต้องการระบบขั้นต่ำ (Production)

| รายการ | ขั้นต่ำ | แนะนำ |
|--------|---------|-------|
| OS | Ubuntu 22.04 LTS / RHEL 9 | Ubuntu 24.04 LTS |
| CPU | 4 cores | 8+ cores |
| RAM | 8 GB | 16+ GB |
| Disk | 50 GB SSD | 100+ GB NVMe SSD |
| Python | 3.9+ | 3.11 หรือ 3.12 |

## หมายเหตุสำคัญ

- สคริปต์ทั้งหมดเขียนสำหรับ **Ubuntu 22.04/24.04 LTS**
- **ตั้งค่าทั้งหมดอยู่ในไฟล์ `scripts/.env` ที่เดียว** (ไม่ต้องแก้ในแต่ละสคริปต์)
- รันด้วยสิทธิ์ **root** หรือผ่าน **sudo**
- อ่านคำอธิบายในแต่ละสคริปต์ก่อนรัน
- **เปลี่ยน password ทั้งหมดใน `.env` ก่อนใช้งานจริง**
- ไฟล์ `.env` อยู่ใน `.gitignore` — จะไม่ถูก commit ขึ้น Git
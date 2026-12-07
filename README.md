# Spider Work (`spider_node` SDR Control Plane)

* **Version:** `v1.0.0` (Initial Release)
* **Last Updated:** 2026-12-08
* **Target Hardware:** ZedBoard (Xilinx Zynq-7000) + AD9361 / FMCOMMS3

ระบบควบคุมและจัดสรรทรัพยากร Software-Defined Radio (AD9361 / FMCOMMS3) บนบอร์ด **ZedBoard (Xilinx Zynq-7000)** ทำงานบน RAM Disk เพื่อลดการเขียน I/O ลง SD Card และรองรับการสั่งงานแบบเรียลไทม์ผ่าน HTTP / ZeroMQ ร่วมกับฐานข้อมูล SQLite (WAL Mode)

---

## เวอร์ชันของระบบ คอมไพเลอร์ และเฟรมเวิร์ก/ไลบรารี

| หมวดหมู่ | รายการ (Component / Framework) | เวอร์ชัน (Version) | หมายเหตุ / การใช้งาน |
| :--- | :--- | :--- | :--- |
| **Project** | `spider_work` (`spider_node`) | `v1.0.0` | เวอร์ชันเริ่มต้นของโปรเจกต์ |
| **Compiler** | Zig | `0.17.1` | Cross-compile ไบนารี ARMv7 (`arm-linux-gnueabihf`) แบบ Static (`/mnt/dev/zig017/zig`) |
| **Compiler** | ARM GNU Toolchain (`arm-none-linux-gnueabihf-gcc`) | *(ระบุเวอร์ชันที่ติดตั้ง)* | คอมไพล์ SQLite Amalgamation (`-static`) และ `sqlite3_arm` |
| **Framework / Layer** | HTTP Control Plane | *(ระบุเวอร์ชัน/โมดูล)* | พอร์ต `8090` สำหรับรับส่งคำสั่ง/สถานะ JSON |
| **Framework / Layer** | ZeroMQ (`libzmq` / ZMQ binding) | *(ระบุเวอร์ชันที่ลิงก์)* | พอร์ต `9090` สำหรับสื่อสารและควบคุมทรัพยากร |
| **Database Engine** | SQLite3 (C Amalgamation + CLI) | *(ระบุเวอร์ชัน SQLite3)* | ฐานข้อมูล `sdr_state.db` บน `/tmp` RAM Disk (`WAL` mode) |
| **SDR / IIO Layer** | `libiio` / ADI Kuiper Linux / Linaro | *(ระบุเวอร์ชัน OS/libiio)* | รันบน ZedBoard (Xilinx Zynq-7000 ARMv7) + AD9361 / FMCOMMS3 |

---

## โครงสร้างโปรเจกต์

```text
spider_work/
├── README.md                   # เอกสารภาพรวมและคู่มือติดตั้ง/รันระบบ
├── .gitignore                  # รายการไฟล์ที่ยกเว้นไม่นำขึ้น Git
├── db/
│   └── init_sdr.sql            # สคีมาฐานข้อมูล SQLite (sdr_lease, sdr_params, lease_log)
├── src/
│   ├── spider_node.zig         # ซอร์สโค้ดหลัก (HTTP / ZeroMQ / IIO / SQLite)
│   └── sdr_lease_stdin.zig     # โมดูลจัดการสิทธิ์การใช้งาน (Exclusive Lease)
├── scripts/
│   ├── init_spider.sh          # สคริปต์ mount พาร์ทิชัน, เตรียม RAM Disk และรัน service
│   └── parse_iio_xml.py        # สคริปต์แยกพารามิเตอร์จาก zedboard_iio.xml เข้า sdr_params
└── config/
    └── zedboard_iio_sample.xml # โครงสร้างไฟล์ XML อ้างอิงจาก libiio
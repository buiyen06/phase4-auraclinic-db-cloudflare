# AuraClinic — Phase 4A: Database Engineering & Performance Optimization

> **Trạng thái hiện tại:** `HOÀN TẤT PHASE 4A — READY FOR MENTOR REVIEW (ĐÃ SEED 10.000 DÒNG THẬT, PASS 5/5 PYTEST, BENCHMARK < 1MS, ĐẦY ĐỦ BẰNG CHỨNG & BÀI BẢO VỆ)`  
> *(Tuyệt đối chưa triển khai Phase 4B Frontend / Cloudflare Workers cho đến khi Mentor chấm Phase 4A đạt PASS.)*

---

## 1. Giới thiệu dự án & Mục tiêu Phase 4A
**AuraClinic** là hệ thống quản lý chuỗi phòng khám chăm sóc sức khỏe và trị liệu đa chi nhánh (Quận 1 — TP.HCM, Cầu Giấy — Hà Nội, Hải Châu — Đà Nẵng).

Phase 4A tập trung xây dựng tầng **PostgreSQL Database trên Supabase** (`pfxnkgtchtnglqborrzx`, region Singapore `ap-southeast-1`):
1. Chuẩn hóa dữ liệu **10 bảng (3NF)** bằng kiểu chuẩn (`BIGINT IDENTITY`, `UUID`, `TIMESTAMPTZ`, tiền `BIGINT` không dùng `FLOAT`).
2. Chống đặt trùng lịch giao nhau ở tầng nhân PostgreSQL bằng **`extensions.btree_gist` + `tstzrange(..., '[)')` + `EXCLUDE USING gist`**.
3. Bảo toàn **Snapshot** giá/thời lượng lúc đặt lịch và **Soft Delete** dịch vụ (`ON DELETE RESTRICT`).
4. Chuẩn hóa khách hàng toàn chuỗi theo SĐT Việt Nam 10 chữ số (`normalize_vn_phone`, `UNIQUE`).
5. Quản lý State Machine trạng thái lịch hẹn (`booked -> deposit_paid -> completed | cancelled`) và Sổ cái tiền bất biến **append-only** (`payment_transactions`, `status_history`) được bảo vệ bằng Trigger chặn `UPDATE`, `DELETE`, `TRUNCATE`.
6. Phân quyền đa vai trò **RLS** (`anon`, `branch_manager`, `hq_admin`) với Supabase Auth JWT thật.
7. Xây dựng **3 PostgreSQL Reporting RPC** tính toán KPI trực tiếp trong Database theo múi giờ `Asia/Ho_Chi_Minh`, tối ưu Covering/Partial Indexes đạt `< 1ms` thực thi trong PostgreSQL trên **10.000 lịch hẹn**.

---

## 2. Công nghệ sử dụng
- **Database & Auth:** Supabase PostgreSQL 17, Supabase Auth (JWT), Row Level Security (RLS), `btree_gist`
- **Data Engineering, QA & Benchmark:** Python 3.13, `psycopg[binary] 3.3.10`, `supabase 2.34.1`, `pytest 9.2.0`, `python-dotenv 1.2.4`, `pandas 3.1.2`

---

## 3. Cấu trúc thư mục
```text
phase4-auraclinic-db-cloudflare/
├── supabase/
│   ├── config.jsonc
│   └── migrations/
│       └── 001_auraclinic_schema.sql
├── scripts/
│   ├── seed_10k.py
│   ├── verify_data.py
│   ├── verify_kpis.py
│   ├── test_db_integrity.py
│   └── benchmark_queries.py
├── docs/
│   ├── db_schema_proof.png
│   ├── DATA_DICTIONARY.md
│   ├── LEARNING_GUIDE.md
│   ├── SQL_PRACTICE.sql
│   ├── DEFENSE_GUIDE.md
│   ├── KPI_VERIFICATION.md
│   ├── seed_summary.md
│   ├── pytest_results.txt
│   ├── explain_before.txt
│   └── explain_after.txt
├── .company/
├── DB_ARCHITECTURE.md
├── README.md
├── requirements.txt
├── .env.example
└── .gitignore
```

---

## 4. Hướng dẫn cài đặt & chạy cục bộ

### Bước 1: Tạo môi trường ảo Python & cài thư viện
```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install --upgrade pip
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
```

### Bước 2: Cấu hình biến môi trường
Sao chép `.env.example` thành `.env` (tuyệt đối **không** commit `.env`) và điền thông tin kết nối của project **AuraClinic** mới:
```env
SUPABASE_URL=
SUPABASE_ANON_KEY=
SUPABASE_SERVICE_ROLE_KEY=
DATABASE_URL=
BRANCH_MANAGER_EMAIL=
BRANCH_MANAGER_PASSWORD=
HQ_ADMIN_EMAIL=
HQ_ADMIN_PASSWORD=
```

### Bước 3: Chạy Migration, Seed 10.000 lịch hẹn, Kiểm tra & Benchmark
```powershell
# 1. Link & đẩy migration lên project AuraClinic mới
npx supabase link --project-ref <AURACLINIC_REF>
npx supabase db push --remote

# 2. Seed 3 chi nhánh, 15 chuyên viên, 18 dịch vụ, 3.000 khách hàng, 10.000 lịch hẹn
.\.venv\Scripts\python.exe scripts/seed_10k.py

# 3. Kiểm tra toàn vẹn dữ liệu & xuất docs/seed_summary.md
.\.venv\Scripts\python.exe scripts/verify_data.py

# 4. Đối chiếu độc lập 3 KPI & xuất docs/KPI_VERIFICATION.md
.\.venv\Scripts\python.exe scripts/verify_kpis.py

# 5. Chạy 5 bài pytest bắt buộc trên Supabase thật
.\.venv\Scripts\python.exe -m pytest -v scripts/test_db_integrity.py

# 6. Đo EXPLAIN (ANALYZE, BUFFERS) trước & sau tối ưu Index
.\.venv\Scripts\python.exe scripts/benchmark_queries.py
```

---

## 5. Giải thích 3 KPI quản trị (tính theo `Asia/Ho_Chi_Minh`)
1. **Thực thu ròng (`rpc_net_revenue`):** $\sum \text{deposit} + \sum \text{final\_payment} - \sum \text{refund}$ tính trực tiếp trên `payment_transactions` theo biên ngày nửa mở `[from, to)`.
2. **Top chuyên viên (`rpc_top_practitioners`):** Đếm số lịch `'completed'` và tổng doanh thu từ giá snapshot trên `appointments` (không JOIN làm nhân đôi số ca, không dùng giá hiện tại của `services`).
3. **Repeat Customer Rate (`rpc_repeat_customer_rate`):** Tỷ lệ khách hàng duy nhất (`customer_id`) có $\ge 2$ lịch `'completed'` trên tổng khách hàng có $\ge 1$ lịch `'completed'` trong kỳ & chi nhánh lọc (mẫu số `0` trả về `0.00%`).

---

## 6. Kết quả kiểm thử & hiệu năng thực tế

### Dữ liệu đã seed thật (`docs/seed_summary.md`)
- `branches`: **3** | `practitioners`: **15** | `services`: **18** (2 đã Soft Delete) | `service_price_history`: **21**
- `customers`: **3,000** (299 khách đặt xuyên nhiều chi nhánh)
- `appointments`: **10,000** (7,174 `completed`, 1,005 `deposit_paid`, 803 `booked`, 1,018 `cancelled`; sau chạy pytest có thêm 7 fixture rows ở năm 2027)
- `appointment_items`: **14,549** | `payment_transactions`: **14,016** | `status_history`: **24,450**
- `verify_data.py`: **13/13 kiểm tra PASS (0 lỗi toàn vẹn)**

### Kết quả `pytest` thật (`docs/pytest_results.txt`)
- **5/5 PASSED (0 failed, 0 skipped) trong 20.32s:** Concurrency/Overlap (`23P01`), Snapshot & Soft Delete, Anti-Delete/Update/Truncate Triggers, Multi-Branch RLS (JWT thật), và RPC Reporting Accuracy (đối chiếu độc lập `verify_kpis.py` sai lệch **0** trên 6 kịch bản × 3 KPI).

### Kết quả hiệu năng `EXPLAIN (ANALYZE, BUFFERS)` (`docs/explain_before.txt` & `docs/explain_after.txt`)
- **KPI 1 (Thực thu ròng Q1 Q3/2026):** `2.393 ms` (`2,830` buffers, `Index Scan`) → **`0.600 ms`** (`12` buffers, `Index Only Scan`) — đạt mục tiêu `< 25ms`.
- **KPI 2 (Top chuyên viên Q1 Q3/2026):** `2.711 ms` (`2,063` buffers, `Index Scan`) → **`0.385 ms`** (`20` buffers, `Index Only Scan`) — đạt mục tiêu `< 25ms`.
- **KPI 3 (Repeat Customer Rate Q1 Q3/2026):** `2.812 ms` (`2,052` buffers, `Index Scan`) → **`0.524 ms`** (`9` buffers, `Index Only Scan`) — đạt mục tiêu `< 25ms`.

*(Ghi chú: Thời gian trên là PostgreSQL Execution Time nội tại; độ trễ mạng Client-to-Singapore RTT trung bình ~44–53 ms.)*

---

## 7. Các giả định nghiệp vụ & giới hạn hiện tại
- State Machine cho phép chuyển `booked -> completed` trực tiếp khi khách thanh toán đủ 100% tại quầy (`net_paid = total_amount`).
- Repeat Customer Rate tính trong phạm vi khoảng thời gian và chi nhánh đang lọc.
- `branch_manager` gọi RPC với `p_branch_id` chi nhánh khác bị từ chối với `SQLSTATE 42501`.
- **Trạng thái Phase 4B:** Chưa triển khai. Dự án đang ở bước hoàn tất thủ tục bàn giao Phase 4A cho Mentor thẩm định.

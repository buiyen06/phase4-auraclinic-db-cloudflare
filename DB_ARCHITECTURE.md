# DB_ARCHITECTURE.md — HỒ SƠ BẢO VỆ THIẾT KẾ DATABASE AURACLINIC (PHASE 4A)

> **Trạng thái tài liệu:** `ĐÃ CÓ ĐẦY ĐỦ BẰNG CHỨNG & ẢNH SUPABASE THẬT — CHỜ FOUNDER TỰ VIẾT 4 CÂU TRẢ LỜI BẢO VỆ`

---

## 1. Tổng quan hệ thống
**AuraClinic** là hệ thống quản lý chuỗi phòng khám chăm sóc sức khỏe và trị liệu đa chi nhánh (Quận 1 — TP.HCM, Cầu Giấy — Hà Nội, Hải Châu — Đà Nẵng) triển khai trên **Supabase PostgreSQL 17** (`project_ref: pfxnkgtchtnglqborrzx`, region `ap-southeast-1`).

Phase 4A tập trung xây dựng và kiểm chứng toàn diện tầng Database: chuẩn hóa 3NF, bảo toàn lịch sử giá và Soft Delete dịch vụ, chống đặt trùng lịch ngay tại nhân PostgreSQL, chuẩn hóa SĐT khách hàng xuyên chi nhánh, sổ cái tài chính append-only, phân quyền RLS đa vai trò với Supabase Auth JWT, 3 PostgreSQL Reporting RPCs (`Asia/Ho_Chi_Minh`) và tối ưu Index đạt dưới 25ms trên tập dữ liệu 10.000 lịch hẹn.

---

## 2. Yêu cầu nghiệp vụ cốt lõi
1. **Đa chi nhánh & Chuyên viên:** 3 chi nhánh (`Q1_HCM`, `CG_HN`, `HC_DN`); 15 chuyên viên làm việc cố định tại 1 chi nhánh, có khung giờ làm việc (`08:30–20:30`), ngày làm việc và trạng thái `is_active`.
2. **Danh mục dịch vụ & Lịch sử giá:** 18 dịch vụ (`SVC-01`..`SVC-18`) có giá/thời lượng thay đổi theo thời gian; lịch hẹn cũ giữ nguyên giá & thời lượng tại thời điểm đặt; dịch vụ ngừng kinh doanh xử lý bằng Soft Delete (`is_active = FALSE`, `discontinued_at`) và bị cấm xóa vật lý khi đã có lịch hẹn.
3. **Chống đặt trùng lịch (Concurrency):** Một lịch hẹn chọn 1 hoặc nhiều dịch vụ nối tiếp; hai request đặt giao nhau trên cùng 1 chuyên viên tại cùng thời điểm bị PostgreSQL chặn ở tầng DB (`SQLSTATE 23P01`), trong khi hai lịch liền kề hoặc lịch đã `cancelled` không chặn nhau.
4. **Khách hàng xuyên chi nhánh:** 3.000 khách hàng định danh duy nhất qua SĐT Việt Nam 10 chữ số chuẩn hóa, đặt xuyên nhiều chi nhánh vẫn giữ 1 `customer_id`.
5. **State Machine & Sổ cái tiền:** Lịch đi qua `booked -> deposit_paid -> completed` (hoặc `booked -> completed` khi trả đủ 100%) / `cancelled`; sổ cái `payment_transactions` append-only (`deposit`, `final_payment`, `refund`) được bảo vệ cùng `status_history` trước `UPDATE`, `DELETE`, `TRUNCATE`.
6. **Phân quyền đa vai trò (RLS):** `anon` chỉ đọc danh mục hoạt động & đặt lịch qua RPC an toàn; `branch_manager` bị cách ly theo `branch_id`; `hq_admin` xem toàn chuỗi.
7. **3 Báo cáo quản trị (RPC):** Tính trong PostgreSQL theo múi giờ `Asia/Ho_Chi_Minh` với mục tiêu `< 25ms` trên 10.000 lịch hẹn.

---

## 3. Kiến trúc Database (10 bảng chuẩn 3NF + Schema `private`)
Triển khai sạch tại [`supabase/migrations/001_auraclinic_schema.sql`](supabase/migrations/001_auraclinic_schema.sql) gồm **10 bảng** trong schema `public`, **3 kiểu ENUM** (`appointment_status`, `payment_transaction_type`, `staff_role`), extension `btree_gist` (trong schema `extensions`), và schema `private` (không expose ra Data API):

1. `branches` — Danh mục chi nhánh (3 dòng)
2. `practitioners` — Đội ngũ chuyên viên (15 dòng)
3. `customers` — Hồ sơ khách hàng chuẩn hóa SĐT (3.000 dòng)
4. `services` — Danh mục dịch vụ & Soft Delete (18 dòng: 16 hoạt động, 2 ngừng bán)
5. `service_price_history` — Nhật ký thay đổi giá/thời lượng danh mục (21 dòng)
6. `staff_profiles` — Phân quyền nhân sự gắn với `auth.users` (2 tài khoản sandbox)
7. `appointments` — Lịch hẹn trung tâm (10.000 dòng seed năm 2026 + 7 dòng fixture test năm 2027)
8. `appointment_items` — Chi tiết N–N lịch hẹn – dịch vụ & Snapshot (14.549 dòng seed)
9. `payment_transactions` — Sổ cái giao dịch tiền bất biến (14.016 dòng seed)
10. `status_history` — Nhật ký chuyển trạng thái bất biến (24.450 dòng seed)

*(Chi tiết từng cột, kiểu dữ liệu, ý nghĩa xem tại [`docs/DATA_DICTIONARY.md`](docs/DATA_DICTIONARY.md).)*

---

## 4. Data Dictionary tóm tắt

| Bảng | Khóa chính | Khóa ngoại & Ràng buộc chính | Vai trò cốt lõi |
|---|---|---|---|
| `branches` | `id BIGINT` | `code UNIQUE`, `close_time > open_time` | 3 chi nhánh phòng khám |
| `practitioners` | `id BIGINT` | `branch_id -> branches(id)`, `UNIQUE(id, branch_id)` | 15 chuyên viên cố định chi nhánh |
| `customers` | `id BIGINT` | `phone_normalized TEXT UNIQUE CHECK ~ '^0[35789][0-9]{8}$'` | 3.000 khách hàng toàn chuỗi |
| `services` | `id BIGINT` | `code UNIQUE`, `current_price > 0`, `chk_services_soft_delete_sync` | 18 dịch vụ & Soft Delete |
| `service_price_history` | `id BIGINT` | `service_id -> services(id) ON DELETE RESTRICT` | Log tăng/giảm giá danh mục |
| `staff_profiles` | `id UUID` | `id -> auth.users(id)`, `branch_id -> branches(id)`, `chk_staff_role_branch` | Phân quyền RLS `hq_admin` / `branch_manager` |
| `appointments` | `id BIGINT` | `fk_appointments_practitioner_branch`, `excl_appointments_no_overlap`, `UNIQUE(id, branch_id)` | Lịch hẹn, khoảng `[start_time, end_time)` & tổng snapshot |
| `appointment_items` | `id BIGINT` | `appointment_id`, `service_id ON DELETE RESTRICT`, `UNIQUE(appointment_id, sequence_order)` | Chi tiết N–N + `unit_price_snapshot` & `duration_minutes_snapshot` |
| `payment_transactions` | `id BIGINT` | `fk_pt_appointment_branch (appointment_id, branch_id)` | Sổ cái tiền append-only |
| `status_history` | `id BIGINT` | `fk_sh_appointment_branch (appointment_id, branch_id)` | Nhật ký đổi trạng thái append-only |

---

## 5. Sơ đồ ERD (Mermaid `erDiagram` khớp 100% với Migration)

```mermaid
erDiagram
    branches ||--o{ practitioners : "co_chuyen_vien"
    branches ||--o{ staff_profiles : "quan_ly_boi"
    branches ||--o{ appointments : "to_chuc_lich"
    practitioners ||--o{ appointments : "phu_trach"
    customers ||--o{ appointments : "dat_lich"
    appointments ||--|{ appointment_items : "gom_dich_vu"
    services ||--o{ appointment_items : "duoc_chon_trong"
    services ||--o{ service_price_history : "lich_su_gia"
    appointments ||--o{ payment_transactions : "so_cai_tien"
    appointments ||--o{ status_history : "nhat_ky_trang_thai"

    branches {
        bigint id PK
        text code UK
        text name
        text address
        varchar phone
        text timezone
        time open_time
        time close_time
        boolean is_active
    }

    practitioners {
        bigint id PK
        bigint branch_id FK
        text full_name
        text specialty
        time work_start_time
        time work_end_time
        smallint[] working_days
        boolean is_active
    }

    customers {
        bigint id PK
        text phone_normalized UK
        text full_name
        text email
    }

    services {
        bigint id PK
        text code UK
        text name
        bigint current_price
        integer current_duration_minutes
        boolean is_active
        timestamptz discontinued_at
        timestamptz deleted_at
    }

    service_price_history {
        bigint id PK
        bigint service_id FK
        bigint old_price
        bigint new_price
        integer old_duration_minutes
        integer new_duration_minutes
        uuid changed_by FK
        timestamptz changed_at
    }

    staff_profiles {
        uuid id PK
        text full_name
        text email UK
        staff_role role
        bigint branch_id FK
        boolean is_active
    }

    appointments {
        bigint id PK
        text booking_code UK
        bigint branch_id FK
        bigint practitioner_id FK
        bigint customer_id FK
        timestamptz start_time
        timestamptz end_time
        integer total_duration_minutes
        bigint total_amount
        appointment_status status
        timestamptz cancelled_at
        timestamptz completed_at
    }

    appointment_items {
        bigint id PK
        bigint appointment_id FK
        bigint service_id FK
        integer sequence_order
        text service_name_snapshot
        bigint unit_price_snapshot
        integer duration_minutes_snapshot
    }

    payment_transactions {
        bigint id PK
        bigint appointment_id FK
        bigint branch_id FK
        payment_transaction_type transaction_type
        bigint amount
        text payment_method
        timestamptz transacted_at
        uuid recorded_by FK
    }

    status_history {
        bigint id PK
        bigint appointment_id FK
        bigint branch_id FK
        appointment_status old_status
        appointment_status new_status
        text reason
        uuid changed_by FK
        timestamptz changed_at
    }
```

---

## 6. Kết quả kiểm thử thực tế trên Supabase (`docs/pytest_results.txt`)
- **Tổng số test:** `5` | **PASS:** `5` | **FAIL:** `0` | **SKIP:** `0` (`20.32s`)
1. `test_01_concurrency_overlap_exclusion_and_cancellation_release`: **PASSED** (5 luồng đồng thời với `ThreadPoolExecutor` + `Barrier`: 1 thành công, 4 thất bại đúng `SQLSTATE 23P01` với constraint `excl_appointments_no_overlap`; liền kề OK; khác chuyên viên cùng giờ OK; hủy lịch & đặt lại thành công).
2. `test_02_historical_snapshot_and_soft_delete`: **PASSED** (450.000đ / 60p giữ nguyên sau khi tăng danh mục lên 600.000đ / 90p; lịch mới áp dụng 600.000đ / 90p; Soft Delete chặn đặt mới & `DELETE services` bị chặn bởi `ForeignKeyViolation`).
3. `test_03_anti_delete_immutable_ledger_and_over_refund_guard`: **PASSED** (`DELETE`, `UPDATE`, `TRUNCATE` trên `payment_transactions` & `status_history` đều bị chặn bởi `SQLSTATE 42501`; hoàn tiền vượt mức & race condition 2 luồng hoàn tiền đồng thời bị chặn).
4. `test_04_multi_branch_rls_real_jwt`: **PASSED** (JWT thật của `branch_manager` Q1 đọc Q1, trả về `0` dòng ở Cầu Giấy/Hải Châu, `UPDATE` Hà Nội không tác động dòng nào, chặn tự nâng `role`/`branch_id`, chặn sửa `total_amount`/`customer_id`, chặn RPC chi nhánh khác; `anon` không đọc được `appointments`/`customers`; `hq_admin` đọc cả 3 chi nhánh).
5. `test_05_rpc_reporting_accuracy_and_timezone_boundary`: **PASSED** (3 RPC khớp 100% với phép tính Python độc lập dùng `int`/`Decimal`, kiểm chứng ranh giới nửa đêm `Asia/Ho_Chi_Minh`).

---

## 7. Bằng chứng hiệu năng `EXPLAIN (ANALYZE, BUFFERS)` thực tế (`< 25ms`)

Truy vấn báo cáo doanh thu chi nhánh Q1 (`branch_id = 4`) quý 3/2026 (`2026-07-01` .. `2026-09-30` giờ `Asia/Ho_Chi_Minh`):

### Trước tối ưu (nguyên văn từ `docs/explain_before.txt`):
```text
Aggregate  (cost=434.29..434.31 rows=1 width=56) (actual time=2.320..2.321 rows=1 loops=1)
  Buffers: shared hit=2830
  ->  Index Scan using idx_payment_transactions_appointment_time on payment_transactions pt  (cost=0.29..399.04 rows=1566 width=12) (actual time=0.296..2.007 rows=1571 loops=1)
        Index Cond: ((transacted_at >= '2026-06-30 17:00:00+00'::timestamp with time zone) AND (transacted_at < '2026-09-30 17:00:00+00'::timestamp with time zone))
        Filter: (branch_id = 4)
        Rows Removed by Filter: 2083
        Buffers: shared hit=2830
Planning Time: 0.145 ms
Execution Time: 2.370 ms
```
*(5-Run Median Execution Time: `2.393 ms`)*

### Sau tối ưu với Covering Index `idx_pt_branch_transacted_inc` (nguyên văn từ `docs/explain_after.txt`):
```text
Aggregate  (cost=81.77..81.79 rows=1 width=56) (actual time=0.537..0.537 rows=1 loops=1)
  Buffers: shared hit=12
  ->  Index Only Scan using idx_pt_branch_transacted_inc on payment_transactions pt  (cost=0.29..46.52 rows=1566 width=12) (actual time=0.021..0.274 rows=1571 loops=1)
        Index Cond: ((branch_id = 4) AND (transacted_at >= '2026-06-30 17:00:00+00'::timestamp with time zone) AND (transacted_at < '2026-09-30 17:00:00+00'::timestamp with time zone))
        Heap Fetches: 0
        Buffers: shared hit=12
Planning Time: 0.179 ms
Execution Time: 0.600 ms
```
*(5-Run Median Execution Time: `0.600 ms`)*

### Bảng tổng hợp hiệu năng 3 báo cáo (5 lần đo/báo cáo):
| Báo cáo | Scan Type Trước | Buffers Trước | Median Trước | Scan Type Sau | Buffers Sau | Median Sau | Cải thiện | Mục tiêu `< 25ms` |
|---|---|---:|---:|---|---:|---:|---:|---|
| KPI 1: Thực thu ròng | `Index Scan` (lọc bỏ 2.083 dòng) | 2,830 | 2.393 ms | `Index Only Scan` (`Heap Fetches: 0`) | **12** | **0.600 ms** | **3.99x** (-99.58% buffers) | **Đạt** |
| KPI 2: Top chuyên viên | `Index Scan` (lọc bỏ 3.576 dòng) | 2,063 | 2.711 ms | `Index Only Scan` (`Heap Fetches: 0`) | **20** (9 ở `appointments`) | **0.385 ms** | **7.04x** | **Đạt** |
| KPI 3: Repeat Customer Rate | `Index Scan` (lọc bỏ 3.576 dòng) | 2,052 | 2.812 ms | `Index Only Scan` (`Heap Fetches: 0`) | **9** | **0.524 ms** | **5.37x** (-99.56% buffers) | **Đạt** |

---

## 8. Ảnh chụp màn hình Supabase Schema Visualizer
![AuraClinic Supabase Schema Proof](docs/db_schema_proof.png)
*(Ảnh chụp thực tế từ Supabase Schema Visualizer của project Free `AuraClinic` — `pfxnkgtchtnglqborrzx`, thể hiện đầy đủ 10 bảng `public` và các đường khóa ngoại thực tế.)*

---

## 9. Trả lời 4 Câu hỏi Bảo vệ Thiết kế (Phần Founder tự viết bằng lời của mình)

> **Lưu ý cho Founder:** Các dữ kiện thật cần trích dẫn nằm ngay tại các mục 3–7 ở trên và [`docs/DEFENSE_GUIDE.md`](docs/DEFENSE_GUIDE.md). Bạn hãy tự viết phần trả lời bằng lời của mình vào 4 ô dưới đây trước khi nộp Mentor.

### Câu hỏi 1 — Bài toán Lịch sử giá & Dịch vụ ngừng bán
*[CHỜ FOUNDER TỰ VIẾT BẰNG LỜI CỦA BẠN]*

### Câu hỏi 2 — Bài toán Đua tranh Đặt trùng giờ (Concurrency 2ms)
*[CHỜ FOUNDER TỰ VIẾT BẰNG LỜI CỦA BẠN]*

### Câu hỏi 3 — Bài toán Sổ cái Tiền & Phân quyền RLS Đa Chi Nhánh
*[CHỜ FOUNDER TỰ VIẾT BẰNG LỜI CỦA BẠN]*

### Câu hỏi 4 — Phân tích Hiệu năng `EXPLAIN (ANALYZE, BUFFERS)` thực tế trên 10.000 dòng
*[CHỜ FOUNDER TỰ VIẾT BẰNG LỜI CỦA BẠN]*

---

## 10. Các giả định và giới hạn
1. State Machine cho phép chuyển thẳng `booked -> completed` khi khách thanh toán đủ 100% tại quầy (`net_paid = total_amount`), bên cạnh luồng chuẩn `booked -> deposit_paid -> completed`.
2. KPI 3 (`rpc_repeat_customer_rate`) tính trong khoảng ngày `[p_from_date, p_to_date]` và phạm vi chi nhánh đang lọc (`>= 2` ca `completed` / `>= 1` ca `completed`, mẫu số `0` trả về `0.00%`).
3. `branch_manager` truyền `p_branch_id` của chi nhánh khác vào Reporting RPC bị PostgreSQL từ chối chủ động bằng `SQLSTATE 42501`.
4. Trigger & `REVOKE` ngăn mọi tài khoản ứng dụng sửa/xóa/truncate sổ cái; quản trị mức superuser ở hạ tầng DB vẫn có quyền DDL theo kiến trúc PostgreSQL chuẩn.
5. Sau khi chạy bộ test tích hợp thật trên Supabase, có thêm 7 bản ghi fixture năm 2027 (6 `cancelled`, 1 `completed`) tồn tại tách biệt khỏi 10.000 lịch hẹn năm 2026 phục vụ seed & benchmark.

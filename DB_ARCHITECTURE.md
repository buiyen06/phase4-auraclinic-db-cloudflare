# DB_ARCHITECTURE.md — HỒ SƠ BẢO VỆ THIẾT KẾ DATABASE AURACLINIC (PHASE 4A)

> **Trạng thái:** Hoàn tất Phase 4A, chờ Mentor thẩm định. Mọi số liệu trong tài liệu được lấy từ lần chạy thật trên Supabase project `AuraClinic`. Phần diễn đạt trả lời bốn câu hỏi bảo vệ (mục 11) do sinh viên tự viết và xác nhận.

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

## 6. Cơ chế thiết kế cốt lõi

| Vấn đề nghiệp vụ | Cơ chế trong Database | Đối tượng thực tế |
|---|---|---|
| Lịch sử giá và thời lượng | Snapshot trên từng dòng chi tiết lịch hẹn; tổng tiền và `end_time` của lịch hẹn được tính từ snapshot | `appointment_items.unit_price_snapshot`, `duration_minutes_snapshot`, `service_name_snapshot`; trigger `trg_appointment_items_validate_insert`, `trg_appointment_items_no_row_mutation` |
| Dịch vụ ngừng bán | Soft Delete, cấm xóa vật lý dịch vụ đã phát sinh lịch hẹn | `services.is_active`, `discontinued_at`, `deleted_at`; `appointment_items.service_id ... ON DELETE RESTRICT`; `chk_services_soft_delete_sync` |
| Chống đặt trùng lịch | Exclusion Constraint trên khoảng thời gian nửa mở, chỉ áp dụng cho lịch chưa hủy | `excl_appointments_no_overlap` (`btree_gist`, `tstzrange(start_time, end_time, '[)')`, `WHERE status <> 'cancelled'`) |
| Đúng chi nhánh của chuyên viên | Khóa ngoại kép | `fk_appointments_practitioner_branch (practitioner_id, branch_id)` tham chiếu `practitioners(id, branch_id)` |
| Đặt lịch nguyên tử | Một transaction: kiểm tra chi nhánh, chuyên viên, dịch vụ, giờ làm việc, upsert khách, tạo lịch và chi tiết | `create_public_booking()` |
| Hồ sơ khách duy nhất | Chuẩn hóa SĐT trước khi lưu, `UNIQUE`, upsert | `normalize_vn_phone()`, `trg_customers_normalize_phone`, `customers_phone_normalized_key`, `chk_customers_phone_format` |
| State Machine | `booked -> deposit_paid -> completed`, `booked -> completed` (thanh toán đủ), `booked/deposit_paid -> cancelled`; trạng thái cuối bị khóa | `trg_appointments_state_machine`, `trg_appointments_log_status_history` |
| Sổ cái bất biến | Chỉ thêm bản ghi; chặn UPDATE, DELETE, TRUNCATE; khóa dòng lịch hẹn khi ghi giao dịch để chống thu hoặc hoàn vượt mức | `payment_transactions`, `status_history`; `trg_payment_transactions_no_row_mutation`, `trg_payment_transactions_no_truncate`, `trg_status_history_no_row_mutation`, `trg_status_history_no_truncate`, `trg_validate_payment_transaction` |
| Phân quyền đa chi nhánh | RLS dựa trên `auth.uid()` và `staff_profiles`, không dùng `user_metadata`; trigger chặn tự nâng quyền | `private.is_hq_admin()`, `private.current_staff_branch_id()`, `private.current_staff_role()`; policy `appointments_staff_select`, `appointments_staff_update`, `pt_staff_select`, `pt_staff_insert`, `sh_staff_select`; `trg_staff_profiles_protect_escalation` |

---

## 7. Ba báo cáo quản trị (PostgreSQL RPC) và kết quả kiểm chứng

Cả ba hàm tính trực tiếp trong PostgreSQL, lọc theo ngày Việt Nam (`Asia/Ho_Chi_Minh`) bằng khoảng nửa mở `[từ ngày 00:00, đến ngày + 1 00:00)` áp dụng trực tiếp lên cột `TIMESTAMPTZ`, chạy `SECURITY INVOKER` nên chịu RLS; `branch_manager` truyền chi nhánh khác sẽ bị từ chối `42501`.

| RPC | Công thức | Nguồn dữ liệu |
|---|---|---|
| `rpc_net_revenue` | Thực thu ròng = tổng `deposit` + tổng `final_payment` − tổng `refund` | `payment_transactions.transacted_at` |
| `rpc_top_practitioners` | Xếp hạng theo doanh thu hoàn thành giảm dần, rồi số ca giảm dần; doanh thu lấy từ `appointments.total_amount` (tổng snapshot); mỗi lịch chỉ đếm một ca | `appointments` có `status = 'completed'` |
| `rpc_repeat_customer_rate` | Tỷ lệ = khách có từ 2 lịch `completed` / khách có từ 1 lịch `completed` trong kỳ và phạm vi lọc; mẫu số 0 trả `0.00` | `appointments` có `status = 'completed'`, theo `customer_id` |

Kết quả đối chiếu độc lập bằng Python (`int`/`Decimal`, không dùng RPC làm giá trị kỳ vọng) trong `docs/KPI_VERIFICATION.md`: 6 kịch bản (toàn chuỗi cả năm 2026, toàn chuỗi quý 3, kỳ không có dữ liệu, từng chi nhánh) × 3 KPI, **sai lệch 0**. Số liệu toàn chuỗi năm 2026: thực thu ròng **5.349.290.000 VNĐ** (thu 5.478.990.000, hoàn 129.700.000); tỷ lệ khách quay lại **66,45%** (1.834 / 2.760).

---

## 8. Kết quả kiểm thử thực tế trên Supabase (`docs/pytest_results.txt`)
- **Tổng số test:** `5` | **PASS:** `5` | **FAIL:** `0` | **SKIP:** `0` (`20.32s`)
1. `test_01_concurrency_overlap_exclusion_and_cancellation_release`: **PASSED** (5 luồng đồng thời với `ThreadPoolExecutor` + `Barrier`: 1 thành công, 4 thất bại đúng `SQLSTATE 23P01` với constraint `excl_appointments_no_overlap`; liền kề OK; khác chuyên viên cùng giờ OK; hủy lịch & đặt lại thành công).
2. `test_02_historical_snapshot_and_soft_delete`: **PASSED** (450.000đ / 60p giữ nguyên sau khi tăng danh mục lên 600.000đ / 90p; lịch mới áp dụng 600.000đ / 90p; Soft Delete chặn đặt mới & `DELETE services` bị chặn bởi `ForeignKeyViolation`).
3. `test_03_anti_delete_immutable_ledger_and_over_refund_guard`: **PASSED** (`DELETE`, `UPDATE`, `TRUNCATE` trên `payment_transactions` & `status_history` đều bị chặn bởi `SQLSTATE 42501`; hoàn tiền vượt mức & race condition 2 luồng hoàn tiền đồng thời bị chặn).
4. `test_04_multi_branch_rls_real_jwt`: **PASSED** (JWT thật của `branch_manager` Q1 đọc Q1, trả về `0` dòng ở Cầu Giấy/Hải Châu, `UPDATE` Hà Nội không tác động dòng nào, chặn tự nâng `role`/`branch_id`, chặn sửa `total_amount`/`customer_id`, chặn RPC chi nhánh khác; `anon` không đọc được `appointments`/`customers`; `hq_admin` đọc cả 3 chi nhánh).
5. `test_05_rpc_reporting_accuracy_and_timezone_boundary`: **PASSED** (3 RPC khớp 100% với phép tính Python độc lập dùng `int`/`Decimal`, kiểm chứng ranh giới nửa đêm `Asia/Ho_Chi_Minh`).

---

## 9. Bằng chứng hiệu năng `EXPLAIN (ANALYZE, BUFFERS)` thực tế (`< 25ms`)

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

## 10. Ảnh chụp màn hình Supabase Schema Visualizer
![AuraClinic Supabase Schema Proof](docs/db_schema_proof.png)
*(Ảnh chụp thực tế từ Supabase Schema Visualizer của project Free `AuraClinic` — `pfxnkgtchtnglqborrzx`, thể hiện đầy đủ 10 bảng `public` và các đường khóa ngoại thực tế.)*

---

## 11. Trả lời 4 câu hỏi bảo vệ thiết kế Database AuraClinic

### Câu 1. Bài toán lịch sử giá và dịch vụ ngừng bán

Trong hệ thống AuraClinic, em thiết kế bảng `services` để lưu thông tin hiện tại của dịch vụ, trong đó `current_price` là giá hiện tại và `current_duration_minutes` là thời lượng hiện tại.

Tuy nhiên, giá và thời lượng dịch vụ có thể thay đổi theo thời gian. Nếu chỉ lưu `service_id` trong lịch hẹn rồi JOIN với bảng `services` để lấy giá hiện tại thì dữ liệu của những lịch hẹn trong quá khứ sẽ bị sai.

Để giải quyết vấn đề này, em sử dụng cơ chế Snapshot trong bảng `appointment_items` với ba cột:

- `service_name_snapshot`: tên dịch vụ tại thời điểm đặt lịch.
- `unit_price_snapshot`: giá dịch vụ tại thời điểm đặt lịch.
- `duration_minutes_snapshot`: thời lượng dịch vụ tại thời điểm đặt lịch.

Ví dụ, khách hàng đặt dịch vụ với giá 450.000 đồng và thời lượng 60 phút. Sau đó, phòng khám tăng giá lên 600.000 đồng và thời lượng lên 90 phút.

Nhờ cơ chế Snapshot, lịch hẹn cũ vẫn giữ nguyên giá 450.000 đồng và thời lượng 60 phút, còn lịch hẹn mới sẽ áp dụng giá 600.000 đồng và thời lượng 90 phút.

Nếu JOIN với giá hiện tại trong bảng `services` để tính giá trị lịch hẹn cũ thì kết quả sẽ bị tính thừa 150.000 đồng.

Ngoài ra, em sử dụng bảng `service_price_history` để lưu lịch sử thay đổi giá và thời lượng dịch vụ, bao gồm giá cũ, giá mới, thời lượng cũ, thời lượng mới, người thay đổi và thời điểm thay đổi.

Đối với dịch vụ ngừng kinh doanh, em sử dụng Soft Delete bằng cách chuyển `is_active = FALSE` và ghi nhận thời điểm ngừng bán tại `discontinued_at`.

Khóa ngoại `service_id` trong bảng `appointment_items` sử dụng `ON DELETE RESTRICT` để ngăn việc xóa vật lý dịch vụ đã phát sinh lịch hẹn.

Kết quả kiểm thử `test_02_historical_snapshot_and_soft_delete` đã PASS, xác nhận giá và thời lượng lịch hẹn cũ không thay đổi, dịch vụ ngừng bán không thể được đặt mới và thao tác xóa vật lý bị Database từ chối.

Qua thiết kế này, em hiểu rằng dữ liệu danh mục hiện tại và dữ liệu giao dịch lịch sử cần được tách biệt để đảm bảo tính chính xác của báo cáo và khả năng truy xuất dữ liệu trong quá khứ.

### Câu 2. Bài toán đua tranh đặt trùng giờ — Concurrency 2ms

Trong hệ thống đặt lịch, một chuyên viên không thể phục vụ hai khách hàng trong cùng một khoảng thời gian.

Ban đầu, có thể nghĩ đến việc sử dụng `UNIQUE(practitioner_id, start_time)` để ngăn đặt trùng lịch. Tuy nhiên, cách này chỉ ngăn hai lịch hẹn có cùng thời điểm bắt đầu.

Ví dụ:

- Khách hàng A đặt từ 09:00 đến 10:00.
- Khách hàng B đặt từ 09:30 đến 10:30.

Hai lịch hẹn có thời điểm bắt đầu khác nhau nên không vi phạm UNIQUE, nhưng thực tế vẫn bị trùng 30 phút.

Nếu sử dụng SELECT để kiểm tra lịch trống trước khi INSERT thì vẫn có thể xảy ra Race Condition. Khi hai request gửi đến gần như đồng thời, cả hai đều có thể kiểm tra và nhận được kết quả rằng chuyên viên đang trống trước khi một trong hai giao dịch hoàn tất.

Vì vậy, em lựa chọn xử lý trực tiếp tại tầng PostgreSQL bằng Exclusion Constraint có tên `excl_appointments_no_overlap` trong bảng `appointments`.

Cơ chế này sử dụng extension `btree_gist` kết hợp với kiểu khoảng thời gian `tstzrange` để kiểm tra đồng thời hai điều kiện:

- Hai lịch hẹn thuộc cùng một `practitioner_id`.
- Khoảng thời gian từ `start_time` đến `end_time` của hai lịch hẹn giao nhau.

Khoảng thời gian được biểu diễn theo dạng `[)`, nghĩa là bao gồm thời điểm bắt đầu nhưng không bao gồm thời điểm kết thúc.

Ví dụ, lịch từ 09:00 đến 10:00 và lịch từ 10:00 đến 11:00 được phép tồn tại vì chúng không giao nhau.

Những lịch hẹn có trạng thái `cancelled` không còn chiếm khung giờ, giúp khách hàng khác có thể đặt lại.

Để kiểm chứng thiết kế, bộ kiểm thử sử dụng `ThreadPoolExecutor` kết hợp với `Barrier` để tạo 5 luồng đặt lịch đồng thời.

Kết quả thực tế được ghi nhận:

- 5 request đặt lịch đồng thời.
- 1 request thành công.
- 4 request bị PostgreSQL từ chối.
- Mã lỗi trả về: `SQLSTATE 23P01`.
- Hai lịch liền kề được phép tồn tại.
- Hai chuyên viên khác nhau có thể nhận lịch cùng giờ.
- Sau khi hủy lịch, hệ thống cho phép đặt lại khung giờ đó.

Bài kiểm thử `test_01_concurrency_overlap_exclusion_and_cancellation_release` đã PASS.

Em lựa chọn Exclusion Constraint vì đây là cơ chế bảo vệ tính toàn vẹn dữ liệu ngay tại Database, không phụ thuộc hoàn toàn vào Frontend hoặc Backend. Ngay cả khi nhiều người dùng gửi yêu cầu đồng thời, PostgreSQL vẫn đảm bảo không tồn tại hai lịch hẹn đang chiếm cùng một khoảng thời gian của một chuyên viên.

### Câu 3. Bài toán sổ cái tiền và phân quyền RLS đa chi nhánh

#### 3.1. Thiết kế sổ cái tài chính Append-only

Thay vì lưu duy nhất một cột số tiền đã thanh toán trong bảng `appointments`, em thiết kế bảng `payment_transactions` để lưu từng giao dịch tài chính phát sinh.

Các thông tin chính gồm:

- `appointment_id`: lịch hẹn phát sinh giao dịch.
- `branch_id`: chi nhánh thực hiện giao dịch.
- `transaction_type`: loại giao dịch.
- `amount`: số tiền giao dịch.
- `payment_method`: phương thức thanh toán.
- `transacted_at`: thời điểm giao dịch.
- `recorded_by`: người ghi nhận giao dịch.

Hệ thống hỗ trợ ba loại giao dịch là `deposit`, `final_payment` và `refund`, tương ứng với thu tiền cọc, thanh toán phần còn lại và hoàn tiền.

Ví dụ, khách hàng đặt cọc 200.000 đồng, thanh toán thêm 300.000 đồng và sau đó được hoàn lại 100.000 đồng.

Thực thu ròng của phòng khám là:

200.000 + 300.000 − 100.000 = 400.000 đồng.

Nếu chỉ lưu một cột số tiền thanh toán và liên tục cập nhật đè lên giá trị cũ thì hệ thống sẽ mất lịch sử các lần thu và hoàn tiền. Điều này gây khó khăn khi đối soát hoặc kiểm tra sai lệch tài chính.

Vì vậy, em sử dụng nguyên tắc Append-only, nghĩa là mỗi giao dịch mới được ghi thành một bản ghi mới, không sửa đè hoặc xóa giao dịch cũ.

Số tiền được lưu bằng kiểu `BIGINT` thay vì kiểu số thực để tránh sai số khi tính toán tiền Việt Nam.

Em cũng thiết kế bảng `status_history` để lưu lịch sử thay đổi trạng thái của lịch hẹn, bao gồm trạng thái cũ, trạng thái mới, lý do thay đổi, người thực hiện và thời điểm thực hiện.

Hai bảng `payment_transactions` và `status_history` được bảo vệ bằng Trigger và REVOKE để ngăn tài khoản ứng dụng thực hiện UPDATE, DELETE và TRUNCATE trái phép.

Kết quả kiểm thử `test_03_anti_delete_immutable_ledger_and_over_refund_guard` đã PASS. Các thao tác sửa, xóa và làm rỗng hai bảng đều bị từ chối với mã lỗi `SQLSTATE 42501`.

Hệ thống cũng đã kiểm thử thành công việc ngăn hoàn tiền vượt quá số tiền cho phép, kể cả khi có hai yêu cầu hoàn tiền đồng thời.

#### 3.2. Phân quyền RLS đa chi nhánh

AuraClinic có ba chi nhánh tại Quận 1, Cầu Giấy và Hải Châu. Vì vậy, dữ liệu cần được phân quyền để quản lý mỗi chi nhánh không thể truy cập trái phép dữ liệu của chi nhánh khác.

Em sử dụng Supabase Auth kết hợp với Row Level Security (RLS) của PostgreSQL.

Bảng `staff_profiles` lưu thông tin phân quyền thông qua các cột:

- `id`: UUID liên kết với `auth.users(id)`.
- `role`: vai trò của nhân sự.
- `branch_id`: chi nhánh được phân công quản lý.
- `is_active`: trạng thái hoạt động của tài khoản.

Hệ thống có ba nhóm quyền chính:

- `anon`: chỉ được đọc danh mục đang hoạt động và đặt lịch thông qua RPC an toàn, không được đọc trực tiếp lịch hẹn hoặc hồ sơ khách hàng.
- `branch_manager`: chỉ được truy cập và thực hiện các thao tác được phép đối với dữ liệu thuộc chi nhánh của mình.
- `hq_admin`: được truy cập dữ liệu của toàn bộ chuỗi phòng khám theo quyền được cấp.

Khi nhân viên đăng nhập, Supabase Auth cung cấp JWT để xác định danh tính tài khoản. Database đối chiếu thông tin nhân sự trong `staff_profiles` để xác định vai trò và chi nhánh được quản lý.

Việc phân quyền được thực hiện tại Database thay vì chỉ ẩn chức năng trên giao diện. Nhờ đó, người dùng không thể vượt quyền chỉ bằng cách thay đổi tham số gửi từ ứng dụng.

Kết quả kiểm thử `test_04_multi_branch_rls_real_jwt` bằng JWT thật đã PASS:

- Quản lý Quận 1 đọc được dữ liệu Quận 1.
- Truy vấn dữ liệu Cầu Giấy và Hải Châu trả về 0 dòng.
- UPDATE lịch hẹn tại Hà Nội không tác động đến bản ghi nào.
- Không thể tự nâng quyền hoặc thay đổi chi nhánh quản lý.
- Không thể tự ý sửa `total_amount` và `customer_id`.
- Gọi RPC báo cáo của chi nhánh khác bị từ chối.
- Người dùng ẩn danh không đọc được `appointments` và `customers`.
- `hq_admin` đọc được dữ liệu cả ba chi nhánh.

Qua thiết kế này, em hiểu rằng bảo mật dữ liệu cần được thực hiện ngay tại Database để hạn chế nguy cơ truy cập trái phép, đồng thời đảm bảo tính chính xác và khả năng truy vết của dữ liệu tài chính.

### Câu 4. Phân tích hiệu năng EXPLAIN (ANALYZE, BUFFERS) trên 10.000 lịch hẹn

Để kiểm tra hiệu năng thực tế, hệ thống sử dụng bộ dữ liệu gồm:

- 3 chi nhánh.
- 15 chuyên viên.
- 18 dịch vụ.
- 3.000 khách hàng.
- 10.000 lịch hẹn seed năm 2026.
- 14.549 bản ghi chi tiết dịch vụ.
- 14.016 bản ghi giao dịch thanh toán.
- 24.450 bản ghi lịch sử trạng thái.

Em lựa chọn truy vấn báo cáo thực thu ròng của chi nhánh Quận 1, có `branch_id = 4`, trong quý III năm 2026 để phân tích hiệu năng.

#### 4.1. Kết quả trước khi tối ưu

Kết quả EXPLAIN (ANALYZE, BUFFERS):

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

Trước khi tối ưu, PostgreSQL sử dụng `Index Scan` thông qua chỉ mục `idx_payment_transactions_appointment_time`.

Chỉ mục hỗ trợ tìm kiếm theo khoảng thời gian, nhưng điều kiện `branch_id = 4` vẫn phải được lọc sau đó.

Kết quả là PostgreSQL phải loại bỏ thêm 2.083 dòng không thuộc chi nhánh cần báo cáo.

Số Shared Buffers Hit là 2.830 và thời gian thực thi là 2,370 ms. Trung vị của 5 lần đo là 2,393 ms.

#### 4.2. Kết quả sau khi tối ưu

Em sử dụng Covering Index có tên `idx_pt_branch_transacted_inc` để hỗ trợ truy vấn theo chi nhánh và thời gian, đồng thời cung cấp dữ liệu cần thiết cho báo cáo ngay từ chỉ mục.

Kết quả EXPLAIN (ANALYZE, BUFFERS):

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

Sau khi tối ưu, PostgreSQL chuyển từ `Index Scan` sang `Index Only Scan`.

Cả điều kiện chi nhánh và khoảng thời gian đều được xử lý trong `Index Cond`, giúp giảm việc truy cập và lọc dữ liệu không cần thiết.

Chỉ số `Heap Fetches: 0` cho thấy trong lần thực thi này PostgreSQL không cần truy cập thêm vào bảng dữ liệu gốc để lấy các bản ghi.

#### 4.3. So sánh trước và sau tối ưu

| Tiêu chí | Trước tối ưu | Sau tối ưu |
|---|---:|---:|
| Scan Type | Index Scan | Index Only Scan |
| Shared Buffers Hit | 2.830 | 12 |
| Planning Time | 0,145 ms | 0,179 ms |
| Execution Time | 2,370 ms | 0,600 ms |
| Median 5 lần đo | 2,393 ms | 0,600 ms |

Dựa trên trung vị của 5 lần đo:

Tốc độ cải thiện = 2,393 / 0,600 ≈ 3,99 lần.

Tỷ lệ giảm thời gian thực thi = (2,393 − 0,600) / 2,393 × 100% ≈ 74,93%.

Tỷ lệ giảm Shared Buffers Hit = (2.830 − 12) / 2.830 × 100% ≈ 99,58%.

Như vậy, việc tối ưu Index giúp giảm đáng kể thời gian thực thi và số lượt truy cập các trang dữ liệu trong bộ đệm.

#### 4.4. Kết quả tổng hợp ba KPI

| Báo cáo | Median trước | Median sau | Tốc độ cải thiện |
|---|---:|---:|---:|
| Thực thu ròng | 2,393 ms | 0,600 ms | 3,99 lần |
| Top chuyên viên | 2,711 ms | 0,385 ms | 7,04 lần |
| Repeat Customer Rate | 2,812 ms | 0,524 ms | 5,37 lần |

Cả ba báo cáo đều đạt mục tiêu thời gian thực thi dưới 25 ms trên bộ dữ liệu kiểm thử.

Ngoài hiệu năng, em cũng kiểm tra độ chính xác của các báo cáo bằng cách đối chiếu kết quả của ba PostgreSQL RPC với phép tính Python độc lập sử dụng `int` và `Decimal`.

Bài kiểm thử `test_05_rpc_reporting_accuracy_and_timezone_boundary` đã PASS, xác nhận kết quả của ba RPC khớp với phép tính độc lập và xử lý đúng ranh giới ngày theo múi giờ `Asia/Ho_Chi_Minh`.

Qua quá trình này, em hiểu rằng việc tối ưu Database không chỉ đơn giản là tạo Index mà cần phân tích điều kiện truy vấn, kiểu quét dữ liệu, số lượt truy cập bộ đệm và thời gian thực thi thực tế.

Kết quả cũng cho thấy Database AuraClinic đáp ứng mục tiêu hiệu năng trong phạm vi bộ dữ liệu và điều kiện kiểm thử hiện tại.

---

## 12. Các giả định và giới hạn
1. State Machine cho phép chuyển thẳng `booked -> completed` khi khách thanh toán đủ 100% tại quầy (`net_paid = total_amount`), bên cạnh luồng chuẩn `booked -> deposit_paid -> completed`.
2. KPI 3 (`rpc_repeat_customer_rate`) tính trong khoảng ngày `[p_from_date, p_to_date]` và phạm vi chi nhánh đang lọc (`>= 2` ca `completed` / `>= 1` ca `completed`, mẫu số `0` trả về `0.00%`).
3. `branch_manager` truyền `p_branch_id` của chi nhánh khác vào Reporting RPC bị PostgreSQL từ chối chủ động bằng `SQLSTATE 42501`.
4. Trigger & `REVOKE` ngăn mọi tài khoản ứng dụng sửa/xóa/truncate sổ cái; quản trị mức superuser ở hạ tầng DB vẫn có quyền DDL theo kiến trúc PostgreSQL chuẩn.
5. Sau khi chạy bộ test tích hợp thật trên Supabase, có thêm 7 bản ghi fixture năm 2027 (6 `cancelled`, 1 `completed`) tồn tại tách biệt khỏi 10.000 lịch hẹn năm 2026 phục vụ seed & benchmark.

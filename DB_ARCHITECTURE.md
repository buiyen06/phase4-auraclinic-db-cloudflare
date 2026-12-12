# AuraClinic · Hồ sơ thiết kế PostgreSQL Phase 4A

Bản giải thích kỹ thuật để chủ dự án rà soát và diễn đạt lại bằng lời của mình trước khi nộp. Căn cứ là phần nghiệp vụ và Chặng 4A trong PDF Phase 4. Kết quả dưới đây lấy từ Supabase AuraClinic ngày 12/12/2026.

## Kiến trúc và đối chiếu schema

[001](supabase/migrations/001_auraclinic_schema.sql) tạo mô hình, kiểu ENUM, hàm, RLS và index. [002](supabase/migrations/002_booking_and_ledger_integrity.sql) siết quyền ghi, khóa khi đặt lịch, đồng bộ index và thời điểm ghi nhận cọc. Cả hai phiên bản đã có trong lịch sử migration. [check_schema.py](scripts/check_schema.py) chạy lại DDL trong schema riêng trên cùng PostgreSQL rồi rollback. Extension btree_gist và Auth được dùng chung. Đây là phép thử cài sạch ở cấp schema trên dự án hiện hữu.

| Đối tượng so với bản chạy lại | Số lượng trên Supabase | Sai lệch |
|---|---:|---:|
| Bảng public có RLS | 10 | 0 |
| Cột trong bảng và view | 108 | 0 |
| Ràng buộc trong pg_constraint | 60 | 0 |
| Index kể cả PK và UNIQUE | 34 | 0 |
| Trigger người dùng | 23 | 0 |
| Policy | 24 | 0 |
| Hàm public và hàm hỗ trợ private | 19 + 3 | 0 |
| View | 1 | 0 |
| Quyền theo cột của PUBLIC, anon và authenticated | 233 | 0 |

### ERD

`auth_users` biểu diễn khóa của `auth.users` do Supabase quản lý. Hai khóa ngoại ghép của giao dịch và lịch sử cùng tham chiếu cặp `appointments(id, branch_id)`. Mỗi lịch tham chiếu cặp `practitioners(id, branch_id)`. [Từ điển dữ liệu](docs/DATA_DICTIONARY.md) mô tả các cột.

```mermaid
erDiagram
    appointment_items {
        bigint id PK
        bigint appointment_id FK
        bigint service_id FK
        integer sequence_order
        text service_name_snapshot
        bigint unit_price_snapshot
        integer duration_minutes_snapshot
        timestamptz created_at
    }
    appointments {
        bigint id PK
        text booking_code
        bigint branch_id FK
        bigint practitioner_id FK
        bigint customer_id FK
        timestamptz start_time
        timestamptz end_time
        integer total_duration_minutes
        bigint total_amount
        appointment_status status
        text notes
        text cancelled_reason
        timestamptz cancelled_at
        timestamptz completed_at
        uuid created_by FK
        timestamptz created_at
        timestamptz updated_at
    }
    branches {
        bigint id PK
        text code
        text name
        text address
        varchar phone
        text timezone
        time open_time
        time close_time
        bool is_active
        timestamptz created_at
        timestamptz updated_at
    }
    customers {
        bigint id PK
        text phone_normalized
        text full_name
        text email
        timestamptz created_at
        timestamptz updated_at
    }
    payment_transactions {
        bigint id PK
        bigint appointment_id FK
        bigint branch_id FK
        payment_transaction_type transaction_type
        bigint amount
        text payment_method
        timestamptz transacted_at
        text reference_code
        text notes
        uuid recorded_by FK
        timestamptz created_at
    }
    practitioners {
        bigint id PK
        bigint branch_id FK
        text full_name
        text specialty
        time work_start_time
        time work_end_time
        smallint[] working_days
        bool is_active
        timestamptz created_at
        timestamptz updated_at
    }
    service_price_history {
        bigint id PK
        bigint service_id FK
        bigint old_price
        bigint new_price
        integer old_duration_minutes
        integer new_duration_minutes
        text reason
        uuid changed_by FK
        timestamptz changed_at
    }
    services {
        bigint id PK
        text code
        text name
        text description
        bigint current_price
        integer current_duration_minutes
        bool is_active
        timestamptz discontinued_at
        timestamptz deleted_at
        timestamptz created_at
        timestamptz updated_at
    }
    staff_profiles {
        uuid id PK, FK
        text full_name
        text email
        staff_role role
        bigint branch_id FK
        bool is_active
        timestamptz created_at
        timestamptz updated_at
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
    auth_users {
        uuid id PK
    }
    auth_users ||--o| staff_profiles : identifies
    auth_users |o--o{ appointments : creates
    auth_users |o--o{ payment_transactions : records
    auth_users |o--o{ status_history : changes
    auth_users |o--o{ service_price_history : changes
    branches ||--o{ practitioners : employs
    branches |o--o{ staff_profiles : scopes
    branches ||--o{ appointments : hosts
    practitioners ||--o{ appointments : serves
    customers ||--o{ appointments : books
    appointments ||--|{ appointment_items : contains
    services ||--o{ appointment_items : supplies
    services ||--o{ service_price_history : changes
    appointments ||--o{ payment_transactions : settles
    appointments ||--|{ status_history : logs
```

### Chuẩn hóa và các quyết định nghiệp vụ

- `branches` quản lý giờ mở cửa. Mỗi dòng `practitioners` thuộc một chi nhánh. Hàm đặt lịch kiểm tra ngày làm việc, khung giờ, trạng thái và tổng thời lượng theo giờ địa phương. `working_days` là mảng ngày trong tuần, một ngoại lệ nếu yêu cầu 1NF theo cách hiểu mỗi ô chỉ có một giá trị đơn. Mô hình hiện tại phù hợp một ca cố định mỗi ngày.
- `customers` dùng chung toàn chuỗi. `normalize_vn_phone` xử lý tiền tố và dấu phân cách trước khi áp dụng UNIQUE và CHECK trên `phone_normalized` theo mẫu `^0[35789][0-9]{8}$`. Có 299 khách đi nhiều chi nhánh. Có thể cộng thu trừ hoàn theo customer_id qua appointments để tính LTV, đếm riêng lịch hoàn thành để tính số lần khám.
- Khóa chính đơn tránh phụ thuộc một phần vào khóa chính. Quan hệ N–N giữa lịch và dịch vụ được tách qua `appointment_items`, mỗi vị trí có khóa duy nhất `(appointment_id, sequence_order)`. Giá, tên và thời lượng của lần đặt phụ thuộc dòng chi tiết. Danh mục, hồ sơ khách và phân quyền được tách để tránh lặp thuộc tính mô tả.
- Có chủ đích lưu tổng tiền, tổng phút và branch_id trên các bảng con để kiểm tra giao lịch, phân quyền và báo cáo. Đây là dữ liệu dư thừa có kiểm soát, không khẳng định 3NF tuyệt đối. FK ghép kiểm soát chi nhánh. RPC ghi đầu lịch và chi tiết trong cùng transaction, kiểm tra lại tổng bằng [verify_data.py](scripts/verify_data.py). Tài khoản đặc quyền nhập trực tiếp phải bảo đảm đủ chi tiết.
- Giá trị tiền là BIGINT đồng, thời điểm là TIMESTAMPTZ. Ba RPC nhận ngày đầu và ngày cuối tính cả hai ngày, chuyển thành khoảng nửa mở từ 00 giờ ngày đầu đến 00 giờ ngày kế tiếp sau ngày cuối tại Asia/Ho_Chi_Minh.

## Bốn câu hỏi bảo vệ

### 1. Khi giá hoặc thời lượng thay đổi, báo cáo cũ dựa vào đâu?

`services.current_price` và `current_duration_minutes` dành cho lần đặt mới. `create_public_booking` giữ khóa FOR SHARE trên dịch vụ khi đọc, chép giá, phút và tên vào `appointment_items.unit_price_snapshot`, `duration_minutes_snapshot`, `service_name_snapshot`. Đầu lịch giữ `total_amount`, `total_duration_minutes`, `start_time` và `end_time`. Lịch sử danh mục nằm trong `service_price_history`.

Thử nghiệm thay 450.000 đồng và 60 phút bằng 600.000 đồng và 90 phút cho thấy lịch cũ giữ nguyên, lịch mới nhận giá và phút mới. Nếu lấy giá hiện tại để tính lại lần khám cũ, báo cáo tăng sai 150.000 đồng và thời lượng tăng sai 30 phút. Thực thu đọc sổ cái, còn xếp hạng đọc tổng snapshot của lịch hoàn thành. Cả hai vẫn cho 450.000 đồng ở kỳ thử cũ.

Khi ngừng bán, dịch vụ bị loại khỏi lần đặt mới qua `is_active` và `deleted_at`. FK từ chi tiết dùng ON DELETE RESTRICT. Trigger `trg_appointment_items_no_row_mutation` và `trg_appointment_items_no_truncate` bảo vệ chi tiết đã ghi.

### 2. Hai khách đặt cách nhau 2 ms thì điều gì ngăn giao lịch?

14:00 và 14:30 là hai thời điểm bắt đầu khác nhau nên UNIQUE vẫn chấp nhận. Hai transaction cùng SELECT có thể cùng thấy lịch trống trước khi bên kia commit. Với btree_gist, PostgreSQL kiểm tra trực tiếp ràng buộc `excl_appointments_no_overlap` trên `appointments`.

```sql
EXCLUDE USING gist (
    practitioner_id WITH =,
    tstzrange(start_time, end_time, '[)') WITH &&
) WHERE (status <> 'cancelled')
```

14:00–15:00 giao 14:30–15:30 trong 30 phút. 15:00 là đầu ca kế tiếp hợp lệ. Lần chạy đầu từng gặp deadlock khi nhiều transaction cùng kiểm tra GiST. RPC nay lấy FOR NO KEY UPDATE trên dòng chuyên viên trước khi ghi, nên các lần đặt cùng chuyên viên chờ nhau kể cả khi khác giờ. Ràng buộc ở bảng quyết định xung đột. Năm kết nối đồng thời cho một lần thành công và bốn lỗi 23P01 đúng tên constraint. Hủy lịch giải phóng khoảng giờ và đặt lại thành công.

### 3. Sổ cái và RLS bảo vệ giao dịch thế nào?

Mỗi dòng `payment_transactions` có số tiền dương và loại deposit, final_payment hoặc refund. Cọc 200.000 rồi hoàn 100.000 để lại hai sự kiện và thực thu 100.000. Một cột số dư bị ghi đè sẽ làm mất diễn biến và sai kỳ nếu hai sự kiện khác tháng. `uq_payment_charge` giới hạn một cọc và một thu cuối mỗi lịch, `uq_payment_reference` chặn lặp mã tham chiếu có nội dung trong cùng lịch.

`record_payment_and_transition` và `cancel_appointment` kiểm tra người gọi và khóa dòng lịch. `trg_validate_payment_transaction` kiểm tra số tiền. `trg_appointments_state_machine` kiểm soát booked → deposit_paid → completed hoặc hủy trước khi hoàn thành. Có thể đi thẳng booked → completed khi thu đủ một lần. `trg_appointments_log_status_history` ghi nhật ký. Nếu một bước lỗi, transaction bị hoàn tác. Các trigger gọi `trg_prevent_ledger_mutation` chặn UPDATE, DELETE và TRUNCATE trên sổ cái và nhật ký, kể cả khi phép thử có đủ quyền SQL để gửi lệnh.

Trong dữ liệu cũ, 5.253 mốc thời gian đi lùi theo thứ tự id vì trạng thái cọc mang giờ nhập. Migration 002 lấy thời điểm giao dịch cho lần ghi mới. View `status_timeline` dùng security_invoker và trả thêm `effective_at` từ giao dịch cọc duy nhất. Kiểm tra chuỗi trạng thái theo thời gian nghiệp vụ còn 0 lỗi. Cột `changed_at` gốc vẫn giữ dấu vết nhập.

JWT xác định `auth.uid()`. Các hàm `private.current_staff_role()`, `private.current_staff_branch_id()` và `private.is_hq_admin()` tra hồ sơ hoạt động trong `staff_profiles`. Policy `appointments_staff_select` và `appointments_staff_update` giới hạn quản lý theo chi nhánh. Người dùng chỉ sửa trực tiếp notes trên lịch thuộc phạm vi. Thay đổi tiền và trạng thái đi qua RPC. Các hàm SECURITY DEFINER dùng search_path rỗng, tên đối tượng có schema và kiểm tra phạm vi cho thao tác nhân viên. Không cấp EXECUTE cho anon trên hàm thu tiền, hủy hoặc ba báo cáo.

JWT quản lý Quận 1 không thấy lịch Hà Nội, Đà Nẵng, không sửa được lịch ngoài phạm vi, không đổi được quyền hoặc chi nhánh của mình. HQ thấy cả ba. Anon chỉ có quyền xem danh mục hoạt động, khung bận và đặt lịch công khai trong phạm vi nghiệp vụ, không đọc danh sách lịch hoặc số điện thoại. Với yêu cầu ghi nhạy cảm, pytest xác minh JWT qua Auth rồi dùng claims trong transaction authenticated bắt buộc rollback. Các truy vấn PostgREST dùng JWT thực.

### 4. Index thay đổi kế hoạch truy vấn doanh thu thế nào?

[Benchmark](scripts/benchmark_queries.py) lấy 10.000 lịch năm 2026 và 14.016 giao dịch tương ứng trong cùng transaction trên Supabase. Hai bảng UNLOGGED riêng dùng COPY FREEZE để mô phỏng dữ liệu ổn định. Đo trước khi tạo index trên bản sao rồi đo lại cùng dữ liệu, thống kê và bộ lọc Quận 1 quý III. Mỗi trường hợp chạy làm nóng rồi đo 5 lần, kiểm tra kết quả bằng nhau. Transaction được rollback. Không tháo index trên bảng đang dùng.

**Trước tối ưu**, lần 1 từ [kế hoạch đầy đủ](docs/explain_before.txt)

```text
Aggregate  (cost=528.59..528.62 rows=1 width=56) (actual time=1.950..1.951 rows=1 loops=1)
  Buffers: shared hit=248
  ->  Seq Scan on payment_transactions pt  (cost=0.00..493.28 rows=1569 width=12) (actual time=0.826..1.678 rows=1571 loops=1)
        Filter: ((transacted_at >= '2026-06-30 17:00:00+00'::timestamp with time zone) AND (transacted_at < '2026-09-30 17:00:00+00'::timestamp with time zone) AND (branch_id = 4))
        Rows Removed by Filter: 12445
        Buffers: shared hit=248
Planning Time: 0.123 ms
Execution Time: 1.996 ms
```

**Sau tối ưu**, lần 1 từ [kế hoạch đầy đủ và RPC](docs/explain_after.txt)

```text
Aggregate  (cost=127.59..127.61 rows=1 width=56) (actual time=0.543..0.544 rows=1 loops=1)
  Buffers: shared hit=12
  ->  Index Only Scan using idx_pt_branch_transacted_inc on payment_transactions pt  (cost=0.29..92.27 rows=1569 width=12) (actual time=0.020..0.260 rows=1571 loops=1)
        Index Cond: ((branch_id = 4) AND (transacted_at >= '2026-06-30 17:00:00+00'::timestamp with time zone) AND (transacted_at < '2026-09-30 17:00:00+00'::timestamp with time zone))
        Heap Fetches: 0
        Buffers: shared hit=12
Planning Time: 0.152 ms
Execution Time: 0.583 ms
```

Index `idx_pt_branch_transacted_inc` lọc bằng branch_id và transacted_at, đưa transaction_type và amount vào INCLUDE. Cả hai trả 1.571 giao dịch cho phép tổng hợp. Seq Scan loại 12.445 dòng. Index Only Scan có 0 heap fetches. Shared hit giảm 248 xuống 12, tức 236 lượt truy cập bộ đệm. Không thấy lượt đọc đĩa trong hai kế hoạch này. Không có Bitmap Scan ở hai lần đo trên. Bảng mới ghi có thể cần đọc heap nhiều hơn.

| Trung vị 5 lần, ms | Bản sao trước | Bản sao sau | SQL public | RPC public |
|---|---:|---:|---:|---:|
| Thực thu | 2,023 | 0,594 | 0,586 | 1,329 |
| Xếp hạng | 1,765 | 0,400 | 0,420 | 1,763 |
| Quay lại | 1,882 | 0,536 | 0,518 | 1,297 |

Hai cột public đo trên 10.007 lịch với cùng bộ lọc. EXPLAIN RPC dùng vai trò authenticated và định danh HQ đã đăng nhập. Mục tiêu dưới 25 ms áp dụng cho thực thi trong PostgreSQL, không gồm mạng.

## Đối chiếu yêu cầu Chặng 4A

| Yêu cầu | Kết quả và bằng chứng |
|---|---|
| Migration, ràng buộc, RLS, index và RPC | Đối chiếu catalog ở đầu tài liệu, 0 sai lệch trong các mục đã kiểm |
| 3 chi nhánh, khoảng 15 chuyên viên, 18 dịch vụ, 3.000 khách và 10.000 lịch | [Kiểm tra dữ liệu](docs/seed_summary.md) xác nhận tập 2026. Tính cả fixture cũ có thêm 7 lịch, 7 khách và 1 dịch vụ |
| Test 1–3 | [Pytest](docs/pytest_results.txt) chạy trên schema riêng cùng Supabase. Giao lịch, snapshot, ngừng bán, ghi trùng, trạng thái sai, sửa/xóa sổ và hai lệnh hoàn cạnh tranh đều đã kiểm |
| Test 4–5 | [Bộ kiểm thử](scripts/test_db_integrity.py) dùng Auth và dữ liệu public. Tổng cộng 5 đạt, 0 lỗi, 0 bỏ qua. 8 cảnh báo deprecation của thư viện |
| Kiểm chứng báo cáo | [84 đối chiếu](docs/KPI_VERIFICATION.md) trên toàn chuỗi và từng chi nhánh trong 7 khoảng ngày, kể cả kỳ rỗng và biên năm. Không có sai lệch |
| ERD, bốn câu bảo vệ, EXPLAIN trước và sau | Có trong tài liệu này. Chủ dự án cần tự xác nhận lời giải thích trước khi nộp |
| Ảnh Supabase | Ảnh Schema Visualizer đã có trong repository, giữ nguyên vì 002 không đổi cột của 10 bảng. Ảnh không chứng minh các quyền hoặc view mới |

Năm 2026, `rpc_net_revenue` tính theo transacted_at, thu 5.479.090.000 trừ hoàn 129.800.000 còn **5.349.290.000 đồng**. Tiền cọc giữ lại của lịch hủy vẫn thuộc thực thu. Hai báo cáo còn lại lọc completed theo start_time. `rpc_top_practitioners` xếp theo doanh thu rồi số ca, dẫn đầu là BS. Trần Minh Khang với 565 ca và 403.790.000 đồng. `rpc_repeat_customer_rate` đếm 1.834 khách có ít nhất hai ca trong 2.760 khách có ít nhất một ca, đạt **66,45%**, mẫu số rỗng trả 0. Tính trên từng lịch tránh nhân đôi 2.542 ca hoàn thành nhiều dịch vụ. [Python đối chứng](scripts/verify_kpis.py) dùng dữ liệu gốc và số nguyên hoặc Decimal.

![Supabase Schema Visualizer của AuraClinic](docs/db_schema_proof.png)

# AuraClinic · Thiết kế cơ sở dữ liệu Phase 4A

## 1. Tổng quan hệ thống

AuraClinic quản lý lịch khám, dịch vụ và dòng tiền tại Quận 1, Cầu Giấy và Hải Châu. PostgreSQL trên Supabase lưu dữ liệu nghiệp vụ và tính ba báo cáo. Supabase Auth xác định danh tính nhân sự. Phạm vi gồm các migration, bằng chứng nền tại `f6a5ab0` và đối chứng bổ sung ngày 12/12/2026.

## 2. Phạm vi và yêu cầu nghiệp vụ

Một lần đặt gắn một khách hàng với một chuyên viên tại một chi nhánh. Các dịch vụ diễn ra nối tiếp trong một khoảng giờ. Mỗi chuyên viên chỉ nhận một lịch chưa hủy tại một thời điểm. Hệ thống phải giữ nguyên giá và thời lượng lúc đặt, ghi riêng từng lần thu hoặc hoàn, đồng thời giới hạn dữ liệu theo chi nhánh.

[Hồ sơ ứng dụng](SUBMISSION_4B.md) ghi nhận các kiểm thử qua Cloudflare Workers. Các phép đo SQL bên dưới có phạm vi và tập dữ liệu riêng.

## 3. Kiến trúc cơ sở dữ liệu

[001](supabase/migrations/001_auraclinic_schema.sql) tạo mô hình, kiểu ENUM, hàm, RLS và index. [002](supabase/migrations/002_booking_and_ledger_integrity.sql) siết quyền ghi, khóa khi đặt lịch, đồng bộ index và thời điểm ghi nhận cọc. [003](supabase/migrations/003_require_deposit_before_completion.sql) thay thế hai hàm trigger để bắt buộc cọc trước khi hoàn thành. [004](supabase/migrations/004_cross_branch_booking.sql) cho phép tiếp nhận khách xuyên chi nhánh. [005](supabase/migrations/005_revoke_trigger_function_execute.sql) thu hồi quyền EXECUTE của anon và authenticated trên 11 hàm trigger. Cả năm phiên bản đã có trong lịch sử migration. [check_schema.py](scripts/check_schema.py) chạy lại DDL trong schema riêng trên cùng PostgreSQL rồi rollback. Extension btree_gist và Auth được dùng chung. Phép so sánh này chưa xác minh việc chạy nguyên bản 001 trên dự án Supabase Free mới.

| Đối tượng so với bản chạy lại | Số lượng trên Supabase | Sai lệch |
|---|---:|---:|
| Bảng public có RLS | 10 | 0 |
| Cột trong bảng và view | 108 | 0 |
| Ràng buộc trong pg_constraint | 60 | 0 |
| Index kể cả PK và UNIQUE | 34 | 0 |
| Trigger người dùng | 23 | 0 |
| Policy | 24 | 0 |
| Hàm `public` và hàm hỗ trợ `private` | 19 + 3 | 0 |
| View | 1 | 0 |
| Quyền theo cột của PUBLIC, anon và authenticated | 233 | 0 |

## 4. Sơ đồ ERD

`auth_users` biểu diễn khóa của `auth.users` do Supabase quản lý. Hai khóa ngoại ghép của giao dịch và lịch sử cùng tham chiếu cặp `appointments(id, branch_id)`. Mỗi lịch tham chiếu cặp `practitioners(id, branch_id)`. [Từ điển dữ liệu](docs/DATA_DICTIONARY.md) mô tả các cột.

Sơ đồ thể hiện số bản ghi liên kết theo luồng nghiệp vụ. RPC tạo ít nhất một chi tiết và trigger tạo lịch sử đầu tiên. Riêng FK không buộc bảng cha phải có dòng con.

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

## 5. Thiết kế bảng và quan hệ

| Bảng | Vai trò và quan hệ chính |
|---|---|
| `branches` | Quản lý giờ mở cửa, múi giờ và trạng thái hoạt động của chi nhánh. |
| `practitioners` | Mỗi chuyên viên thuộc một chi nhánh, có ngày làm việc và giờ bắt đầu, kết thúc ca. |
| `customers` | Một hồ sơ toàn chuỗi liên kết nhiều lịch qua `customer_id`. |
| `services` | Giá hiện hành, thời lượng và dấu ngừng kinh doanh. |
| `service_price_history` | Các phiên bản giá và thời lượng của một dịch vụ. |
| `staff_profiles` | Khóa chính UUID tham chiếu tài khoản Auth. Vai trò quyết định phạm vi chi nhánh. |
| `appointments` | Chủ thể của khoảng giờ, trạng thái và tổng tiền đã chốt. |
| `appointment_items` | Bảng nối nhiều–nhiều giữa lịch và dịch vụ. Mỗi vị trí giữ tên, giá và số phút đã chốt. |
| `payment_transactions` | Các bút toán thu hoặc hoàn theo lịch và chi nhánh. |
| `status_history` | Các lần chuyển trạng thái, người thao tác và thời điểm ghi nhận. |

- `branches` quản lý giờ mở cửa. Mỗi dòng `practitioners` thuộc một chi nhánh. Hàm đặt lịch kiểm tra ngày làm việc, khung giờ, trạng thái và tổng thời lượng theo giờ địa phương. `working_days` là mảng ngày trong tuần, một ngoại lệ nếu yêu cầu 1NF theo cách hiểu mỗi ô chỉ có một giá trị đơn. Mô hình hiện tại phù hợp một ca cố định mỗi ngày.
- `customers` dùng chung toàn chuỗi. `normalize_vn_phone` xử lý tiền tố và dấu phân cách trước khi áp dụng UNIQUE và CHECK trên `phone_normalized` theo mẫu `^0[35789][0-9]{8}$`. Có 299 khách đi nhiều chi nhánh. Có thể cộng thu trừ hoàn theo `customer_id` qua `appointments` để tính LTV, đếm riêng lịch hoàn thành để tính số lần khám.
- Khóa chính đơn tránh phụ thuộc một phần vào khóa chính. Quan hệ N–N giữa lịch và dịch vụ được tách qua `appointment_items`, mỗi vị trí có khóa duy nhất `(appointment_id, sequence_order)`. Giá, tên và thời lượng của lần đặt phụ thuộc dòng chi tiết. Danh mục, hồ sơ khách và phân quyền được tách để tránh lặp thuộc tính mô tả.
- Hệ thống lưu tổng tiền, tổng phút và branch_id trên các bảng con để kiểm tra giao lịch, phân quyền và báo cáo. Việc lưu lặp các thuộc tính này là ngoại lệ chuẩn hóa có chủ đích. FK ghép kiểm soát chi nhánh. RPC tạo lịch và chi tiết trong cùng giao dịch. Tổng tiền và thời lượng được đối chiếu bằng [verify_data.py](scripts/verify_data.py). Tài khoản đặc quyền nhập trực tiếp phải bảo đảm đủ chi tiết.

## 6. Ràng buộc toàn vẹn dữ liệu

- `fk_appointments_practitioner_branch` kiểm tra cặp chuyên viên và chi nhánh. `fk_pt_appointment_branch` và `fk_sh_appointment_branch` buộc giao dịch và lịch sử cùng chi nhánh với lịch.
- `chk_appointments_duration_match` so sánh số giây giữa hai mốc với tổng phút nhân 60. `chk_appointments_time_valid` yêu cầu kết thúc sau bắt đầu. Chi tiết có đơn giá dương và thời lượng từ 1 đến 480 phút.
- `chk_services_soft_delete_sync` đồng bộ trạng thái bán với hai mốc ngừng dịch vụ. FK từ chi tiết và lịch sử giá dùng `ON DELETE RESTRICT`.
- `chk_staff_role_branch` yêu cầu quản lý có chi nhánh và HQ có `branch_id IS NULL`. Các CHECK về hủy và hoàn thành ràng buộc thời điểm tương ứng với trạng thái.

## 7. Kiểm soát đặt lịch đồng thời

`create_public_booking` kiểm tra ngày làm việc, khung giờ và trạng thái hoạt động. Migration 002 khóa dòng chuyên viên bằng `FOR NO KEY UPDATE` để giảm nguy cơ deadlock khi nhiều giao dịch cùng ghi vào GiST. Các lần đặt cùng chuyên viên có thể phải chờ nhau ngay cả khi khác giờ. Ràng buộc `excl_appointments_no_overlap` quyết định có vi phạm hay không.

```sql
EXCLUDE USING gist (
    practitioner_id WITH =,
    tstzrange(start_time, end_time, '[)') WITH &&
) WHERE (status <> 'cancelled')
```

Khoảng nửa mở cho phép hai lịch liền kề. Khi hủy, lịch rời tập áp dụng của ràng buộc. Kiểm thử 1 xác nhận đặt lại được sau khi hủy.

## 8. Bảo mật và phân quyền RLS

JWT xác định `auth.uid()`. Các hàm `private.current_staff_role()`, `private.current_staff_branch_id()` và `private.is_hq_admin()` tra hồ sơ hoạt động trong `staff_profiles`. Policy `appointments_staff_select` và `appointments_staff_update` giới hạn quản lý theo chi nhánh. Nhân sự chỉ sửa trực tiếp `notes` trên lịch thuộc phạm vi. Thay đổi tiền và trạng thái đi qua RPC. Các hàm `SECURITY DEFINER` dùng `search_path` rỗng, tên đối tượng có schema và kiểm tra phạm vi cho thao tác nhân viên. Không cấp EXECUTE cho anon trên hàm thu tiền, hủy hoặc ba báo cáo.

JWT quản lý Quận 1 không thấy lịch Hà Nội, Đà Nẵng, không sửa được lịch ngoài phạm vi, không đổi được quyền hoặc chi nhánh của mình. HQ thấy cả ba. Anon chỉ có quyền xem danh mục hoạt động, khung bận và đặt lịch công khai trong phạm vi nghiệp vụ, không đọc danh sách lịch hoặc số điện thoại. Với yêu cầu ghi nhạy cảm, pytest xác minh JWT qua Auth rồi dùng claims trong giao dịch `authenticated` có hoàn tác. Các truy vấn PostgREST dùng JWT thực.

Từ migration 004, `create_public_booking` dùng lại hồ sơ theo số điện thoại chuẩn hóa mà không ghi đè dữ liệu. Quyền đặt lịch phụ thuộc vào chi nhánh tiếp nhận. Policy `customers_staff_select` dùng `private.owns_customer_origin` để giới hạn quyền đọc hồ sơ của quản lý theo chi nhánh có lịch mang ID nhỏ nhất của khách. Khi tiếp nhận khách từ nơi khác, quản lý thấy lịch mới tại quầy của mình, nhưng phép nối đến hồ sơ trả về null và lịch sử bên ngoài vẫn bị RLS lọc. Chỉ HQ có quyền sửa hồ sơ theo `customers_staff_update`.

## 9. Thiết kế Payment Ledger

`record_payment_and_transition` và `cancel_appointment` kiểm tra người gọi và khóa dòng lịch. `trg_validate_payment_transaction` kiểm tra số tiền. `trg_appointments_state_machine` kiểm soát booked → deposit_paid → completed hoặc hủy trước khi hoàn thành. Từ 003, cọc phải dương và nhỏ hơn tổng lịch. Bút toán cuối chỉ hợp lệ khi đã có cọc và số tiền bằng số dư phải thu. Có thể hủy khi chưa cọc hoặc sau khi cọc. [Đối chứng trực tiếp](docs/phase4a_verification.txt) ghi nhận 2.506 lần chuyển thẳng trước 003. Nhật ký và giao dịch lịch sử được giữ nguyên. `trg_appointments_log_status_history` ghi nhật ký. Nếu một bước lỗi, giao dịch bị hoàn tác. Các trigger gọi `trg_prevent_ledger_mutation` chặn UPDATE, DELETE và TRUNCATE trên sổ cái và nhật ký, kể cả khi phép thử có đủ quyền SQL để gửi lệnh.

Trong dữ liệu cũ, 5.253 mốc thời gian đi lùi theo thứ tự id vì trạng thái cọc mang giờ nhập. Migration 002 lấy thời điểm giao dịch cho lần ghi mới. View `status_timeline` dùng security_invoker và trả thêm `effective_at` từ giao dịch cọc duy nhất. Kiểm tra chuỗi trạng thái theo thời gian nghiệp vụ còn 0 lỗi. Cột `changed_at` gốc vẫn giữ dấu vết nhập.

`uq_payment_charge` giới hạn mỗi lịch ở một khoản cọc và một khoản thanh toán cuối. `uq_payment_reference` kiểm tra duy nhất trong từng lịch đối với mã có nội dung sau khi bỏ khoảng trắng hai đầu. Mức hoàn tối đa là số dư đã thu. Luồng thông thường không cho phép hoàn sau khi hoàn thành.

## 10. Thiết kế KPI và tối ưu hiệu năng

Ba RPC nhận ngày đầu và ngày cuối, bao gồm cả hai ngày. Biên lọc là từ 00 giờ ngày đầu đến trước 00 giờ ngày kế tiếp sau ngày cuối tại `Asia/Ho_Chi_Minh`. Với HQ, tham số chi nhánh rỗng chọn toàn chuỗi. Với quản lý, cùng giá trị này giới hạn ở chi nhánh được giao.

| RPC | Cơ sở tính | Kết quả toàn chuỗi năm 2026 |
|---|---|---|
| `rpc_net_revenue` | Cộng cọc và thanh toán cuối, trừ hoàn theo `transacted_at`. Cọc giữ lại khi hủy vẫn được tính. | 5.479.090.000 − 129.800.000 = 5.349.290.000 đồng |
| `rpc_top_practitioners` | Lọc `completed` theo `start_time`, cộng `total_amount` và đếm lịch. `DENSE_RANK` giảm dần theo doanh thu rồi số ca. | BS. Trần Minh Khang dẫn đầu với 565 ca và 403.790.000 đồng |
| `rpc_repeat_customer_rate` | Trong cùng kỳ và phạm vi, chia số khách có ít nhất hai lịch hoàn thành cho số khách có ít nhất một lịch hoàn thành. Mẫu số 0 trả 0%. | 1.834 / 2.760 = 66,45% |

Tính trên từng lịch tránh nhân số ca khi có nhiều dịch vụ. [Báo cáo KPI](docs/KPI_VERIFICATION.md) ghi nhận 2.542 lịch hoàn thành có nhiều dịch vụ và 978 lịch hoàn thành có giá khác giá hiện hành. Hai index có điều kiện `idx_appointments_completed_branch_start_inc` và `idx_appointments_completed_start_inc` phục vụ bộ lọc lịch hoàn thành. Hai index trên giao dịch hỗ trợ truy vấn theo chi nhánh hoặc toàn chuỗi.

[Benchmark](scripts/benchmark_queries.py) lấy 10.000 lịch năm 2026 và 14.016 giao dịch tương ứng trong cùng transaction trên Supabase. Hai bảng UNLOGGED riêng dùng COPY FREEZE để mô phỏng dữ liệu ổn định. Kịch bản đo trước khi tạo index trên bản sao rồi đo lại cùng dữ liệu, thống kê và bộ lọc Quận 1 quý III. Mỗi trường hợp chạy làm nóng rồi đo 5 lần, kiểm tra kết quả bằng nhau. Transaction được rollback. Không tháo index trên bảng đang dùng.

| Trung vị 5 lần, ms | Bản sao trước | Bản sao sau | SQL public | RPC public |
|---|---:|---:|---:|---:|
| Thực thu | 2,023 | 0,594 | 0,586 | 1,329 |
| Xếp hạng | 1,765 | 0,400 | 0,420 | 1,763 |
| Quay lại | 1,882 | 0,536 | 0,518 | 1,297 |

Hai cột public đo trên 10.007 lịch với cùng bộ lọc. EXPLAIN RPC dùng vai trò authenticated và định danh HQ đã đăng nhập. Mục tiêu dưới 25 ms áp dụng cho thực thi trong PostgreSQL, không gồm mạng.

## 11. Bảo vệ các quyết định thiết kế

Bốn nội dung dưới đây tổng hợp cơ sở kỹ thuật và bằng chứng thực tế từ cơ sở dữ liệu AuraClinic (phần diễn đạt cá nhân do sinh viên xác nhận khi bảo vệ).

### 11.1. Giá và thời lượng nào được bảo toàn?

`services.current_price` và `services.current_duration_minutes` chỉ dùng cho các lịch đặt mới. Khi tạo lịch, hàm `create_public_booking` khóa dòng dịch vụ bằng `FOR SHARE`, kiểm tra `is_active = TRUE` và `deleted_at IS NULL`, rồi sao chép tên, đơn giá và thời lượng sang ba cột snapshot trong `appointment_items`: `service_name_snapshot`, `unit_price_snapshot` và `duration_minutes_snapshot`. Đồng thời bảng `appointments` lưu tổng đã chốt tại `total_amount`, `total_duration_minutes`, `start_time` và `end_time`. Mọi thay đổi trên danh mục đều được trigger `trg_services_audit_price` ghi vết vào `service_price_history`.

Trong kiểm thử thực tế (`test_02_historical_snapshot_and_soft_delete`), khi tăng giá dịch vụ từ **450.000 đồng** lên **600.000 đồng** và tăng thời lượng từ **60 phút** lên **90 phút**, lịch hẹn cũ vẫn giữ nguyên **450.000 đồng** và **60 phút**, còn lịch hẹn mới áp dụng **600.000 đồng** và **90 phút**. Nếu một truy vấn báo cáo tháng trước `JOIN` thẳng vào `services.current_price` và `services.current_duration_minutes`, mỗi ca khám cũ sẽ bị tính sai tăng thêm **+150.000 đồng** và **+30 phút**. Thực thu ròng của hệ thống đọc từ `payment_transactions`, còn xếp hạng doanh thu đọc `appointments.total_amount` (tính từ snapshot), nên cả hai báo cáo cũ đều giữ nguyên **450.000 đồng**. Trên dữ liệu Live ngày 16/12/2026, đã có **1.204 dòng `appointment_items`** mang `unit_price_snapshot` khác `services.current_price` nhưng vẫn bảo toàn nguyên vẹn tổng tiền lịch sử (0 sai lệch giữa `appointments.total_amount` và tổng `unit_price_snapshot`).

Với dịch vụ ngừng kinh doanh, hệ thống áp dụng xóa mềm qua `is_active = FALSE` đồng bộ với `discontinued_at`/`deleted_at` (ràng buộc `chk_services_soft_delete_sync`). Hiện có **3 dịch vụ ngừng bán** (`SVC-17`, `SVC-18`, `SVC-SNAP-...`) bị loại khỏi danh mục đặt mới nhưng lịch hẹn cũ vẫn truy xuất bình thường. Khóa ngoại từ `appointment_items` và `service_price_history` dùng `ON DELETE RESTRICT` để cấm xóa vật lý, kết hợp trigger `trg_appointment_items_no_row_mutation` và `trg_appointment_items_no_truncate` chặn sửa, xóa và truncate chi tiết lịch đã ghi.

### 11.2. Vì sao UNIQUE và kiểm tra trước khi ghi chưa đủ?

Ràng buộc `UNIQUE (practitioner_id, start_time)` chỉ chặn hai lịch có cùng thời điểm bắt đầu; hai khung giờ **14:00–15:00** và **14:30–15:30** có `start_time` khác nhau nên `UNIQUE` vẫn cho qua dù giao nhau **30 phút**. Kiểm tra bằng `SELECT` trước khi `INSERT` ở tầng ứng dụng cũng thất bại khi hai giao dịch chạy đồng thời vì cả hai đều đọc thấy lịch trống trước khi bên kia `COMMIT`.

PostgreSQL xử lý trực tiếp tại tầng nhân dữ liệu bằng extension `btree_gist` và Exclusion Constraint `excl_appointments_no_overlap` trên bảng `appointments`:

- `EXCLUDE USING gist (practitioner_id WITH =, tstzrange(start_time, end_time, '[)') WITH &&) WHERE (status <> 'cancelled')`.
- Kiểu khoảng nửa mở `tstzrange(..., '[)')` với toán tử giao nhau `&&` phát hiện mọi cặp lịch trùng hoặc giao giờ của cùng chuyên viên, trong khi vẫn cho phép hai lịch nối tiếp sát giờ (ví dụ 14:00–15:00 và 15:00–16:00).
- Điều kiện `WHERE (status <> 'cancelled')` loại các lịch đã hủy khỏi ràng buộc, giúp khung giờ được giải phóng ngay khi lịch bị hủy.
- Trong `create_public_booking` (từ migration `002`), dòng chuyên viên được khóa `FOR NO KEY UPDATE` để tuần tự hóa các giao dịch ghi cùng chuyên viên và tránh deadlock trên cây GiST, trong khi quyết định chấp nhận hay từ chối xung đột vẫn do `excl_appointments_no_overlap` thực thi.

Bằng chứng kiểm thử thực tế:
- **5 request đồng thời** trên PostgreSQL (`test_01_concurrency_overlap_exclusion_and_cancellation_release`): đúng **1 request thành công**, **4 request bị từ chối** với mã lỗi **`SQLSTATE 23P01`** (`exclusion_violation`); sau khi chuyển lịch sang `cancelled`, đặt lại khung giờ thành công.
- **20 request đồng thời** trên Cloudflare Workers Live (`docs/worker_live.txt`): đúng **1 request thành công**, **19 request trả xung đột HTTP 409** (ánh xạ từ `23P01`), và đặt lại thành công sau khi hủy.

### 11.3. Vì sao ghi từng bút toán và xác định chi nhánh từ Auth?

Thay vì ghi đè một cột `paid_amount`, hệ thống tách sổ cái chỉ-thêm (append-only) tại `payment_transactions` với ba loại bút toán `deposit`, `final_payment`, `refund` và nhật ký trạng thái tại `status_history`. Ví dụ, khách cọc **200.000 đồng** rồi hoàn **100.000 đồng** sẽ lưu đủ hai dòng giao dịch theo thời điểm phát sinh (`transacted_at`) và cho thực thu ròng **100.000 đồng**; nếu ghi đè một cột số dư sẽ mất dấu dòng tiền theo tháng và không thể đối soát kế toán. Cả hai bảng đều gắn trigger gọi `trg_prevent_ledger_mutation()` chặn tuyệt đối `UPDATE`, `DELETE` và `TRUNCATE` (`SQLSTATE 42501`), kết hợp `trg_validate_payment_transaction` khóa `FOR UPDATE` trên dòng `appointments` để ngăn hoàn tiền vượt số dư đã thu ngay cả khi gửi đồng thời. Với dữ liệu seed cũ trước migration `003`, 2.506 lịch chuyển thẳng `booked → completed` đều cân bằng tài chính 100% (`net_paid = total_amount`), 5.253 mốc `changed_at` đi lùi đã có view `status_timeline.effective_at` (0 lỗi thứ tự), và cả ba RPC báo cáo không đọc `status_history` nên không ảnh hưởng KPI hay sổ cái.

Về phân quyền đa chi nhánh (RLS), danh tính nhân sự lấy từ JWT của Supabase Auth thông qua `auth.uid()`, sau đó đối chiếu với hồ sơ đang hoạt động trong `staff_profiles` qua các hàm `SECURITY DEFINER` (`SET search_path = ''`): `private.current_staff_role()`, `private.current_staff_branch_id()` và `private.is_hq_admin()`. Các policy `appointments_staff_select`, `appointments_staff_update`, `pt_staff_select` và `sh_staff_select` lọc trực tiếp theo `branch_id` gắn với `auth.uid()`, nên tham số chi nhánh do client gửi lên không thể vượt quyền (quản lý Quận 1 truy vấn lịch Hà Nội trả 0 dòng và gọi báo cáo chi nhánh khác bị từ chối HTTP 403 / `42501`). Từ migration `004`, khi quản lý Quận 1 tiếp nhận khách từng khám ở Hà Nội theo đúng `phone_normalized`, `create_public_booking` nối lịch mới vào đúng hồ sơ `customers.id` hiện có (không nhân bản hồ sơ), còn policy `customers_staff_select` dùng `private.owns_customer_origin(id)` nên quản lý Quận 1 không thể xem hồ sơ gốc hay lịch sử khám tại Hà Nội (`test_07` đạt 2 chiều).

### 11.4. Index tác động thế nào đến báo cáo doanh thu chi nhánh?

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

Index bao phủ `idx_pt_branch_transacted_inc` lập chỉ mục theo `(branch_id, transacted_at)` và đưa `transaction_type`, `amount` vào `INCLUDE`. Cả hai kế hoạch đều tổng hợp đúng 1.571 giao dịch của Quận 1 quý III/2026:

- **Chuyển đổi kiểu quét:** từ `Seq Scan` (quét toàn bảng, loại bỏ 12.445 dòng) sang **`Index Only Scan`** (`Heap Fetches: 0`).
- **Giảm Buffers:** `shared hit` giảm từ **248** xuống **12** (giảm **236** buffers, tương đương giảm **95,2%**).
- **Cải thiện thời gian thực thi:** `Execution Time` giảm từ **1,996 ms** xuống **0,583 ms** (nhanh hơn khoảng **3,4 lần**), đạt xa dưới ngưỡng mục tiêu **< 25 ms** (trung vị 5 lần chạy của RPC `rpc_net_revenue` trên bảng `public` đạt **1,329 ms**).

Phép đo trước/sau thực hiện trên bản sao `UNLOGGED` dùng `COPY FREEZE` trong transaction có `ROLLBACK` trên chính Supabase để không tháo index đang chạy trên môi trường Live; khi bảng có ghi mới liên tục, `Heap Fetches` có thể cao hơn cho tới lần `VACUUM` tiếp theo.

## 12. Kết quả kiểm thử và giới hạn hệ thống

- [Pytest](docs/pytest_results.txt) ghi nhận 7 bài đạt, 0 lỗi, 0 bỏ qua và 8 cảnh báo thư viện. Năm bài ghi dữ liệu chạy trên schema riêng cùng Supabase. Hai bài còn lại dùng các bảng `public` qua API có kiểm soát và truy vấn đối chứng.
- [Đối chiếu độc lập](scripts/verify_kpis.py) dùng số nguyên và Decimal trên dữ liệu gốc. Cả 84 phép so sánh đều khớp. [Báo cáo dữ liệu](docs/seed_summary.md) ghi nhận 18 kiểm tra không có vi phạm theo định nghĩa từng phép kiểm.
- Tổng lịch khi đo Phase 4A là 10.007, gồm 10.000 lịch năm 2026 và 7 lịch thử cũ. Ngoài tập năm 2026 có thêm 7 khách và 1 dịch vụ. Số liệu thực nghiệm dùng đúng phạm vi ghi trong từng báo cáo.
- Phép đo dưới 25 ms áp dụng cho Quận 1 quý III/2026. Bản sao dùng `COPY FREEZE` nên số lượt đọc heap có thể khác khi dữ liệu vừa thay đổi. Ảnh Schema Visualizer minh họa 10 bảng, không chứng minh quyền thực thi hoặc view sau migration 002.

![Schema Visualizer của AuraClinic trên Supabase](docs/db_schema_proof.png)

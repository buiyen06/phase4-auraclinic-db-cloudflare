# Từ điển dữ liệu AuraClinic

Tài liệu mô tả 99 cột thuộc 10 bảng nghiệp vụ trong schema `public`, ba kiểu liệt kê và view `status_timeline`. Phạm vi gồm kiểu dữ liệu, khóa, ràng buộc, giá trị mặc định và khả năng nhận `NULL` của từng cột.

[Migration 001](../supabase/migrations/001_auraclinic_schema.sql) định nghĩa các bảng và ràng buộc nền. [Migration 002](../supabase/migrations/002_booking_and_ledger_integrity.sql) bổ sung hai chỉ mục duy nhất có điều kiện và view thời gian nghiệp vụ, đồng thời điều chỉnh quyền ghi và các hàm xử lý giao dịch.

`PRIMARY KEY` đồng nghĩa với khóa chính (PK). `REFERENCES` chỉ khóa ngoại (FK). `NULLABLE` cho phép cột nhận giá trị `NULL`. Cột không ghi `DEFAULT` không có mặc định khai báo, trừ cơ chế cấp số `IDENTITY`. Giá trị do trigger gán được mô tả riêng. Thời điểm dùng `TIMESTAMPTZ`, giờ làm việc dùng `TIME`, tiền dùng `BIGINT` theo đồng Việt Nam.

## Kiểu liệt kê

| Kiểu | Giá trị |
|---|---|
| `public.appointment_status` | `'booked', 'deposit_paid', 'completed', 'cancelled'` |
| `public.payment_transaction_type` | `'deposit', 'final_payment', 'refund'` |
| `public.staff_role` | `'hq_admin', 'branch_manager'` |

## 1. `public.branches` — Danh mục chi nhánh

| Column | Data Type | Constraint | Description |
|---|---|---|---|
| `id` | `BIGINT` | `NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY` | Định danh chi nhánh |
| `code` | `TEXT` | `NOT NULL UNIQUE` | Mã chi nhánh ổn định (`'Q1_HCM'`, `'CG_HN'`, `'HC_DN'`) |
| `name` | `TEXT` | `NOT NULL` | Tên hiển thị |
| `address` | `TEXT` | `NOT NULL` | Địa chỉ chi nhánh |
| `phone` | `VARCHAR(15)` | `NULLABLE` | Số điện thoại lễ tân chi nhánh |
| `timezone` | `TEXT` | `NOT NULL DEFAULT 'Asia/Ho_Chi_Minh'`, `chk_branches_timezone_nonempty` | Múi giờ chuẩn chi nhánh |
| `open_time` | `TIME` | `NOT NULL DEFAULT '08:00:00'`, `chk_branches_hours` | Giờ mở cửa (`08:00:00`) |
| `close_time` | `TIME` | `NOT NULL DEFAULT '21:00:00'`, `chk_branches_hours` | Giờ đóng cửa (`21:00:00`) |
| `is_active` | `BOOLEAN` | `NOT NULL DEFAULT TRUE` | Trạng thái hoạt động |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Thời điểm tạo bản ghi |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Thời điểm cập nhật gần nhất |

- `chk_branches_hours` áp dụng `CHECK (close_time > open_time)`.
- `chk_branches_timezone_nonempty` áp dụng `CHECK (btrim(timezone) <> '')`.

## 2. `public.practitioners` — Đội ngũ chuyên viên

| Column | Data Type | Constraint | Description |
|---|---|---|---|
| `id` | `BIGINT` | `NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY` | Mã chuyên viên |
| `branch_id` | `BIGINT` | `NOT NULL REFERENCES public.branches(id) ON DELETE RESTRICT` | Chi nhánh cố định của chuyên viên |
| `full_name` | `TEXT` | `NOT NULL` | Họ tên |
| `specialty` | `TEXT` | `NOT NULL` | Chuyên môn |
| `work_start_time` | `TIME` | `NOT NULL DEFAULT '08:30:00'`, `chk_practitioners_hours` | Giờ bắt đầu ca làm việc |
| `work_end_time` | `TIME` | `NOT NULL DEFAULT '20:30:00'`, `chk_practitioners_hours` | Giờ kết thúc ca làm việc |
| `working_days` | `SMALLINT[]` | `NOT NULL DEFAULT '{1,2,3,4,5,6,7}'`, `chk_practitioners_working_days` | Thứ trong tuần theo ISO, từ 1 (thứ Hai) đến 7 (Chủ nhật) |
| `is_active` | `BOOLEAN` | `NOT NULL DEFAULT TRUE` | `FALSE` nếu chuyên viên đã nghỉ (không nhận lịch mới) |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Thời điểm tạo |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Thời điểm cập nhật |

- `UNIQUE (id, branch_id)`
- `chk_practitioners_hours` áp dụng `CHECK (work_end_time > work_start_time)`.
- `chk_practitioners_working_days` áp dụng `CHECK ( cardinality(working_days) > 0 AND working_days <@ ARRAY[1,2,3,4,5,6,7]::SMALLINT[] )`.

## 3. `public.customers` — Hồ sơ khách hàng toàn chuỗi

| Column | Data Type | Constraint | Description |
|---|---|---|---|
| `id` | `BIGINT` | `NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY` | Mã khách hàng xuyên chi nhánh |
| `phone_normalized` | `TEXT` | `NOT NULL UNIQUE`, `chk_customers_phone_format` | Số điện thoại 10 chữ số sau chuẩn hóa bằng `normalize_vn_phone` |
| `full_name` | `TEXT` | `NOT NULL`, `chk_customers_name_nonempty` | Họ tên khách hàng |
| `email` | `TEXT` | `NULLABLE` | Email (nếu có) |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Ngày tạo hồ sơ |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Ngày cập nhật |

- `chk_customers_phone_format` áp dụng `CHECK (phone_normalized ~ '^0[35789][0-9]{8}$')`.
- `chk_customers_name_nonempty` áp dụng `CHECK (btrim(full_name) <> '')`.

## 4. `public.services` — Danh mục dịch vụ và trạng thái kinh doanh

| Column | Data Type | Constraint | Description |
|---|---|---|---|
| `id` | `BIGINT` | `NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY` | Mã dịch vụ |
| `code` | `TEXT` | `NOT NULL UNIQUE` | Mã dịch vụ |
| `name` | `TEXT` | `NOT NULL` | Tên dịch vụ |
| `description` | `TEXT` | `NULLABLE` | Mô tả ngắn |
| `current_price` | `BIGINT` | `NOT NULL`, `chk_services_price_positive` | Giá niêm yết hiện hành (đồng, ví dụ `450000`) |
| `current_duration_minutes` | `INTEGER` | `NOT NULL`, `chk_services_duration_valid` | Thời lượng hiện hành (phút, ví dụ `60`) |
| `is_active` | `BOOLEAN` | `NOT NULL DEFAULT TRUE`, `chk_services_soft_delete_sync` | `FALSE` nếu ngừng kinh doanh |
| `discontinued_at` | `TIMESTAMPTZ` | `NULLABLE`, `chk_services_soft_delete_sync` | Thời điểm ngừng bán |
| `deleted_at` | `TIMESTAMPTZ` | `NULLABLE`, `chk_services_soft_delete_sync` | Dấu thời gian Soft Delete |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Ngày tạo |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Ngày cập nhật |

- `chk_services_price_positive` áp dụng `CHECK (current_price > 0)`.
- `chk_services_duration_valid` áp dụng `CHECK (current_duration_minutes > 0 AND current_duration_minutes <= 480)`.
- `chk_services_soft_delete_sync` áp dụng `CHECK ( (is_active = TRUE AND discontinued_at IS NULL AND deleted_at IS NULL) OR (is_active = FALSE AND (discontinued_at IS NOT NULL OR deleted_at IS NOT NULL)) )`.

## 5. `public.service_price_history` — Lịch sử điều chỉnh bảng giá

| Column | Data Type | Constraint | Description |
|---|---|---|---|
| `id` | `BIGINT` | `NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY` | Mã bản ghi điều chỉnh |
| `service_id` | `BIGINT` | `NOT NULL REFERENCES public.services(id) ON DELETE RESTRICT` | Dịch vụ thay đổi |
| `old_price` | `BIGINT` | `NULLABLE`, `chk_sph_old_price_positive` | Giá trước khi đổi (`NULL` khi tạo mới) |
| `new_price` | `BIGINT` | `NOT NULL`, `chk_sph_new_price_positive` | Giá mới (đồng) |
| `old_duration_minutes` | `INTEGER` | `NULLABLE`, `chk_sph_old_duration_valid` | Thời lượng cũ |
| `new_duration_minutes` | `INTEGER` | `NOT NULL`, `chk_sph_new_duration_valid` | Thời lượng mới |
| `reason` | `TEXT` | `NULLABLE` | Lý do điều chỉnh |
| `changed_by` | `UUID` | `NULLABLE REFERENCES auth.users(id) ON DELETE RESTRICT` | Người chỉnh sửa |
| `changed_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Thời điểm thay đổi |

- `chk_sph_new_price_positive` áp dụng `CHECK (new_price > 0)`.
- `chk_sph_new_duration_valid` áp dụng `CHECK (new_duration_minutes > 0 AND new_duration_minutes <= 480)`.
- `chk_sph_old_price_positive` áp dụng `CHECK (old_price IS NULL OR old_price > 0)`.
- `chk_sph_old_duration_valid` áp dụng `CHECK (old_duration_minutes IS NULL OR (old_duration_minutes > 0 AND old_duration_minutes <= 480))`.

## 6. `public.staff_profiles` — Hồ sơ phân quyền nhân sự nội bộ

| Column | Data Type | Constraint | Description |
|---|---|---|---|
| `id` | `UUID` | `NOT NULL PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE` | Khớp `auth.uid()` của người dùng đăng nhập |
| `full_name` | `TEXT` | `NOT NULL` | Họ tên nhân sự |
| `email` | `TEXT` | `NOT NULL UNIQUE` | Email hồ sơ nhân sự |
| `role` | `public.staff_role` | `NOT NULL`, `chk_staff_role_branch` | `'hq_admin'` hoặc `'branch_manager'` |
| `branch_id` | `BIGINT` | `NULLABLE REFERENCES public.branches(id) ON DELETE RESTRICT`, `chk_staff_role_branch` | Chi nhánh quản lý (`NULL` cho `hq_admin`) |
| `is_active` | `BOOLEAN` | `NOT NULL DEFAULT TRUE` | Trạng thái kích hoạt tài khoản |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Ngày tạo |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Ngày cập nhật |

- `chk_staff_role_branch` áp dụng `CHECK ( (role = 'hq_admin' AND branch_id IS NULL) OR (role = 'branch_manager' AND branch_id IS NOT NULL) )`.

## 7. `public.appointments` — Lịch hẹn

| Column | Data Type | Constraint | Description |
|---|---|---|---|
| `id` | `BIGINT` | `NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY` | Mã lịch hẹn nội bộ |
| `booking_code` | `TEXT` | `NOT NULL UNIQUE` | Mã đặt lịch do trigger cấp khi thiếu hoặc trống, dùng `booking_code_seq` |
| `branch_id` | `BIGINT` | `NOT NULL REFERENCES public.branches(id) ON DELETE RESTRICT`, `fk_appointments_practitioner_branch` | Chi nhánh thực hiện |
| `practitioner_id` | `BIGINT` | `NOT NULL`, `fk_appointments_practitioner_branch`, `excl_appointments_no_overlap` | Chuyên viên phụ trách |
| `customer_id` | `BIGINT` | `NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT` | Khách hàng |
| `start_time` | `TIMESTAMPTZ` | `NOT NULL`, `chk_appointments_time_valid`, `chk_appointments_duration_match`, `excl_appointments_no_overlap` | Thời điểm bắt đầu |
| `end_time` | `TIMESTAMPTZ` | `NOT NULL`, `chk_appointments_time_valid`, `chk_appointments_duration_match`, `excl_appointments_no_overlap` | Thời điểm kết thúc |
| `total_duration_minutes` | `INTEGER` | `NOT NULL`, `chk_appointments_duration_positive`, `chk_appointments_duration_match` | Tổng phút = tổng `duration_minutes_snapshot` |
| `total_amount` | `BIGINT` | `NOT NULL`, `chk_appointments_total_amount_nonneg` | Tổng tiền = tổng `unit_price_snapshot` (đồng) |
| `status` | `public.appointment_status` | `NOT NULL DEFAULT 'booked'`, `chk_appointments_cancelled_meta`, `chk_appointments_completed_meta`, `excl_appointments_no_overlap` | `'booked'`, `'deposit_paid'`, `'completed'`, `'cancelled'` |
| `notes` | `TEXT` | `NULLABLE` | Ghi chú đặt lịch |
| `cancelled_reason` | `TEXT` | `NULLABLE` | Lý do hủy (nếu hủy) |
| `cancelled_at` | `TIMESTAMPTZ` | `NULLABLE`, `chk_appointments_cancelled_meta` | Thời điểm hủy |
| `completed_at` | `TIMESTAMPTZ` | `NULLABLE`, `chk_appointments_completed_meta` | Thời điểm hoàn thành và thu đủ |
| `created_by` | `UUID` | `NULLABLE REFERENCES auth.users(id) ON DELETE RESTRICT` | Người tạo (`NULL` nếu `anon` tự đặt) |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Thời điểm đặt lịch |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Thời điểm cập nhật |

- `UNIQUE (id, branch_id)`
- `fk_appointments_practitioner_branch` áp dụng `FOREIGN KEY (practitioner_id, branch_id) REFERENCES public.practitioners(id, branch_id) ON DELETE RESTRICT ON UPDATE RESTRICT`.
- `chk_appointments_time_valid` áp dụng `CHECK (end_time > start_time)`.
- `chk_appointments_duration_positive` áp dụng `CHECK (total_duration_minutes > 0)`.
- `chk_appointments_duration_match` áp dụng `CHECK (EXTRACT(EPOCH FROM (end_time - start_time)) = total_duration_minutes * 60)`.
- `chk_appointments_total_amount_nonneg` áp dụng `CHECK (total_amount >= 0)`.
- `chk_appointments_cancelled_meta` áp dụng `CHECK ( (status = 'cancelled' AND cancelled_at IS NOT NULL) OR (status <> 'cancelled' AND cancelled_at IS NULL) )`.
- `chk_appointments_completed_meta` áp dụng `CHECK ( (status = 'completed' AND completed_at IS NOT NULL) OR (status <> 'completed' AND completed_at IS NULL) )`.
- `excl_appointments_no_overlap` áp dụng `EXCLUDE USING gist ( practitioner_id WITH =, tstzrange(start_time, end_time, '[)') WITH && ) WHERE (status <> 'cancelled')`.

## 8. `public.appointment_items` — Chi tiết dịch vụ và giá tại thời điểm đặt

| Column | Data Type | Constraint | Description |
|---|---|---|---|
| `id` | `BIGINT` | `NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY` | Mã dòng chi tiết |
| `appointment_id` | `BIGINT` | `NOT NULL REFERENCES public.appointments(id) ON DELETE RESTRICT` | Lịch hẹn cha |
| `service_id` | `BIGINT` | `NOT NULL REFERENCES public.services(id) ON DELETE RESTRICT` | Tham chiếu dịch vụ |
| `sequence_order` | `INTEGER` | `NOT NULL`, `chk_items_seq_positive` | Thứ tự dịch vụ trong lịch, bắt đầu từ 1 theo RPC |
| `service_name_snapshot` | `TEXT` | `NOT NULL`, `chk_items_name_nonempty` | Tên dịch vụ lúc đặt |
| `unit_price_snapshot` | `BIGINT` | `NOT NULL`, `chk_items_price_positive` | Giá snapshot (đồng) lúc đặt |
| `duration_minutes_snapshot` | `INTEGER` | `NOT NULL`, `chk_items_duration_valid` | Thời lượng snapshot (phút) lúc đặt |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Thời điểm ghi |

- `UNIQUE (appointment_id, sequence_order)`
- `chk_items_seq_positive` áp dụng `CHECK (sequence_order > 0)`.
- `chk_items_name_nonempty` áp dụng `CHECK (btrim(service_name_snapshot) <> '')`.
- `chk_items_price_positive` áp dụng `CHECK (unit_price_snapshot > 0)`.
- `chk_items_duration_valid` áp dụng `CHECK (duration_minutes_snapshot > 0 AND duration_minutes_snapshot <= 480)`.

## 9. `public.payment_transactions` — Sổ cái giao dịch tiền bất biến

| Column | Data Type | Constraint | Description |
|---|---|---|---|
| `id` | `BIGINT` | `NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY` | Mã bút toán giao dịch |
| `appointment_id` | `BIGINT` | `NOT NULL`, `fk_pt_appointment_branch` | Lịch hẹn liên quan |
| `branch_id` | `BIGINT` | `NOT NULL`, `fk_pt_appointment_branch` | Chi nhánh của lịch, dùng để lọc giao dịch theo RLS và kỳ báo cáo |
| `transaction_type` | `public.payment_transaction_type` | `NOT NULL` | `'deposit'`, `'final_payment'`, hoặc `'refund'` |
| `amount` | `BIGINT` | `NOT NULL`, `chk_pt_amount_positive` | Giá trị bút toán tính bằng đồng, lớn hơn 0 |
| `payment_method` | `TEXT` | `NOT NULL DEFAULT 'cash'`, `chk_pt_method_valid` | `'cash'`, `'bank_transfer'`, `'card'`, `'ewallet'` |
| `transacted_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Thời điểm phát sinh dòng tiền (dùng cho báo cáo Thực thu ròng) |
| `reference_code` | `TEXT` | `NULLABLE` | Mã tham chiếu ngân hàng / hóa đơn |
| `notes` | `TEXT` | `NULLABLE` | Ghi chú giao dịch |
| `recorded_by` | `UUID` | `NULLABLE REFERENCES auth.users(id) ON DELETE RESTRICT` | Nhân sự thu/hoàn tiền |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Thời điểm ghi hệ thống |

- `fk_pt_appointment_branch` áp dụng `FOREIGN KEY (appointment_id, branch_id) REFERENCES public.appointments(id, branch_id) ON DELETE RESTRICT ON UPDATE RESTRICT`.
- `chk_pt_amount_positive` áp dụng `CHECK (amount > 0)`.
- `chk_pt_method_valid` áp dụng `CHECK (payment_method IN ('cash', 'bank_transfer', 'card', 'ewallet'))`.
- Index duy nhất `uq_payment_charge` áp dụng cho `(appointment_id, transaction_type) WHERE transaction_type IN ('deposit', 'final_payment')`.
- Index duy nhất `uq_payment_reference` áp dụng cho `(appointment_id, btrim(reference_code)) WHERE reference_code IS NOT NULL AND btrim(reference_code) <> ''`.

## 10. `public.status_history` — Nhật ký chuyển trạng thái bất biến

| Column | Data Type | Constraint | Description |
|---|---|---|---|
| `id` | `BIGINT` | `NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY` | Mã dòng nhật ký |
| `appointment_id` | `BIGINT` | `NOT NULL`, `fk_sh_appointment_branch` | Lịch hẹn |
| `branch_id` | `BIGINT` | `NOT NULL`, `fk_sh_appointment_branch` | Chi nhánh (phục vụ RLS) |
| `old_status` | `public.appointment_status` | `NULLABLE` | Trạng thái trước |
| `new_status` | `public.appointment_status` | `NOT NULL` | Trạng thái mới |
| `reason` | `TEXT` | `NULLABLE` | Lý do chuyển trạng thái |
| `changed_by` | `UUID` | `NULLABLE REFERENCES auth.users(id) ON DELETE RESTRICT` | Tài khoản thao tác |
| `changed_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()` | Mốc ghi nhận gốc, xem thêm `status_timeline.effective_at` |

- `fk_sh_appointment_branch` áp dụng `FOREIGN KEY (appointment_id, branch_id) REFERENCES public.appointments(id, branch_id) ON DELETE RESTRICT ON UPDATE RESTRICT`.

## 11. View `public.status_timeline`

View kế thừa tám cột của `status_history` và bổ sung một cột tính toán. Các khóa và ràng buộc nằm trên bảng nguồn. View dùng `security_invoker` và cấp `SELECT` cho `authenticated`, nên quyền trên bảng nguồn và RLS của người gọi vẫn có hiệu lực.

| Column | Data Type | Constraint | Description |
|---|---|---|---|
| `effective_at` | `TIMESTAMPTZ` | Biểu thức `COALESCE(t.transacted_at, h.changed_at)` | Dùng thời điểm giao dịch cọc khi trạng thái mới là `deposit_paid` và khớp cả lịch lẫn chi nhánh. Các trường hợp khác giữ mốc gốc. |

## Quy tắc ghi và truy cập sau migration 004

- [Migration 003](../supabase/migrations/003_require_deposit_before_completion.sql) thay thế hai hàm trigger, giữ nguyên cấu trúc cột. Khoản cọc nằm giữa 0 và tổng tiền, không gồm hai đầu. Thanh toán cuối chỉ được ghi khi lịch đã cọc và thu đủ số dư.

- `authenticated` chỉ có quyền cập nhật trực tiếp cột `appointments.notes` trên các dòng RLS cho phép. Việc đặt lịch và ghi sổ đi qua RPC.
- [Migration 004](../supabase/migrations/004_cross_branch_booking.sql) giữ quyền sửa hồ sơ cho HQ. Quản lý chỉ đọc hồ sơ khách có lịch mang ID nhỏ nhất tại chi nhánh mình. RPC đặt lịch dùng lại hồ sơ theo số điện thoại chuẩn hóa kể cả khi hồ sơ nằm ngoài phạm vi đọc.
- `trg_appointments_log_status_history` lấy giờ giao dịch cọc cho lần chuyển sang `deposit_paid`. Dữ liệu nhập cũ được đối chiếu qua view.
- Các ràng buộc nhiều cột áp dụng trên cùng một dòng. Tổng qua nhiều dòng dịch vụ được tạo trong RPC và đối chiếu trong [báo cáo dữ liệu](seed_summary.md).

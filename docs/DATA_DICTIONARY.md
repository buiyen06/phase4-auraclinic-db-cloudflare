# DATA DICTIONARY — AURACLINIC DATABASE (PHASE 4A)

Tài liệu này giải thích chi tiết toàn bộ **10 bảng** và **3 kiểu ENUM** trong schema `public` của hệ thống **AuraClinic** (triển khai tại `supabase/migrations/001_auraclinic_schema.sql`), viết theo ngôn ngữ dễ hiểu cho người mới học Database và khớp 100% với PostgreSQL thực tế.

---

## Tổng quan kiểu dữ liệu chuẩn sử dụng
- **`BIGINT GENERATED ALWAYS AS IDENTITY`**: Số nguyên 64-bit tự tăng tuần tự do PostgreSQL sinh tự động (dùng làm khóa chính cho 9 bảng dữ liệu nghiệp vụ để đạt tốc độ cao và tối ưu Index B-tree).
- **`UUID`**: Định danh 128-bit (dùng riêng cho `staff_profiles.id` để khớp 1–1 với tài khoản đăng nhập Supabase Auth `auth.users.id`).
- **`BIGINT` cho tiền VNĐ**: Lưu đơn vị đồng nguyên vẹn (ví dụ `450000`), **tuyệt đối không dùng `FLOAT` hay `REAL`** để tránh sai số làm tròn dấu phẩy động.
- **`TIMESTAMPTZ`**: Timestamp có múi giờ (PostgreSQL lưu UTC chuẩn xác, hiển thị/lọc theo múi giờ Việt Nam `Asia/Ho_Chi_Minh`).

## Các kiểu ENUM định nghĩa trước
1. `public.appointment_status`: `'booked'`, `'deposit_paid'`, `'completed'`, `'cancelled'`
2. `public.payment_transaction_type`: `'deposit'`, `'final_payment'`, `'refund'`
3. `public.staff_role`: `'hq_admin'`, `'branch_manager'`

---

## 1. Bảng `public.branches` — Danh mục chi nhánh

- **Mục đích:** Lưu thông tin các cơ sở phòng khám trong chuỗi AuraClinic (3 chi nhánh: Quận 1 — TP.HCM, Cầu Giấy — Hà Nội, Hải Châu — Đà Nẵng).
- **Tại sao cần bảng này:** Tách thông tin chi nhánh thành 1 bảng riêng (chuẩn 3NF) để không phải lặp lại tên/địa chỉ chi nhánh ở hàng chục nghìn dòng lịch hẹn, đồng thời làm gốc để phân quyền RLS cho `branch_manager`.
- **Quan hệ:** `1-N` với `practitioners`, `staff_profiles`, `appointments`.
- **Quyền truy cập:** `anon` chỉ đọc các chi nhánh `is_active = TRUE`; `branch_manager` đọc đúng chi nhánh mình; `hq_admin` đọc/ghi toàn bộ.

| Cột | Kiểu dữ liệu | Ràng buộc | Ý nghĩa & Ví dụ |
|---|---|---|---|
| `id` | `BIGINT` | `PK`, `IDENTITY` | Mã định danh nội bộ chi nhánh (`1`, `2`, `3`) |
| `code` | `TEXT` | `NOT NULL`, `UNIQUE` | Mã chi nhánh ổn định (`'Q1_HCM'`, `'CG_HN'`, `'HC_DN'`) |
| `name` | `TEXT` | `NOT NULL` | Tên hiển thị (`'Quận 1 — TP.HCM'`) |
| `address` | `TEXT` | `NOT NULL` | Địa chỉ chi nhánh |
| `phone` | `VARCHAR(15)` | Nullable | Số điện thoại lễ tân chi nhánh |
| `timezone` | `TEXT` | `NOT NULL`, `DEFAULT 'Asia/Ho_Chi_Minh'`, `CHECK <> ''` | Múi giờ chuẩn chi nhánh |
| `open_time` | `TIME` | `NOT NULL`, `DEFAULT '08:00:00'` | Giờ mở cửa (`08:00:00`) |
| `close_time` | `TIME` | `NOT NULL`, `DEFAULT '21:00:00'`, `CHECK > open_time` | Giờ đóng cửa (`21:00:00`) |
| `is_active` | `BOOLEAN` | `NOT NULL`, `DEFAULT TRUE` | Trạng thái hoạt động |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Thời điểm tạo bản ghi |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Thời điểm cập nhật gần nhất |

- **Lỗi nếu thiết kế sai:** Nếu chỉ lưu `branch_name` dạng chữ tự do trong `appointments`, dễ bị gõ sai chính tả (`"Quan 1"` vs `"Q1"`), gây sai lệch toàn bộ báo cáo và gãy cơ chế cách ly RLS.

---

## 2. Bảng `public.practitioners` — Đội ngũ chuyên viên / bác sĩ

- **Mục đích:** Quản lý ~15 chuyên viên trị liệu; mỗi người làm việc cố định tại 1 chi nhánh với khung giờ làm việc và trạng thái đang làm/đã nghỉ.
- **Tại sao cần bảng này:** Theo dõi lịch làm việc, chống đặt trùng giờ cho từng chuyên viên và giữ lại lịch sử khám ngay cả khi chuyên viên nghỉ việc (`is_active = FALSE`).
- **Ràng buộc đặc biệt:** `UNIQUE (id, branch_id)` — dùng làm mục tiêu cho **Composite Foreign Key** từ bảng `appointments`, ép buộc chuyên viên của lịch hẹn luôn thuộc đúng chi nhánh của lịch hẹn đó.

| Cột | Kiểu dữ liệu | Ràng buộc | Ý nghĩa & Ví dụ |
|---|---|---|---|
| `id` | `BIGINT` | `PK`, `IDENTITY` | Mã chuyên viên |
| `branch_id` | `BIGINT` | `NOT NULL`, `FK -> branches(id) ON DELETE RESTRICT` | Chi nhánh cố định của chuyên viên |
| `full_name` | `TEXT` | `NOT NULL` | Họ tên (`'BS. Trần Minh Khang'`) |
| `specialty` | `TEXT` | `NOT NULL` | Chuyên môn (`'Trị liệu cơ xương khớp'`) |
| `work_start_time` | `TIME` | `NOT NULL`, `DEFAULT '08:30:00'` | Giờ bắt đầu ca làm việc |
| `work_end_time` | `TIME` | `NOT NULL`, `DEFAULT '20:30:00'`, `CHECK > work_start_time` | Giờ kết thúc ca làm việc |
| `working_days` | `SMALLINT[]` | `NOT NULL`, `DEFAULT '{1..7}'`, `CHECK <@ {1..7}` | Các thứ làm việc trong tuần (1=Thứ 2 .. 7=CN) |
| `is_active` | `BOOLEAN` | `NOT NULL`, `DEFAULT TRUE` | `FALSE` nếu chuyên viên đã nghỉ (không nhận lịch mới) |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Thời điểm tạo |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Thời điểm cập nhật |

- **Lỗi nếu thiết kế sai:** Nếu thiếu `UNIQUE(id, branch_id)` hoặc thiếu Composite FK, hệ thống có thể lưu nhầm lịch hẹn ở Quận 1 nhưng gắn chuyên viên Hà Nội; nếu `DELETE` chuyên viên khi nghỉ việc, toàn bộ lịch sử doanh thu và KPI Top chuyên viên bị mất.

---

## 3. Bảng `public.customers` — Hồ sơ khách hàng toàn chuỗi

- **Mục đích:** Lưu 3.000 hồ sơ khách hàng duy nhất trên toàn chuỗi, định danh bằng số điện thoại Việt Nam chuẩn hóa 10 chữ số.
- **Tại sao cần bảng này:** Một khách hàng đặt hôm nay tại Quận 1 và tháng sau tại Cầu Giấy vẫn dùng chung một `customer_id`, giúp tính chính xác tổng chi tiêu tích lũy (LTV) và tỷ lệ khách hàng quay lại.
- **Quyền truy cập:** `anon` **cấm đọc hoàn toàn** để tránh lộ SĐT khách hàng; `branch_manager` chỉ xem khách đã đặt tại chi nhánh mình; `hq_admin` xem toàn chuỗi.

| Cột | Kiểu dữ liệu | Ràng buộc | Ý nghĩa & Ví dụ |
|---|---|---|---|
| `id` | `BIGINT` | `PK`, `IDENTITY` | Mã khách hàng xuyên chi nhánh |
| `phone_normalized` | `TEXT` | `NOT NULL`, `UNIQUE`, `CHECK ~ '^0[35789][0-9]{8}$'` | SĐT chuẩn hóa 10 số (`'0912345678'`) — lưu `TEXT` để Trigger chuẩn hóa `+84`/dấu cách trước khi `CHECK` |
| `full_name` | `TEXT` | `NOT NULL`, `CHECK <> ''` | Họ tên khách hàng |
| `email` | `TEXT` | Nullable | Email (nếu có) |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Ngày tạo hồ sơ |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Ngày cập nhật |

- **Lỗi nếu thiết kế sai:** Lưu SĐT bằng `INTEGER` sẽ làm **rơi mất số `0` đầu tiên** (`0912345678` thành `912345678`). Không chuẩn hóa `+84`/`84`/dấu cách và thiếu `UNIQUE` sẽ sinh nhiều `customer_id` trùng lặp cho 1 người.

---

## 4. Bảng `public.services` — Danh mục dịch vụ & Soft Delete

- **Mục đích:** Lưu ~18 dịch vụ chăm sóc/trị liệu, giá niêm yết hiện tại, thời lượng hiện tại và trạng thái kinh doanh.
- **Cơ chế Soft Delete:** Ngừng bán bằng cách đặt `is_active = FALSE` (trigger tự ghi `discontinued_at`), đồng thời `appointment_items.service_id` dùng `ON DELETE RESTRICT` để **cấm xóa vật lý** dịch vụ đã từng phát sinh lịch hẹn.

| Cột | Kiểu dữ liệu | Ràng buộc | Ý nghĩa & Ví dụ |
|---|---|---|---|
| `id` | `BIGINT` | `PK`, `IDENTITY` | Mã dịch vụ |
| `code` | `TEXT` | `NOT NULL`, `UNIQUE` | Mã dịch vụ (`'SVC-01'`) |
| `name` | `TEXT` | `NOT NULL` | Tên dịch vụ (`'Trị liệu cổ vai gáy chuyên sâu'`) |
| `description` | `TEXT` | Nullable | Mô tả ngắn |
| `current_price` | `BIGINT` | `NOT NULL`, `CHECK > 0` | Giá niêm yết hiện hành (VNĐ, ví dụ `450000`) |
| `current_duration_minutes` | `INTEGER` | `NOT NULL`, `CHECK 1..480` | Thời lượng hiện hành (phút, ví dụ `60`) |
| `is_active` | `BOOLEAN` | `NOT NULL`, `DEFAULT TRUE` | `FALSE` nếu ngừng kinh doanh |
| `discontinued_at` | `TIMESTAMPTZ` | Nullable (`CHECK` đồng bộ `is_active`) | Thời điểm ngừng bán |
| `deleted_at` | `TIMESTAMPTZ` | Nullable (`CHECK` đồng bộ `is_active`) | Dấu thời gian Soft Delete |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Ngày tạo |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Ngày cập nhật |

---

## 5. Bảng `public.service_price_history` — Lịch sử điều chỉnh bảng giá

- **Mục đích:** Tự động ghi lại mỗi lần danh mục `services` thay đổi `current_price` hoặc `current_duration_minutes` qua trigger `trg_services_audit_price`.
- **Tại sao cần bảng này:** Truy vết các đợt tăng/giảm giá của phòng khám theo thời gian mà không làm thay đổi dữ liệu lịch hẹn cũ.

| Cột | Kiểu dữ liệu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `id` | `BIGINT` | `PK`, `IDENTITY` | Mã log điều chỉnh |
| `service_id` | `BIGINT` | `NOT NULL`, `FK -> services(id) ON DELETE RESTRICT` | Dịch vụ thay đổi |
| `old_price` | `BIGINT` | Nullable (`CHECK > 0`) | Giá trước khi đổi (`NULL` khi tạo mới) |
| `new_price` | `BIGINT` | `NOT NULL`, `CHECK > 0` | Giá mới (VNĐ) |
| `old_duration_minutes` | `INTEGER` | Nullable | Thời lượng cũ |
| `new_duration_minutes` | `INTEGER` | `NOT NULL`, `CHECK 1..480` | Thời lượng mới |
| `reason` | `TEXT` | Nullable | Lý do điều chỉnh |
| `changed_by` | `UUID` | Nullable, `FK -> auth.users(id) ON DELETE SET NULL` | Người chỉnh sửa |
| `changed_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Thời điểm thay đổi |

---

## 6. Bảng `public.staff_profiles` — Hồ sơ phân quyền nhân sự nội bộ

- **Mục đích:** Gắn tài khoản Supabase Auth (`auth.users`) với vai trò nội bộ (`hq_admin` hoặc `branch_manager`) và `branch_id` đáng tin cậy để phục vụ RLS.
- **Ràng buộc bảo mật:** `CHECK ((role = 'hq_admin' AND branch_id IS NULL) OR (role = 'branch_manager' AND branch_id IS NOT NULL))` kết hợp trigger chống `branch_manager` tự sửa `role` hoặc `branch_id`.

| Cột | Kiểu dữ liệu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `id` | `UUID` | `PK`, `FK -> auth.users(id) ON DELETE CASCADE` | Khớp `auth.uid()` của người dùng đăng nhập |
| `full_name` | `TEXT` | `NOT NULL` | Họ tên quản lý/admin |
| `email` | `TEXT` | `NOT NULL`, `UNIQUE` | Email đăng nhập |
| `role` | `public.staff_role` | `NOT NULL` | `'hq_admin'` hoặc `'branch_manager'` |
| `branch_id` | `BIGINT` | Nullable, `FK -> branches(id) ON DELETE RESTRICT` | Chi nhánh quản lý (`NULL` cho `hq_admin`) |
| `is_active` | `BOOLEAN` | `NOT NULL`, `DEFAULT TRUE` | Trạng thái kích hoạt tài khoản |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Ngày tạo |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Ngày cập nhật |

---

## 7. Bảng `public.appointments` — Lịch hẹn (Bảng giao dịch trung tâm)

- **Mục đích:** Lưu 10.000 lịch hẹn; bảo vệ không đặt trùng giờ bằng **GiST Exclusion Constraint**, kiểm soát chuyển trạng thái bằng **State Machine Trigger**, và lưu tổng thời lượng/tổng tiền snapshot.
- **Ràng buộc cốt lõi:**
  - `excl_appointments_no_overlap`: `EXCLUDE USING gist (practitioner_id WITH =, tstzrange(start_time, end_time, '[)') WITH &&) WHERE (status <> 'cancelled')`.
  - `fk_appointments_practitioner_branch`: `FOREIGN KEY (practitioner_id, branch_id) REFERENCES practitioners(id, branch_id)`.
  - `chk_appointments_duration_match`: `EXTRACT(EPOCH FROM (end_time - start_time)) = total_duration_minutes * 60`.
  - `UNIQUE (id, branch_id)`: cho phép bảng con thừa kế đúng `branch_id`.

| Cột | Kiểu dữ liệu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `id` | `BIGINT` | `PK`, `IDENTITY` | Mã lịch hẹn nội bộ |
| `booking_code` | `TEXT` | `NOT NULL`, `UNIQUE` | Mã đặt lịch thân thiện (`'AC-20260715-000123'`) |
| `branch_id` | `BIGINT` | `NOT NULL`, `FK -> branches(id)` | Chi nhánh thực hiện |
| `practitioner_id` | `BIGINT` | `NOT NULL`, Composite FK với `branch_id` | Chuyên viên phụ trách |
| `customer_id` | `BIGINT` | `NOT NULL`, `FK -> customers(id)` | Khách hàng |
| `start_time` | `TIMESTAMPTZ` | `NOT NULL` | Thời điểm bắt đầu |
| `end_time` | `TIMESTAMPTZ` | `NOT NULL`, `CHECK > start_time` | Thời điểm kết thúc |
| `total_duration_minutes` | `INTEGER` | `NOT NULL`, `CHECK > 0` | Tổng phút = tổng `duration_minutes_snapshot` |
| `total_amount` | `BIGINT` | `NOT NULL`, `CHECK >= 0` | Tổng tiền = tổng `unit_price_snapshot` (VNĐ) |
| `status` | `public.appointment_status` | `NOT NULL`, `DEFAULT 'booked'` | `'booked'`, `'deposit_paid'`, `'completed'`, `'cancelled'` |
| `notes` | `TEXT` | Nullable | Ghi chú đặt lịch |
| `cancelled_reason` | `TEXT` | Nullable | Lý do hủy (nếu hủy) |
| `cancelled_at` | `TIMESTAMPTZ` | Nullable (`CHECK` đồng bộ `status`) | Thời điểm hủy |
| `completed_at` | `TIMESTAMPTZ` | Nullable (`CHECK` đồng bộ `status`) | Thời điểm hoàn thành & thu đủ |
| `created_by` | `UUID` | Nullable, `FK -> auth.users(id)` | Người tạo (`NULL` nếu `anon` tự đặt) |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Thời điểm đặt lịch |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Thời điểm cập nhật |

---

## 8. Bảng `public.appointment_items` — Chi tiết dịch vụ & Snapshot lịch sử

- **Mục đích:** Giải quyết quan hệ **N–N** giữa `appointments` và `services`, đồng thời "đóng băng" tên, giá và thời lượng của dịch vụ tại đúng thời điểm khách đặt lịch.
- **Bảo vệ bất biến:** Trigger `trg_appointment_items_protect_snapshot` chặn mọi câu lệnh `DELETE` và chặn `UPDATE` các cột snapshot sau khi đã tạo.

| Cột | Kiểu dữ liệu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `id` | `BIGINT` | `PK`, `IDENTITY` | Mã dòng chi tiết |
| `appointment_id` | `BIGINT` | `NOT NULL`, `FK -> appointments(id) ON DELETE RESTRICT` | Lịch hẹn cha |
| `service_id` | `BIGINT` | `NOT NULL`, `FK -> services(id) ON DELETE RESTRICT` | Tham chiếu dịch vụ (chặn xóa vật lý dịch vụ!) |
| `sequence_order` | `INTEGER` | `NOT NULL`, `CHECK > 0`, `UNIQUE(appointment_id, sequence_order)` | Thứ tự dịch vụ nối tiếp (`1, 2, 3...`) |
| `service_name_snapshot` | `TEXT` | `NOT NULL`, `CHECK <> ''` | Tên dịch vụ lúc đặt |
| `unit_price_snapshot` | `BIGINT` | `NOT NULL`, `CHECK > 0` | **Giá snapshot (VNĐ)** lúc đặt |
| `duration_minutes_snapshot` | `INTEGER` | `NOT NULL`, `CHECK 1..480` | **Thời lượng snapshot (phút)** lúc đặt |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Thời điểm ghi |

---

## 9. Bảng `public.payment_transactions` — Sổ cái giao dịch tiền bất biến

- **Mục đích:** Lưu từng giao dịch tiền theo mô hình **chỉ-thêm (Append-only Ledger)** — không ghi đè cột `paid_amount`.
- **Bảo vệ 3 lớp:**
  1. `REVOKE UPDATE, DELETE, TRUNCATE` đối với `PUBLIC`, `anon`, `authenticated`.
  2. Trigger `BEFORE UPDATE OR DELETE OR TRUNCATE` ném lỗi `42501` ngay lập tức.
  3. Trigger `BEFORE INSERT` khóa dòng `appointments ... FOR UPDATE` ngăn hoàn tiền vượt số dư ròng hoặc thu vượt `total_amount` khi nhiều request chạy song song.

| Cột | Kiểu dữ liệu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `id` | `BIGINT` | `PK`, `IDENTITY` | Mã bút toán giao dịch |
| `appointment_id` | `BIGINT` | `NOT NULL`, `FK -> appointments(id) ON DELETE RESTRICT` | Lịch hẹn liên quan |
| `branch_id` | `BIGINT` | `NOT NULL`, Composite FK `(appointment_id, branch_id) -> appointments(id, branch_id)` | Chi nhánh (giúp lọc RLS & KPI 1 trực tiếp bằng Index không cần JOIN) |
| `transaction_type` | `public.payment_transaction_type` | `NOT NULL` | `'deposit'`, `'final_payment'`, hoặc `'refund'` |
| `amount` | `BIGINT` | `NOT NULL`, `CHECK > 0` | Số tiền luôn dương (VNĐ) |
| `payment_method` | `TEXT` | `NOT NULL`, `DEFAULT 'cash'`, `CHECK IN (...)` | `'cash'`, `'bank_transfer'`, `'card'`, `'ewallet'` |
| `transacted_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Thời điểm phát sinh dòng tiền (dùng cho báo cáo Thực thu ròng) |
| `reference_code` | `TEXT` | Nullable | Mã tham chiếu ngân hàng / hóa đơn |
| `notes` | `TEXT` | Nullable | Ghi chú giao dịch |
| `recorded_by` | `UUID` | Nullable, `FK -> auth.users(id)` | Nhân sự thu/hoàn tiền |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Thời điểm ghi hệ thống |

---

## 10. Bảng `public.status_history` — Nhật ký chuyển trạng thái bất biến

- **Mục đích:** Tự động ghi lại mọi lần lịch hẹn đổi trạng thái phục vụ kiểm toán (`audit`).
- **Bảo vệ:** Không cấp quyền `INSERT/UPDATE/DELETE` cho người dùng qua API; dữ liệu được ghi tự động bởi trigger `trg_appointments_log_status_history` (`SECURITY DEFINER`), và bị khóa tuyệt đối trước `UPDATE`, `DELETE`, `TRUNCATE`.

| Cột | Kiểu dữ liệu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `id` | `BIGINT` | `PK`, `IDENTITY` | Mã dòng nhật ký |
| `appointment_id` | `BIGINT` | `NOT NULL`, `FK -> appointments(id) ON DELETE RESTRICT` | Lịch hẹn |
| `branch_id` | `BIGINT` | `NOT NULL`, Composite FK `(appointment_id, branch_id)` | Chi nhánh (phục vụ RLS) |
| `old_status` | `public.appointment_status` | Nullable (`NULL` lúc mới đặt `'booked'`) | Trạng thái trước |
| `new_status` | `public.appointment_status` | `NOT NULL` | Trạng thái mới |
| `reason` | `TEXT` | Nullable | Lý do chuyển trạng thái |
| `changed_by` | `UUID` | Nullable, `FK -> auth.users(id)` | Tài khoản thao tác |
| `changed_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Thời điểm chuyển trạng thái |

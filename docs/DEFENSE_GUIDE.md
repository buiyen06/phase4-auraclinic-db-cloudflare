# DEFENSE GUIDE — HƯỚNG DẪN FOUNDER TỰ TRẢ LỜI BẢO VỆ THIẾT KẾ DATABASE

> **Nguyên tắc học thuật bắt buộc:** Đề bài Phase 4A yêu cầu sinh viên tự viết bằng lời của mình phần trả lời 4 câu hỏi bảo vệ trong `DB_ARCHITECTURE.md`. Tài liệu này cung cấp **dữ kiện kỹ thuật chính xác từ mã nguồn & kết quả kiểm chứng** để bạn tự diễn đạt, **KHÔNG viết hộ lời văn cá nhân của bạn**.

---

## Câu hỏi 1 — Bài toán Lịch sử giá & Dịch vụ ngừng bán

### Các từ khóa & dữ kiện thật trong dự án bạn cần nhắc tới:
- **Bảng lưu danh mục hiện tại:** `public.services` với hai cột `current_price` (`BIGINT`) và `current_duration_minutes` (`INTEGER`), cùng các cột Soft Delete `is_active`, `discontinued_at`, `deleted_at`.
- **Bảng & cột lưu giá/thời lượng lịch sử:** Bảng `public.appointment_items` với cột **`unit_price_snapshot`** (`BIGINT`), **`duration_minutes_snapshot`** (`INTEGER`) và `service_name_snapshot` (`TEXT`), cộng với bảng tổng trên `public.appointments` (`total_amount`, `total_duration_minutes`, `end_time`). Ngoài ra còn có bảng `public.service_price_history` ghi log các lần thay đổi giá danh mục.
- **Cách bảo toàn khi đặt lịch:** Hàm RPC `public.create_public_booking` đọc trực tiếp `current_price` và `current_duration_minutes` từ bảng `services` tại thời điểm đặt và ghi đóng băng vào `appointment_items`. Trigger `trg_appointment_items_protect_snapshot` chặn mọi hành vi `UPDATE` các cột snapshot hoặc `DELETE` dòng item. Khóa ngoại `appointment_items.service_id -> services(id) ON DELETE RESTRICT` cấm xóa vật lý dịch vụ đã phát sinh lịch hẹn.
- **Chuyện gì xảy ra nếu viết SQL JOIN sai vào `services.current_price`?**
  - *SQL sai (tuyệt đối tránh):* `SELECT SUM(s.current_price) FROM appointments a JOIN appointment_items ai ON ... JOIN services s ON ...` → Nếu tháng trước khách mua giá `450.000₫` và tháng này `services.current_price` tăng lên `600.000₫`, báo cáo tháng trước bị **đội khống lên `600.000₫`** (sai lệch `+150.000₫` mỗi ca), không còn khớp với sổ cái tiền `payment_transactions`!
  - *SQL đúng:* Dùng `SUM(ai.unit_price_snapshot)` hoặc `a.total_amount` (như cách RPC `rpc_top_practitioners` đang làm).
- **Số liệu kết quả kiểm thử thực tế:** *(Điền sau khi chạy `pytest` Test 2 — ghi rõ kết quả 450.000đ -> 600.000đ, 60p -> 90p từ `docs/pytest_results.txt`)*.

---

## Câu hỏi 2 — Bài toán Đua tranh Đặt trùng giờ (Concurrency 2ms)

### Các từ khóa & dữ kiện thật trong dự án bạn cần nhắc tới:
- **Tại sao `UNIQUE (practitioner_id, start_time)` không đủ?**
  - Ràng buộc `UNIQUE` chỉ so sánh **bằng nhau tuyệt đối** của đúng 1 mốc `start_time`. Nếu lịch A đặt `14:00–15:00` (`start_time = 14:00`) và lịch B đặt `14:30–15:30` (`start_time = 14:30`), hai giá trị `14:00` và `14:30` **khác nhau**, nên `UNIQUE` vẫn cho cả 2 chèn vào DB dù chúng đè lên nhau 30 phút!
- **Tại sao `SELECT` kiểm tra trống lịch ở code Python/JS không chặn được?**
  - Gặp lỗi **TOCTOU (Time-of-Check to Time-of-Use) / Race Condition**: Hai request T1 và T2 chạy cách nhau 1–2ms cùng chạy `SELECT` thấy khung `14:00–15:00` đang trống **trước khi** bên nào kịp `INSERT`, nên cả hai cùng vượt qua bước kiểm tra và cùng `INSERT` thành công gây trùng lịch!
- **Cơ chế PostgreSQL thực tế trong dự án:**
  - Extension **`btree_gist`** + kiểu khoảng **`tstzrange(start_time, end_time, '[)')`** + Exclusion Constraint tên **`excl_appointments_no_overlap`** trên bảng `public.appointments`:
    ```sql
    EXCLUDE USING gist (
        practitioner_id WITH =,
        tstzrange(start_time, end_time, '[)') WITH &&
    ) WHERE (status <> 'cancelled')
    ```
  - Giải thích ký hiệu **`'[)'`**: Khoảng **nửa mở** (bao gồm `start_time`, không bao gồm `end_time`). Nhờ vậy `[14:00, 15:00)` và `[15:00, 16:00)` **không giao nhau** (hai ca nối tiếp được phép), còn `[14:00, 15:00)` và `[14:30, 15:30)` giao nhau trên đoạn `[14:30, 15:00)` nên bị chặn ngay bằng mã lỗi **SQLSTATE `23P01`** (`ExclusionViolation`). Điều kiện `WHERE (status <> 'cancelled')` giúp lịch hủy tự động rút khỏi GiST index, giải phóng khung giờ.
- **Số liệu kết quả kiểm thử thực tế:** *(Điền từ `docs/pytest_results.txt` Test 1: 5 luồng đồng thời -> đúng 1 thành công, 4 thất bại với `23P01` / `excl_appointments_no_overlap`, hủy lịch và đặt lại thành công).*

---

## Câu hỏi 3 — Bài toán Sổ cái Tiền & Phân quyền RLS Đa Chi Nhánh

### Các từ khóa & dữ kiện thật trong dự án bạn cần nhắc tới:
- **Vì sao dùng Append-only Ledger (`public.payment_transactions`) thay vì sửa đè `paid_amount`?**
  - Một cột `paid_amount` chỉ lưu tổng cuối, làm mất toàn bộ lịch sử: không biết khách cọc bao nhiêu vào ngày nào, trả nốt ngày nào hay được hoàn cọc ngày nào; không tính được báo cáo dòng tiền **Thực thu ròng theo ngày Việt Nam**; và nếu bị sửa nhầm thì không thể truy vết đối soát.
  - Sổ cái `payment_transactions` tách từng giao dịch (`deposit`, `final_payment`, `refund`), kết hợp `SELECT ... FROM appointments FOR UPDATE` trong `trg_validate_payment_transaction` để chống hoàn tiền vượt mức khi 2 request chạy song song.
- **Trigger & quyền chặn sửa/xóa:**
  - Trigger **`trg_payment_transactions_no_row_mutation`** (`BEFORE UPDATE OR DELETE`) và **`trg_payment_transactions_no_truncate`** (`BEFORE TRUNCATE`) gọi hàm `public.trg_prevent_ledger_mutation()` ném lỗi `42501`.
  - Tương tự trên bảng nhật ký trạng thái **`public.status_history`** với trigger **`trg_status_history_no_row_mutation`** và **`trg_status_history_no_truncate`**, kết hợp `REVOKE UPDATE, DELETE, TRUNCATE`.
- **Cách RLS xác định `branch_id` của `branch_manager` và chống vượt quyền:**
  - Nguồn sự thật nằm trong bảng **`public.staff_profiles`** (`id UUID` nối `auth.users(id)`, `role`, `branch_id`), tuyệt đối **không đọc `user_metadata`** vì người dùng có thể tự sửa metadata.
  - RLS policy (ví dụ `appointments_staff_select`, `appointments_staff_update` trên `public.appointments`; `pt_staff_select` trên `public.payment_transactions`) kiểm tra thông qua các hàm trong schema `private` (không expose ra Data API): **`private.is_hq_admin()`** và **`private.current_staff_branch_id()`** dùng `(SELECT auth.uid())`.
  - Policy `UPDATE` có cả **`USING`** lẫn **`WITH CHECK`** để `branch_manager` Q1 không đọc/sửa được dòng của Hà Nội/Đà Nẵng và cũng không đổi được `branch_id` của lịch hẹn sang chi nhánh khác. Trigger `trg_staff_profiles_protect_escalation` chặn tự nâng `role` thành `hq_admin`. Các RPC báo cáo dùng `SECURITY INVOKER` + kiểm tra vai trò ở đầu hàm.
- **Số liệu kết quả kiểm thử thực tế:** *(Điền từ `docs/pytest_results.txt` Test 3 & Test 4).*

---

## Câu hỏi 4 — Phân tích Hiệu năng `EXPLAIN (ANALYZE, BUFFERS)` trên 10.000 dòng

### Các từ khóa & dữ kiện thật trong dự án bạn cần nhắc tới:
- **Truy vấn đã đo:** Báo cáo doanh thu chi nhánh (`rpc_net_revenue` trên `public.payment_transactions` lọc `branch_id` và khoảng nửa mở `[2026-07-01, 2026-10-01)` theo `Asia/Ho_Chi_Minh`) và 2 báo cáo còn lại (`rpc_top_practitioners`, `rpc_repeat_customer_rate`).
- **Index tối ưu đã dùng:** Covering Index **`idx_pt_branch_transacted_inc (branch_id, transacted_at) INCLUDE (transaction_type, amount)`** và Partial Covering Index **`idx_appointments_completed_branch_start_inc (branch_id, start_time) INCLUDE (...) WHERE status = 'completed'`**.
- **Ghi chú lý do giữ Index:** Vì điều kiện ngày dùng nửa mở `transacted_at >= ... AND transacted_at < ...` (không bọc hàm lên cột `transacted_at`), PostgreSQL tận dụng được B-tree Index.
- **Số liệu thực tế cần dán & so sánh:** *(Sau khi chạy `scripts/benchmark_queries.py`, dán nguyên văn `docs/explain_before.txt` và `docs/explain_after.txt`, chỉ rõ Scan Type trước/sau, Shared Buffers Hit/Read trước/sau, Planning Time, Execution Time (ms) và mức cải thiện so với ngưỡng `< 25ms`).*

---

## Gợi ý cấu trúc đoạn tự viết cho Founder
Khi điền câu trả lời vào `DB_ARCHITECTURE.md`, bạn có thể viết theo công thức 4 bước ngắn gọn cho mỗi câu:
1. **Bối cảnh vấn đề:** Nếu làm cách ngây thơ thì sai ở đâu?
2. **Giải pháp trong AuraClinic:** Dùng đúng tên bảng, tên cột, tên constraint/trigger/policy/index thật của dự án.
3. **Bằng chứng kiểm thử:** Nêu con số thật từ `pytest` / `EXPLAIN ANALYZE`.
4. **Kết luận ý nghĩa:** Đem lại giá trị gì cho dữ liệu sạch, an toàn và tốc độ.

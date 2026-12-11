# ARCHITECTURE DECISIONS LOG — AURACLINIC PHASE 4A

## ADR-001: Chuẩn hóa 10 bảng (3NF) kèm `service_price_history`
- **Vấn đề:** Đề gợi ý 6–8+ bảng chuẩn hóa, trong đó phải giải quyết đồng thời lịch sử giá dịch vụ trên từng lịch hẹn và theo dõi điều chỉnh giá danh mục.
- **Quyết định:** Thiết kế **10 bảng**: `branches`, `practitioners`, `customers`, `services`, `service_price_history`, `staff_profiles`, `appointments`, `appointment_items`, `payment_transactions`, `status_history`.
- **Lý do & Trade-offs:**
  - Gộp lịch làm việc cơ bản (`work_start_time`, `work_end_time`, `working_days`) vào `practitioners` thay vì tách thêm `practitioner_schedules` vì mỗi chuyên viên chỉ có 1 khung giờ chuẩn; giảm 1 phép JOIN khi đặt lịch và vẫn đạt 3NF (các thuộc tính phụ thuộc hoàn toàn vào `practitioners.id`). Nếu Phase sau cần lịch nghỉ đột xuất theo từng ngày, có thể bổ sung `practitioner_time_offs` mà không phá schema hiện tại.
  - Bổ sung `service_price_history` kết hợp trigger audit trên `services` giúp lưu lại đầy đủ lịch sử tăng/giảm giá danh mục bên cạnh snapshot bất biến trên `appointment_items`.

## ADR-002: Khóa chính `BIGINT GENERATED ALWAYS AS IDENTITY` vs `UUIDv4`
- **Quyết định:** Dùng `BIGINT GENERATED ALWAYS AS IDENTITY` cho 9 bảng dữ liệu nghiệp vụ và `UUID` cho `staff_profiles.id` (khớp 1-1 với `auth.users.id`).
- **Lý do:** `BIGINT` chiếm 8 bytes (nhỏ hơn 16 bytes của UUID), tăng tuần tự nên không gây phân mảnh B-tree Index khi seed 10.000+ dòng, và tương thích tốc độ cao với `btree_gist`. Mã hiển thị cho khách dùng cột `booking_code TEXT UNIQUE` (`AC-YYYYMMDD-XXXXXX`) để không lộ ID nội bộ ra URL/UI ở Phase 4B.

## ADR-003: Kiểu tiền VNĐ `BIGINT` (Cấm tuyệt đối `FLOAT` / `REAL`)
- **Quyết định:** Mọi cột tiền tệ (`current_price`, `unit_price_snapshot`, `total_amount`, `amount`, ...) dùng `BIGINT` (số nguyên đồng VNĐ).
- **Lý do:** Tiền VNĐ không có phần thập phân xu/cent; `BIGINT` tính toán chính xác 100%, không sai số dấu phẩy động IEEE-754 như `FLOAT`/`REAL`, và tốc độ cộng trừ trong PostgreSQL nhanh hơn `NUMERIC`.

## ADR-004: Chống trùng lịch tại tầng PostgreSQL bằng `btree_gist` + `tstzrange` `[)`
- **Quyết định:** `EXCLUDE USING gist (practitioner_id WITH =, tstzrange(start_time, end_time, '[)') WITH &&) WHERE (status <> 'cancelled')`.
- **Lý do:** `UNIQUE(practitioner_id, start_time)` không chặn được hai lịch giao nhau khác giờ bắt đầu (`14:00–15:00` và `14:30–15:30`); kiểm tra bằng `SELECT` ở tầng app có lỗ hổng TOCTOU race condition. Khoảng nửa mở `[)` cho phép các ca nối tiếp (`14:00–15:00` và `15:00–16:00`) không xung đột, và điều kiện `WHERE (status <> 'cancelled')` giải phóng slot ngay khi hủy lịch.

## ADR-005: Composite Foreign Key bảo vệ ràng buộc chuyên viên – chi nhánh & giao dịch – chi nhánh
- **Quyết định:**
  - `practitioners` có `UNIQUE (id, branch_id)`, và `appointments` tham chiếu `FOREIGN KEY (practitioner_id, branch_id) REFERENCES practitioners(id, branch_id)`.
  - `appointments` có `UNIQUE (id, branch_id)`, và `payment_transactions` + `status_history` tham chiếu `FOREIGN KEY (appointment_id, branch_id) REFERENCES appointments(id, branch_id)`.
- **Lý do:** Cưỡng chế tuyệt đối ở tầng khóa ngoại (không chỉ ở code Python) rằng chuyên viên thuộc đúng chi nhánh lịch hẹn, đồng thời giúp `payment_transactions` có sẵn `branch_id` nhất quán để RLS và `rpc_net_revenue` truy vấn trực tiếp qua Index không cần JOIN.

## ADR-006: Bảo mật RLS không tin `user_metadata` & `private` schema helpers
- **Quyết định:** Phân quyền đọc từ `staff_profiles` gắn với `auth.uid()` thông qua 3 hàm `SECURITY DEFINER` đặt trong schema `private` (không expose qua Data API), sử dụng `(SELECT auth.uid())`, `SET search_path = ''`, kết hợp `REVOKE` và Trigger chặn sửa `role`/`branch_id`.
- **Lý do:** `user_metadata` của Supabase có thể bị chính người dùng sửa đổi qua Auth SDK; đồng thời truy vấn trực tiếp `staff_profiles` bên trong RLS của chính nó gây đệ quy vô hạn (infinite recursion). Schema `private` tách khỏi `public` loại bỏ cả hai rủi ro.

## ADR-007: Các giả định nghiệp vụ (Business Assumptions)
1. **State Machine chuyển trạng thái:** Cho phép `booked -> deposit_paid -> completed` VÀ cho phép `booked -> completed` trực tiếp nếu khách thanh toán đủ 100% tại quầy (`net_paid = total_amount`), vì thực tế khách đặt lịch online không cọc trước đến khám trả đủ một lần rất phổ biến. Từ `completed` hoặc `cancelled` không được chuyển ngược.
2. **Repeat Customer Rate (KPI 3):** Tính theo phạm vi thời gian `[p_from_date, p_to_date]` (múi giờ `Asia/Ho_Chi_Minh`) và phạm vi chi nhánh lọc:
   - Mẫu số (`total_customers`): Số khách hàng duy nhất (`COUNT(DISTINCT customer_id)`) có từ 1 lịch hẹn `completed` trở lên trong phạm vi lọc.
   - Tử số (`repeat_customers`): Số khách trong tập trên có từ 2 lịch hẹn `completed` trở lên trong cùng phạm vi lọc.
   - Khách dùng nhiều chi nhánh được gộp chung theo `customer_id` khi xem toàn chuỗi (`p_branch_id IS NULL`), và tính riêng theo chi nhánh khi lọc từng chi nhánh. Mẫu số `= 0` trả về `0.00%`.
3. **Truy cập trái chi nhánh qua RPC:** Nếu `branch_manager` cố ý truyền `p_branch_id` khác chi nhánh của mình vào các RPC báo cáo, PostgreSQL chủ động ném lỗi `42501` (`insufficient_privilege`), còn nếu truyền `NULL` thì tự động khóa về chi nhánh của người đó.
4. **Phạm vi bất biến Ledger:** Trigger và `REVOKE` ngăn mọi vai trò ứng dụng (`anon`, `authenticated`, `service_role` khi thực thi DML thông thường) không thể `UPDATE`/`DELETE`/`TRUNCATE` bảng `payment_transactions` và `status_history`. Về mặt nguyên lý hệ quản trị CSDL, database owner / superuser có quyền `ALTER TABLE ... DISABLE TRIGGER` vẫn có thể can thiệp ở cấp quản trị hạ tầng (đúng bản chất PostgreSQL, không tuyên bố bất khả xâm phạm trước chủ sở hữu server).

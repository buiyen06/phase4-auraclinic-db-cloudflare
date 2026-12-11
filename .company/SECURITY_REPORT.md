# SECURITY REPORT — PHASE 4A (CYBERSECURITY)

**Trạng thái:** `VERIFIED ON LIVE SUPABASE (PASS)`

## 1. Kết quả kiểm định Supabase Advisors (`npx supabase db advisors --remote`)
- **ZERO** cảnh báo `auth_rls_initplan` (toàn bộ policy bọc `(SELECT private.*)` và `(SELECT auth.uid())`).
- **ZERO** cảnh báo `multiple_permissive_policies`.
- **ZERO** cảnh báo `extension_in_public` (`btree_gist` đặt tại schema `extensions`).
- **ZERO** cảnh báo `function_search_path_mutable` (mọi hàm cố định `SET search_path = ''`).
- 2 cảnh báo `WARN` có chủ đích nghiệp vụ: `create_public_booking` và `get_practitioner_busy_slots` là `SECURITY DEFINER` cho `anon`/`authenticated` để khách vãng lai đặt lịch & xem giờ bận mà không mở quyền đọc PII trên `appointments`/`customers`. (Đã khóa chống ghi đè PII khách cũ & bỏ `customer_id` khỏi kết quả trả về.)
- 1 cảnh báo hạ tầng Auth: `auth_leaked_password_protection` (cấu hình tại Auth Dashboard).

## 2. Kết quả kiểm thử xâm nhập & phân quyền (`test_04_multi_branch_rls_real_jwt`)
- `anon` bị chặn đọc `appointments`, `customers`, `payment_transactions`, `status_history`, `staff_profiles`.
- `branch_manager` Quận 1 dùng JWT thật chỉ đọc được Quận 1, truy vấn Cầu Giấy/Hải Châu trả `0` dòng, `UPDATE` Hà Nội không làm thay đổi DB, bị chặn tự nâng `role`/`branch_id`, bị chặn đổi `customer_id`/`total_amount`, bị chặn `INSERT` trực tiếp `appointments` và bị chặn gọi RPC với chi nhánh khác (`42501`).
- `hq_admin` dùng JWT thật đọc được dữ liệu cả 3 chi nhánh nhưng vẫn bị Trigger chặn sửa/xóa sổ cái tiền và nhật ký trạng thái.

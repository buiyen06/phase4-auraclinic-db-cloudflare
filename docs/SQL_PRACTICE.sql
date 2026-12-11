-- ============================================================================
-- AURACLINIC PHASE 4A — 45 BÀI TẬP SQL THỰC HÀNH (CẤP ĐỘ 1 ĐẾN CẤP ĐỘ 5)
-- File: docs/SQL_PRACTICE.sql
-- Sử dụng chính các bảng & cột thật của AuraClinic Database.
-- Lưu ý an toàn: Các bài UPDATE/DELETE ở Cấp độ 2 đều bọc trong BEGIN; ... ROLLBACK;
-- để không làm hỏng dữ liệu thật trên Supabase. Tuyệt đối KHÔNG dạy xóa Payment Ledger.
-- ============================================================================

-- ============================================================================
-- CẤP ĐỘ 1 — SQL CƠ BẢN (SELECT, WHERE, AND/OR/NOT, ORDER BY, LIMIT, DISTINCT,
--                       BETWEEN, IN, LIKE, IS NULL) — Bài 1 đến Bài 12
-- ============================================================================

-- Bài 1: Liệt kê toàn bộ chi nhánh đang hoạt động (SELECT, FROM, WHERE)
SELECT id, code, name, address, open_time, close_time
FROM public.branches
WHERE is_active = TRUE;

-- Bài 2: Liệt kê các dịch vụ đang kinh doanh, sắp xếp giá giảm dần (ORDER BY, LIMIT)
SELECT id, code, name, current_price, current_duration_minutes
FROM public.services
WHERE is_active = TRUE
ORDER BY current_price DESC
LIMIT 10;

-- Bài 3: Tìm dịch vụ có giá từ 300.000 đến 600.000 VNĐ và thời lượng >= 60 phút (BETWEEN, AND)
SELECT code, name, current_price, current_duration_minutes
FROM public.services
WHERE current_price BETWEEN 300000 AND 600000
  AND current_duration_minutes >= 60
  AND is_active = TRUE;

-- Bài 4: Liệt kê dịch vụ có thời lượng thuộc nhóm 30 hoặc 90 phút (IN)
SELECT code, name, current_duration_minutes, current_price
FROM public.services
WHERE current_duration_minutes IN (30, 90);

-- Bài 5: Tìm các dịch vụ trị liệu có từ "cổ" hoặc "cột sống" (ILIKE, OR)
SELECT code, name, current_price
FROM public.services
WHERE name ILIKE '%cổ%'
   OR name ILIKE '%cột sống%';

-- Bài 6: Tìm các dịch vụ đã ngừng kinh doanh (IS NOT NULL, NOT)
SELECT id, code, name, discontinued_at
FROM public.services
WHERE NOT is_active
  AND discontinued_at IS NOT NULL;

-- Bài 7: Liệt kê các thời lượng dịch vụ khác nhau đang có trong danh mục (DISTINCT)
SELECT DISTINCT current_duration_minutes
FROM public.services
ORDER BY current_duration_minutes ASC;

-- Bài 8: Tìm khách hàng chưa cung cấp email (IS NULL)
SELECT id, phone_normalized, full_name
FROM public.customers
WHERE email IS NULL
LIMIT 20;

-- Bài 9: Liệt kê 10 lịch hẹn gần nhất chưa bị hủy của chi nhánh Quận 1 (Q1_HCM)
SELECT id, booking_code, practitioner_id, start_time, total_amount, status
FROM public.appointments
WHERE branch_id = (SELECT id FROM public.branches WHERE code = 'Q1_HCM')
  AND status <> 'cancelled'
ORDER BY start_time DESC
LIMIT 10;

-- Bài 10: Tìm các giao dịch hoàn tiền từ 100.000 VNĐ trở lên
SELECT id, appointment_id, branch_id, amount, transacted_at
FROM public.payment_transactions
WHERE transaction_type = 'refund'
  AND amount >= 100000
ORDER BY transacted_at DESC
LIMIT 20;

-- Bài 11: Liệt kê danh sách chuyên viên đã nghỉ việc (is_active = FALSE)
SELECT id, branch_id, full_name, specialty
FROM public.practitioners
WHERE is_active = FALSE;

-- Bài 12: Tìm các lịch hẹn có tổng giá trị >= 1.000.000 VNĐ và đang ở trạng thái booked hoặc deposit_paid
SELECT booking_code, branch_id, total_amount, status, start_time
FROM public.appointments
WHERE total_amount >= 1000000
  AND status IN ('booked', 'deposit_paid')
ORDER BY total_amount DESC
LIMIT 15;

-- ============================================================================
-- CẤP ĐỘ 2 — THAO TÁC DỮ LIỆU & TRANSACTION AN TOÀN (Bài 13 đến Bài 18)
-- Mọi ví dụ thay đổi dữ liệu đều dùng BEGIN ... ROLLBACK để thử nghiệm an toàn!
-- ============================================================================

-- Bài 13: Thử INSERT một khách hàng mới có SĐT dạng +84 để kiểm tra Trigger chuẩn hóa -> ROLLBACK
BEGIN;
INSERT INTO public.customers (phone_normalized, full_name, email)
VALUES ('+84 912 345 678', 'Nguyễn Văn Thử Nghiệm', 'thu.nghiem@example.invalid')
RETURNING id, phone_normalized, full_name;
ROLLBACK;

-- Bài 14: Thử INSERT dịch vụ mới và quan sát service_price_history tự ghi -> ROLLBACK
BEGIN;
WITH new_svc AS (
    INSERT INTO public.services (code, name, current_price, current_duration_minutes)
    VALUES ('SVC-TEST-99', 'Dịch vụ thử nghiệm SQL', 450000, 60)
    RETURNING id, code, current_price
)
SELECT ns.*, sph.new_price, sph.reason
FROM new_svc ns
JOIN public.service_price_history sph ON sph.service_id = ns.id;
ROLLBACK;

-- Bài 15: Thử UPDATE giá dịch vụ và kiểm tra lịch sử giá cũ trên appointment_items không bị đổi -> ROLLBACK
BEGIN;
UPDATE public.services
SET current_price = current_price + 100000
WHERE code = 'SVC-02';

SELECT a.booking_code, ai.unit_price_snapshot, s.current_price AS new_catalog_price
FROM public.appointments a
JOIN public.appointment_items ai ON ai.appointment_id = a.id
JOIN public.services s ON s.id = ai.service_id
WHERE s.code = 'SVC-02'
LIMIT 5;
ROLLBACK;

-- Bài 16: Minh họa cơ chế Soft Delete dịch vụ thay vì DELETE vật lý -> ROLLBACK
BEGIN;
UPDATE public.services
SET is_active = FALSE
WHERE code = 'SVC-04'
RETURNING id, code, is_active, discontinued_at;
ROLLBACK;

-- Bài 17: Minh họa vì sao DELETE dịch vụ đã phát sinh lịch hẹn bị từ chối (gây lỗi 23503 nếu bỏ comment)
-- DELETE FROM public.services WHERE code = 'SVC-01';
-- Kết quả thực tế: ERROR: update or delete on table "services" violates foreign key constraint "appointment_items_service_id_fkey"

-- Bài 18: Minh họa Transaction nguyên tử (SAVEPOINT): nếu bước 2 lỗi, bước 1 được khôi phục an toàn
BEGIN;
INSERT INTO public.customers (phone_normalized, full_name)
VALUES ('0988776655', 'Khách Test Savepoint');
SAVEPOINT sp1;
-- Nếu chạy DELETE trên payment_transactions, Trigger 42501 sẽ chặn; ta quay lại sp1 an toàn
ROLLBACK TO SAVEPOINT sp1;
ROLLBACK;

-- ============================================================================
-- CẤP ĐỘ 3 — PHÂN TÍCH DỮ LIỆU (COUNT, SUM, AVG, MIN, MAX, GROUP BY, HAVING,
--                              COUNT DISTINCT, CASE WHEN) — Bài 19 đến Bài 27
-- ============================================================================

-- Bài 19: Đếm số lịch hẹn và tổng giá trị theo từng trạng thái
SELECT
    status,
    COUNT(*) AS total_appointments,
    SUM(total_amount) AS sum_amount_vnd,
    ROUND(AVG(total_amount), 0) AS avg_amount_vnd,
    MIN(total_amount) AS min_amount_vnd,
    MAX(total_amount) AS max_amount_vnd
FROM public.appointments
GROUP BY status
ORDER BY total_appointments DESC;

-- Bài 20: Đếm số lượng khách hàng duy nhất đã từng đến mỗi chi nhánh (COUNT DISTINCT)
SELECT
    branch_id,
    COUNT(*) AS total_appointments,
    COUNT(DISTINCT customer_id) AS unique_customers
FROM public.appointments
WHERE status <> 'cancelled'
GROUP BY branch_id
ORDER BY branch_id;

-- Bài 21: Tìm những khách hàng đặt từ 2 chi nhánh trở lên (GROUP BY + HAVING)
SELECT
    customer_id,
    COUNT(DISTINCT branch_id) AS branches_visited,
    COUNT(*) AS total_visits
FROM public.appointments
WHERE status = 'completed'
GROUP BY customer_id
HAVING COUNT(DISTINCT branch_id) >= 2
ORDER BY total_visits DESC
LIMIT 20;

-- Bài 22: Tính Thực thu ròng theo từng chi nhánh bằng CASE WHEN trên Sổ cái tiền
SELECT
    branch_id,
    SUM(CASE WHEN transaction_type = 'deposit' THEN amount ELSE 0 END) AS total_deposit,
    SUM(CASE WHEN transaction_type = 'final_payment' THEN amount ELSE 0 END) AS total_final_payment,
    SUM(CASE WHEN transaction_type = 'refund' THEN amount ELSE 0 END) AS total_refund,
    SUM(
        CASE
            WHEN transaction_type IN ('deposit', 'final_payment') THEN amount
            WHEN transaction_type = 'refund' THEN -amount
            ELSE 0
        END
    ) AS net_revenue
FROM public.payment_transactions
GROUP BY branch_id
ORDER BY branch_id;

-- Bài 23: Tương tự Bài 22 nhưng sử dụng cú pháp PostgreSQL FILTER (gọn và chuẩn PG)
SELECT
    branch_id,
    COALESCE(SUM(amount) FILTER (WHERE transaction_type IN ('deposit', 'final_payment')), 0) AS total_collected,
    COALESCE(SUM(amount) FILTER (WHERE transaction_type = 'refund'), 0) AS total_refund,
    COALESCE(SUM(amount) FILTER (WHERE transaction_type IN ('deposit', 'final_payment')), 0)
        - COALESCE(SUM(amount) FILTER (WHERE transaction_type = 'refund'), 0) AS net_revenue
FROM public.payment_transactions
GROUP BY branch_id
ORDER BY branch_id;

-- Bài 24: Thống kê doanh thu thực thu theo từng tháng giờ Việt Nam (Asia/Ho_Chi_Minh)
SELECT
    to_char(transacted_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'YYYY-MM') AS vn_month,
    COUNT(*) AS tx_count,
    SUM(CASE WHEN transaction_type IN ('deposit', 'final_payment') THEN amount ELSE -amount END) AS net_revenue
FROM public.payment_transactions
GROUP BY 1
ORDER BY 1;

-- Bài 25: Phân tích phương thức thanh toán phổ biến nhất
SELECT
    payment_method,
    COUNT(*) AS tx_count,
    SUM(amount) AS total_amount
FROM public.payment_transactions
WHERE transaction_type IN ('deposit', 'final_payment')
GROUP BY payment_method
ORDER BY total_amount DESC;

-- Bài 26: Tìm các dịch vụ tạo ra tổng doanh thu snapshot cao nhất (nhưng chỉ lấy dịch vụ > 500 lượt)
SELECT
    service_id,
    MAX(service_name_snapshot) AS service_name,
    COUNT(*) AS times_booked,
    SUM(unit_price_snapshot) AS total_snapshot_revenue
FROM public.appointment_items
GROUP BY service_id
HAVING COUNT(*) > 500
ORDER BY total_snapshot_revenue DESC;

-- Bài 27: Phân nhóm khách hàng theo số lần hoàn thành (1 lần vs 2-4 lần vs >=5 lần)
SELECT
    visit_tier,
    COUNT(*) AS customer_count
FROM (
    SELECT
        customer_id,
        CASE
            WHEN COUNT(*) = 1 THEN '1_lan'
            WHEN COUNT(*) BETWEEN 2 AND 4 THEN '2_den_4_lan'
            ELSE 'tu_5_lan_tro_len'
        END AS visit_tier
    FROM public.appointments
    WHERE status = 'completed'
    GROUP BY customer_id
) t
GROUP BY visit_tier
ORDER BY customer_count DESC;

-- ============================================================================
-- CẤP ĐỘ 4 — KẾT HỢP BẢNG (INNER JOIN, LEFT JOIN, MULTI-JOIN, TRÁNH NHÂN ĐÔI)
-- Bài 28 đến Bài 35
-- ============================================================================

-- Bài 28: Kết hợp appointments với branches, practitioners và customers (INNER JOIN)
SELECT
    a.booking_code,
    b.name AS branch_name,
    p.full_name AS practitioner_name,
    c.full_name AS customer_name,
    a.start_time AT TIME ZONE 'Asia/Ho_Chi_Minh' AS start_vn,
    a.total_amount,
    a.status
FROM public.appointments a
JOIN public.branches b ON b.id = a.branch_id
JOIN public.practitioners p ON p.id = a.practitioner_id
JOIN public.customers c ON c.id = a.customer_id
ORDER BY a.id DESC
LIMIT 15;

-- Bài 29: Liệt kê tất cả chuyên viên (kể cả đã nghỉ hoặc chưa có lịch ở kỳ lọc) bằng LEFT JOIN
SELECT
    p.id,
    p.full_name,
    p.is_active,
    b.name AS branch_name,
    COUNT(a.id) AS dec_completed_count
FROM public.practitioners p
JOIN public.branches b ON b.id = p.branch_id
LEFT JOIN public.appointments a
    ON a.practitioner_id = p.id
   AND a.status = 'completed'
   AND a.start_time >= ('2026-12-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')
   AND a.start_time <  ('2027-01-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')
GROUP BY p.id, p.full_name, p.is_active, b.name
ORDER BY dec_completed_count DESC;

-- Bài 30: Xem chi tiết từng dịch vụ của 1 lịch hẹn nhiều dịch vụ (Quan hệ N-N)
SELECT
    a.booking_code,
    ai.sequence_order,
    ai.service_name_snapshot,
    ai.duration_minutes_snapshot,
    ai.unit_price_snapshot
FROM public.appointments a
JOIN public.appointment_items ai ON ai.appointment_id = a.id
WHERE a.id IN (
    SELECT appointment_id
    FROM public.appointment_items
    GROUP BY appointment_id
    HAVING COUNT(*) >= 2
    LIMIT 5
)
ORDER BY a.id, ai.sequence_order;

-- Bài 31: MINH HỌA LỖI KINH ĐIỂN — Nhân đôi số tiền do JOIN payment_transactions với appointment_items!
-- CÂU SQL SAI (KHÔNG BAO GIỜ DÙNG TRONG BÁO CÁO):
-- Nếu 1 lịch hẹn có 3 dịch vụ (3 dòng appointment_items) và 1 giao dịch 500.000đ,
-- JOIN thẳng hai bảng sẽ nhân 500.000đ lên thành 1.500.000đ!
SELECT
    COUNT(*) AS inflated_row_count,
    SUM(pt.amount) AS wrong_inflated_sum
FROM public.payment_transactions pt
JOIN public.appointment_items ai ON ai.appointment_id = pt.appointment_id
WHERE pt.branch_id = (SELECT id FROM public.branches WHERE code = 'Q1_HCM')
  AND pt.transaction_type IN ('deposit', 'final_payment');

-- Bài 32: CÂU SQL ĐÚNG đối chiếu với Bài 31 — Tính tiền trên bảng gốc payment_transactions không JOIN items
SELECT
    COUNT(*) AS exact_tx_count,
    SUM(pt.amount) AS exact_collected_sum
FROM public.payment_transactions pt
WHERE pt.branch_id = (SELECT id FROM public.branches WHERE code = 'Q1_HCM')
  AND pt.transaction_type IN ('deposit', 'final_payment');

-- Bài 33: Tính tổng chi tiêu tích lũy (LTV) xuyên chi nhánh của Top 10 khách hàng
SELECT
    c.id AS customer_id,
    c.phone_normalized,
    c.full_name,
    COUNT(DISTINCT a.branch_id) AS distinct_branches,
    COUNT(*) AS completed_visits,
    SUM(a.total_amount) AS lifetime_value_vnd
FROM public.customers c
JOIN public.appointments a ON a.customer_id = c.id
WHERE a.status = 'completed'
GROUP BY c.id, c.phone_normalized, c.full_name
ORDER BY lifetime_value_vnd DESC
LIMIT 10;

-- Bài 34: So sánh giá snapshot lịch sử với giá hiện tại của các dịch vụ đã tăng giá
SELECT
    s.code,
    s.name,
    ai.unit_price_snapshot AS old_snapshot_price,
    s.current_price AS new_catalog_price,
    (s.current_price - ai.unit_price_snapshot) AS price_diff,
    COUNT(*) AS affected_items
FROM public.appointment_items ai
JOIN public.services s ON s.id = ai.service_id
WHERE ai.unit_price_snapshot <> s.current_price
GROUP BY s.code, s.name, ai.unit_price_snapshot, s.current_price
ORDER BY s.code;

-- Bài 35: Đối chiếu chuỗi lịch sử chuyển trạng thái của các lịch hẹn đã hủy sau khi đặt cọc
SELECT
    a.booking_code,
    sh.old_status,
    sh.new_status,
    sh.reason,
    sh.changed_at AT TIME ZONE 'Asia/Ho_Chi_Minh' AS changed_vn
FROM public.appointments a
JOIN public.status_history sh ON sh.appointment_id = a.id
WHERE a.status = 'cancelled'
  AND EXISTS (
      SELECT 1 FROM public.payment_transactions pt
      WHERE pt.appointment_id = a.id AND pt.transaction_type = 'refund'
  )
ORDER BY a.id, sh.id
LIMIT 30;

-- ============================================================================
-- CẤP ĐỘ 5 — SQL NÂNG CAO (SUBQUERY, CTE, WINDOW FUNCTIONS, INDEX, EXPLAIN, RPC)
-- Bài 36 đến Bài 45
-- ============================================================================

-- Bài 36: Sử dụng CTE tách bước tổng hợp lịch hẹn và bước tính tỷ lệ khách quay lại
WITH customer_stats AS (
    SELECT
        customer_id,
        COUNT(*) AS completed_count
    FROM public.appointments
    WHERE status = 'completed'
    GROUP BY customer_id
)
SELECT
    COUNT(*) AS total_customers,
    COUNT(*) FILTER (WHERE completed_count >= 2) AS repeat_customers,
    ROUND(
        (COUNT(*) FILTER (WHERE completed_count >= 2))::NUMERIC * 100.0 / NULLIF(COUNT(*), 0),
        2
    ) AS repeat_rate_percent
FROM customer_stats;

-- Bài 37: Xếp hạng chuyên viên trong từng chi nhánh bằng Window Functions (ROW_NUMBER, RANK, DENSE_RANK)
WITH prac_rev AS (
    SELECT
        b.name AS branch_name,
        p.id AS practitioner_id,
        p.full_name,
        COUNT(*) AS completed_count,
        SUM(a.total_amount) AS completed_revenue
    FROM public.appointments a
    JOIN public.practitioners p ON p.id = a.practitioner_id
    JOIN public.branches b ON b.id = a.branch_id
    WHERE a.status = 'completed'
    GROUP BY b.name, p.id, p.full_name
)
SELECT
    branch_name,
    full_name,
    completed_count,
    completed_revenue,
    ROW_NUMBER() OVER (PARTITION BY branch_name ORDER BY completed_revenue DESC) AS row_num,
    RANK() OVER (PARTITION BY branch_name ORDER BY completed_revenue DESC) AS rank_num,
    DENSE_RANK() OVER (PARTITION BY branch_name ORDER BY completed_revenue DESC) AS dense_rank_num
FROM prac_rev
ORDER BY branch_name, dense_rank_num;

-- Bài 38: Tính doanh thu lũy kế (Running Total) theo tháng cho chi nhánh Quận 1 bằng SUM() OVER
WITH monthly_rev AS (
    SELECT
        date_trunc('month', transacted_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::DATE AS month_start,
        SUM(CASE WHEN transaction_type IN ('deposit', 'final_payment') THEN amount ELSE -amount END) AS monthly_net
    FROM public.payment_transactions
    WHERE branch_id = (SELECT id FROM public.branches WHERE code = 'Q1_HCM')
    GROUP BY 1
)
SELECT
    month_start,
    monthly_net,
    SUM(monthly_net) OVER (ORDER BY month_start) AS cumulative_net_revenue
FROM monthly_rev
ORDER BY month_start;

-- Bài 39: Sử dụng LAG() tính khoảng cách thời gian giữa hai lần khám liên tiếp của khách quay lại
WITH visits AS (
    SELECT
        customer_id,
        start_time,
        LAG(start_time) OVER (PARTITION BY customer_id ORDER BY start_time) AS prev_visit_time
    FROM public.appointments
    WHERE status = 'completed'
)
SELECT
    customer_id,
    prev_visit_time AT TIME ZONE 'Asia/Ho_Chi_Minh' AS prev_vn,
    start_time AT TIME ZONE 'Asia/Ho_Chi_Minh' AS curr_vn,
    ROUND(EXTRACT(EPOCH FROM (start_time - prev_visit_time)) / 86400.0, 1) AS days_between_visits
FROM visits
WHERE prev_visit_time IS NOT NULL
LIMIT 20;

-- Bài 40: Kiểm chứng tính chính xác giữa tổng tiền appointments và tổng snapshot từ appointment_items bằng Subquery
SELECT COUNT(*) AS mismatched_appointments
FROM public.appointments a
WHERE a.total_amount <> (
    SELECT COALESCE(SUM(ai.unit_price_snapshot), 0)
    FROM public.appointment_items ai
    WHERE ai.appointment_id = a.id
);

-- Bài 41: Kiểm tra lịch sử thay đổi giá dịch vụ kết hợp Window Function so sánh biên độ tăng giá
SELECT
    s.code,
    s.name,
    sph.old_price,
    sph.new_price,
    (sph.new_price - sph.old_price) AS delta_vnd,
    sph.old_duration_minutes,
    sph.new_duration_minutes,
    sph.changed_at AT TIME ZONE 'Asia/Ho_Chi_Minh' AS changed_vn
FROM public.service_price_history sph
JOIN public.services s ON s.id = sph.service_id
WHERE sph.old_price IS NOT NULL
ORDER BY sph.changed_at DESC;

-- Bài 42: Tìm các giao dịch sát nửa đêm Việt Nam (23:30 - 00:30 giờ VN) để kiểm thử biên múi giờ
SELECT
    id,
    branch_id,
    transaction_type,
    amount,
    transacted_at AT TIME ZONE 'UTC' AS utc_time,
    transacted_at AT TIME ZONE 'Asia/Ho_Chi_Minh' AS vn_time
FROM public.payment_transactions
WHERE (transacted_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::TIME >= TIME '23:30:00'
   OR (transacted_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::TIME <= TIME '00:30:00'
LIMIT 20;

-- Bài 43: Phân tích kế hoạch thực thi (EXPLAIN ANALYZE, BUFFERS) cho truy vấn Thực thu ròng (Q1_HCM)
EXPLAIN (ANALYZE, BUFFERS)
SELECT
    COALESCE(SUM(amount) FILTER (WHERE transaction_type IN ('deposit', 'final_payment')), 0)
    - COALESCE(SUM(amount) FILTER (WHERE transaction_type = 'refund'), 0) AS net_revenue
FROM public.payment_transactions
WHERE branch_id = (SELECT id FROM public.branches WHERE code = 'Q1_HCM')
  AND transacted_at >= ('2026-07-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')
  AND transacted_at <  ('2026-10-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh');

-- Bài 44: Xem danh sách các Index và dung lượng của từng Index trong schema public
SELECT
    relname AS table_name,
    indexrelname AS index_name,
    pg_size_pretty(pg_relation_size(indexrelid)) AS index_size,
    idx_scan AS times_used
FROM pg_stat_user_indexes
WHERE schemaname = 'public'
ORDER BY pg_relation_size(indexrelid) DESC;

-- Bài 45: Kiểm tra hàm chuẩn hóa số điện thoại trực tiếp trong PostgreSQL
SELECT
    raw_input,
    public.normalize_vn_phone(raw_input) AS normalized_10_digits
FROM (VALUES
    ('0912345678'),
    ('0912 345 678'),
    ('+84912345678'),
    ('84912.345.678'),
    ('0912-345-678')
) AS samples(raw_input);

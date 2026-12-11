# LEARNING GUIDE — TÀI LIỆU HỌC TẬP TOÀN DIỆN TỪ DỰ ÁN AURACLINIC (PHASE 4A)

Tài liệu này được biên soạn dành riêng cho sinh viên Khoa học Dữ liệu chưa vững lập trình & Database, giúp bạn hiểu **bản chất kỹ thuật** đằng sau mọi dòng SQL, Python, RLS, Index và KPI của dự án **AuraClinic**.

---

## CHƯƠNG 1: TƯ DUY TỰ THIẾT KẾ DATABASE TỪ BÀI TOÁN THỰC TẾ

### 1.1. Các khái niệm nền tảng (gắn liền với AuraClinic)
- **Database (Cơ sở dữ liệu):** Là "kho lưu trữ có cấu trúc và luật lệ", không chỉ cất dữ liệu mà còn tự bảo vệ tính đúng đắn của dữ liệu (ví dụ: cấm đặt trùng lịch, cấm xóa lịch sử tiền).
- **PostgreSQL:** Hệ quản trị CSDL quan hệ mã nguồn mở mạnh bậc nhất thế giới, nổi tiếng với ACID, `Exclusion Constraint`, `Range Types` (`tstzrange`), `PL/pgSQL`, `Triggers` và `Row Level Security (RLS)`.
- **Supabase:** Nền tảng cung cấp PostgreSQL thật trên đám mây, tích hợp sẵn **Supabase Auth** (đăng nhập JWT), **PostgREST Data API** (tự tạo API đọc bảng/gọi RPC) và **RLS** để bảo vệ từng dòng dữ liệu.
- **Table, Row, Column:**
  - `Table` (Bảng): Ví dụ `public.appointments` (đại diện cho 1 loại thực thể: Lịch hẹn).
  - `Column` (Cột): Thuộc tính của thực thể, ví dụ `start_time`, `end_time`, `total_amount`, `status`.
  - `Row` (Hàng / Bản ghi): Một ca đặt lịch cụ thể, ví dụ lịch `AC-20260715-000042` của chị Nguyễn Thị Lan lúc `14:00–15:00`.
- **Primary Key (Khóa chính — PK):** Cột định danh duy nhất không bao giờ trùng và không được `NULL`. Trong AuraClinic, 9 bảng dữ liệu dùng `id BIGINT GENERATED ALWAYS AS IDENTITY`, riêng `staff_profiles.id` dùng `UUID` để khớp 1–1 với `auth.users.id`.
- **Foreign Key (Khóa ngoại — FK):** Sợi dây ràng buộc tham chiếu sang PK của bảng khác. Ví dụ: `appointments.customer_id` trỏ tới `customers.id` — PostgreSQL từ chối nếu bạn tạo lịch hẹn cho một `customer_id` không tồn tại.
- **Constraint (Ràng buộc):** Luật viết chết trong Database (ví dụ `CHECK (current_price > 0)`, `UNIQUE (phone_normalized)`), khiến mọi ứng dụng (Python, Next.js, Worker) đều không thể chèn dữ liệu rác.

### 1.2. Chuẩn hóa dữ liệu (1NF, 2NF, 3NF) & Vì sao không dùng 1 bảng Excel?
Nếu lưu tất cả vào **1 bảng Excel khổng lồ** `(tên khách, SĐT, chi nhánh, địa chỉ chi nhánh, tên chuyên viên, dịch vụ 1, giá 1, dịch vụ 2, giá 2, tiền cọc, tiền thu nốt)`:
- **Vi phạm 1NF (First Normal Form):** Một ô chứa nhiều dịch vụ hoặc phải đẻ cột `dich_vu_1`, `dich_vu_2`, `dich_vu_3`... Khách chọn 4 dịch vụ là vỡ bảng!
- **Vi phạm 2NF (Second Normal Form):** Thông tin khách hàng (`full_name`, `email`) lặp lại ở cả 10 dòng lịch hẹn; sửa email khách phải đi sửa cả 10 dòng.
- **Vi phạm 3NF (Third Normal Form):** Lưu `branch_name` và `branch_address` ngay trong `appointments` phụ thuộc bắc cầu vào `branch_id`, gây phình dung lượng và sai lệch khi đổi tên/địa chỉ.

**Cách AuraClinic chuẩn hóa 10 bảng (đạt chuẩn 3NF):**
1. **Tách `customers` khỏi `appointments` (Quan hệ 1–N):** 1 khách đặt ở TP.HCM hay Hà Nội vẫn chỉ dùng 1 `customer_id` qua `phone_normalized UNIQUE`.
2. **Tách `appointments` và `appointment_items` (Quan hệ N–N):** Một lịch hẹn có nhiều dịch vụ và một dịch vụ thuộc nhiều lịch hẹn → tách qua `appointment_items`. Tại đây ta lưu **Snapshot** (`unit_price_snapshot`, `duration_minutes_snapshot`) để giá danh mục tăng không làm thay đổi hóa đơn cũ.
3. **Tách `payment_transactions` (Sổ cái bất biến):** Thay vì 1 cột `paid_amount` đè qua đè lại, tách từng lần thu/hoàn tiền thành từng dòng `deposit`, `final_payment`, `refund` giúp đối chiếu dòng tiền theo ngày chính xác tuyệt đối.
4. **Tách `status_history` & `service_price_history`:** Ghi lại mọi biến động theo thời gian phục vụ kiểm toán.

### 1.3. Phân tích đánh đổi từng quyết định kiến trúc cốt lõi

| Khái niệm | Vấn đề nghiệp vụ | Thiết kế đã chọn | Phương án thay thế & Nhược điểm | Hậu quả nếu làm sai |
|---|---|---|---|---|
| **Snapshot** | Tháng 7 tăng giá từ 450k lên 600k (60p -> 90p). | Lưu `unit_price_snapshot`, `duration_minutes_snapshot` trong `appointment_items`. | JOIN thẳng vào `services.current_price`. | Báo cáo doanh thu tháng 1–6 tự nhiên nhảy tăng sai lệch theo giá mới. |
| **Soft Delete** | Ngừng bán dịch vụ nhưng không mất hóa đơn cũ. | Đặt `is_active = FALSE`, ghi `discontinued_at` + `ON DELETE RESTRICT`. | `DELETE FROM services` + `ON DELETE CASCADE`. | Xóa sạch chi tiết lịch hẹn cũ, làm tổng tiền và báo cáo biến mất. |
| **Exclusion Constraint** | 2 khách cùng bấm đặt `14:00–15:00` và `14:30–15:30` cùng 1 mili-giây. | `EXCLUDE USING gist (practitioner_id WITH =, tstzrange(start_time, end_time, '[)') WITH &&) WHERE (status <> 'cancelled')`. | `UNIQUE(practitioner_id, start_time)` hoặc `SELECT` kiểm tra bằng Python. | `UNIQUE` không chặn được `14:00` và `14:30` giao nhau; `SELECT` bị race condition lọt cả 2 đơn. |
| **Transaction** | Tạo lịch gồm `customers` + `appointments` + `appointment_items` phải cùng thành công hoặc cùng hủy. | Bọc trong 1 Transaction PL/pgSQL (`create_public_booking`). | Chạy 3 câu API rời từ trình duyệt. | Tạo xong `appointments` nhưng rớt mạng trước khi chèn `appointment_items` -> lịch hẹn rỗng! |
| **Trigger** | Chặn tuyệt đối sửa/xóa sổ cái tiền và tự động ghi log trạng thái. | Trigger `BEFORE UPDATE/DELETE/TRUNCATE` + Trigger `AFTER UPDATE` State Machine. | Chỉ ẩn nút Xóa trên giao diện Web. | Ai có SQL/API đều chạy lệnh `DELETE` xóa sạch dấu vết thu tiền. |
| **RLS** | Quản lý Quận 1 không được xem/sửa dữ liệu Cầu Giấy; khách vãng lai không đọc SĐT người khác. | `ENABLE ROW LEVEL SECURITY` + policy gắn `staff_profiles` & `(SELECT auth.uid())`. | Lọc `WHERE branch_id = ...` ở Frontend. | Hacker sửa tham số trên trình duyệt để đọc toàn bộ dữ liệu chuỗi. |
| **Index** | Báo cáo trên 10.000+ dòng chạy chậm nếu quét cả bảng. | Covering Index `INCLUDE` & Partial Index `WHERE status = 'completed'`. | Không tạo Index hoặc bọc hàm lên cột ngày (`date(transacted_at)`). | PostgreSQL buộc quét toàn bảng (`Seq Scan`), chậm khi lên 100.000–1.000.000 dòng. |

---

## CHƯƠNG 2: HỌC SQL TỪ DATABASE AURACLINIC (5 CẤP ĐỘ)

Mỗi bài học dưới đây đi theo chuẩn **8 bước** gắn trực tiếp với bảng/cột thật trong dự án (kèm file thực hành đầy đủ 45 bài tại `docs/SQL_PRACTICE.sql`).

### Chủ đề 1 (Cấp độ 1): `SELECT`, `FROM`, `WHERE`, `ORDER BY`, `LIMIT`
1. **Khái niệm:** `SELECT` chọn cột muốn xem, `FROM` chọn bảng, `WHERE` lọc dòng thỏa điều kiện, `ORDER BY` sắp xếp, `LIMIT` giới hạn số dòng trả về.
2. **Ví dụ thực tế:** Hiển thị Top 5 dịch vụ đang mở bán có giá cao nhất cho khách đặt lịch.
3. **Code thật:**
```sql
SELECT id, code, name, current_price, current_duration_minutes
FROM public.services
WHERE is_active = TRUE
  AND deleted_at IS NULL
ORDER BY current_price DESC
LIMIT 5;
```
4. **Giải thích từng dòng:**
   - Dòng 1: Lấy 5 cột cần hiển thị từ danh mục dịch vụ.
   - Dòng 2: Đọc từ bảng `public.services`.
   - Dòng 3–4: Chỉ lấy dịch vụ đang bán (`is_active = TRUE`) và chưa bị Soft Delete (`deleted_at IS NULL`).
   - Dòng 5: Sắp xếp đơn giá giảm dần (`DESC`).
   - Dòng 6: Chỉ lấy 5 dòng đầu.
5. **Tại sao phải sử dụng:** Giúp chỉ trả đúng dữ liệu đang hoạt động với dung lượng nhỏ gọn.
6. **Điều gì xảy ra nếu bỏ `WHERE is_active = TRUE`:** Khách hàng sẽ thấy cả 2 dịch vụ đã ngừng kinh doanh (`SVC-17`, `SVC-18`) và đặt nhầm rồi bị lỗi!
7. **Bài tập thực hành:** Viết câu SQL lấy 10 lịch hẹn gần nhất (`start_time` mới nhất) của chi nhánh Quận 1 (`branch_id = 1`) không ở trạng thái `'cancelled'`.
8. **Đáp án & Giải thích:**
```sql
SELECT id, booking_code, start_time, total_amount, status
FROM public.appointments
WHERE branch_id = 1 AND status <> 'cancelled'
ORDER BY start_time DESC
LIMIT 10;
```
*(Dùng `<>` để loại lịch hủy, `ORDER BY start_time DESC` đưa lịch mới nhất lên đầu.)*

### Chủ đề 2 (Cấp độ 2): `INSERT`, `UPDATE`, `Transaction (BEGIN / COMMIT / ROLLBACK)`
1. **Khái niệm:** `INSERT` thêm dòng mới, `UPDATE` sửa dòng đang có; `Transaction` gom nhiều lệnh thành một khối "hoặc tất cả thành công (`COMMIT`), hoặc không thay đổi gì (`ROLLBACK`)".
2. **Ví dụ thực tế:** Khi khách hàng đặt lịch qua RPC `create_public_booking`, hệ thống vừa upsert `customers`, vừa tạo `appointments`, vừa tạo `appointment_items`.
3. **Code thật (thử nghiệm an toàn trong Transaction):**
```sql
BEGIN;
INSERT INTO public.customers (phone_normalized, full_name)
VALUES ('+84 912 345 678', 'Trần Thị Học Thử')
RETURNING id, phone_normalized;
ROLLBACK;
```
4. **Giải thích từng dòng:**
   - `BEGIN;`: Mở phiên giao dịch tạm thời.
   - `INSERT ... VALUES ('+84 912 345 678', ...)`: Trigger `trg_customers_normalize_phone` chạy trước khi lưu và biến số trên thành `'0912345678'`.
   - `RETURNING ...`: In ra kết quả vừa lưu để kiểm chứng.
   - `ROLLBACK;`: Hủy bỏ mọi thay đổi vừa thử để không làm rác Database thật.
5. **Tại sao phải dùng Transaction:** Đảm bảo không bao giờ có trạng thái "lỡ lưu 1 nửa" khi xảy ra lỗi ở bước sau (ví dụ đụng Exclusion Constraint `23P01`).
6. **Nếu bỏ Transaction:** Lỗi trùng lịch xảy ra ở `appointments` nhưng bản ghi `customers` hoặc dòng thanh toán trước đó vẫn lỡ ghi lại thành dữ liệu mồ côi/sai lệch.
7. **Bài tập:** Mở một transaction `BEGIN;`, cập nhật giá dịch vụ `'SVC-02'` tăng thêm `50000`, kiểm tra giá mới rồi `ROLLBACK;`.
8. **Đáp án:**
```sql
BEGIN;
UPDATE public.services SET current_price = current_price + 50000 WHERE code = 'SVC-02' RETURNING code, current_price;
ROLLBACK;
```

### Chủ đề 3 (Cấp độ 3): `GROUP BY`, `HAVING`, `COUNT`, `SUM`, `AVG`, `CASE WHEN`
1. **Khái niệm:** Gom nhóm các dòng có cùng khóa (`GROUP BY`) để tính tổng hợp (`COUNT`, `SUM`, `AVG`), lọc sau khi gom nhóm (`HAVING`), và phân nhánh điều kiện (`CASE WHEN`).
2. **Ví dụ thực tế:** Tính Thực thu ròng theo từng chi nhánh trực tiếp từ sổ cái `payment_transactions`.
3. **Code thật:**
```sql
SELECT
    branch_id,
    SUM(CASE WHEN transaction_type IN ('deposit', 'final_payment') THEN amount ELSE 0 END) AS total_collected,
    SUM(CASE WHEN transaction_type = 'refund' THEN amount ELSE 0 END) AS total_refund,
    SUM(CASE WHEN transaction_type IN ('deposit', 'final_payment') THEN amount ELSE -amount END) AS net_revenue
FROM public.payment_transactions
GROUP BY branch_id
ORDER BY branch_id;
```
4. **Giải thích:** Với mỗi chi nhánh (`GROUP BY branch_id`), `CASE WHEN` chuyển tiền thu thành số dương, tiền hoàn (`refund`) thành số âm (`-amount`) rồi cộng lại bằng `SUM`.
5. **Tại sao dùng `HAVING` khác `WHERE`?** `WHERE` lọc **từng dòng thô** trước khi gom nhóm; `HAVING` lọc **nhóm** sau khi đã `COUNT/SUM` (ví dụ `HAVING COUNT(*) >= 2` để tìm khách quay lại).
6. **Nếu bỏ `CASE WHEN` và dùng `SUM(amount)`:** Tiền hoàn `refund` (vốn lưu số dương trong bảng) sẽ bị **cộng gộp vào doanh thu** thay vì trừ đi! Sai tài chính nghiêm trọng!
7. **Bài tập:** Tìm `customer_id` và số lần khám của những khách đã có từ 3 lịch `'completed'` trở lên.
8. **Đáp án:**
```sql
SELECT customer_id, COUNT(*) AS completed_visits
FROM public.appointments
WHERE status = 'completed'
GROUP BY customer_id
HAVING COUNT(*) >= 3
ORDER BY completed_visits DESC;
```

### Chủ đề 4 (Cấp độ 4): `INNER JOIN`, `LEFT JOIN` và Bẫy đếm trùng khi JOIN
1. **Khái niệm:** `JOIN` ghép dữ liệu từ 2 hay nhiều bảng dựa trên khóa chung (`PK = FK`).
2. **Ví dụ thực tế:** Ghép `appointments` với `branches` và `practitioners` để xem tên chi nhánh và tên chuyên viên.
3. **Code thật (và cảnh báo bẫy JOIN sai):**
```sql
-- ĐÚNG: Tổng hợp thanh toán trên chính payment_transactions (không JOIN appointment_items)
SELECT branch_id, COUNT(*) AS tx_count, SUM(amount) AS collected
FROM public.payment_transactions
WHERE transaction_type IN ('deposit', 'final_payment')
GROUP BY branch_id;
```
4. **Giải thích:** Một lịch hẹn có thể có **3 dịch vụ** trong `appointment_items` và **2 giao dịch** trong `payment_transactions`. Nếu bạn viết `FROM payment_transactions JOIN appointment_items ON ...`, mỗi dòng tiền sẽ bị **nhân bản thành 3 dòng** -> tổng tiền bị **nhân gấp 3 lần sai sự thật**!
5. **Tại sao phải dùng `LEFT JOIN` trong báo cáo?** Khi cần giữ cả chi nhánh hoặc chuyên viên có `0` ca khám trong kỳ (nếu dùng `INNER JOIN`, người có `0` ca sẽ biến mất khỏi bảng).
6. **Bài tập:** Viết truy vấn liệt kê 15 chuyên viên kèm số lịch `'completed'` của mỗi người trong tháng 12/2026 (ai không có ca nào vẫn hiện số `0`).
7. **Đáp án:**
```sql
SELECT p.id, p.full_name, COUNT(a.id) AS dec_completed
FROM public.practitioners p
LEFT JOIN public.appointments a
  ON a.practitioner_id = p.id
 AND a.status = 'completed'
 AND a.start_time >= ('2026-12-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')
 AND a.start_time <  ('2027-01-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')
GROUP BY p.id, p.full_name
ORDER BY dec_completed DESC;
```
*(Chú ý điều kiện ngày nằm ở `ON`, không nằm ở `WHERE`, để `LEFT JOIN` không biến thành `INNER JOIN`!)*

### Chủ đề 5 (Cấp độ 5): `CTE`, `Window Functions`, `PostgreSQL RPC`, `Index`, `EXPLAIN ANALYZE`
1. **Khái niệm:**
   - **CTE (`WITH ... AS`)**: Tạo bảng tạm trung gian trong một câu SQL giúp chia bài toán phức tạp thành nhiều bước mạch lạc.
   - **Window Function (`DENSE_RANK() OVER (...)`)**: Tính xếp hạng hoặc tổng lũy kế mà **không làm gộp mất từng dòng**.
   - **RPC (`CREATE FUNCTION`)**: Đóng gói logic SQL thành hàm chạy trực tiếp bên trong nhân PostgreSQL để ứng dụng gọi nhanh và không kéo hàng vạn dòng về Client.
2. **Code thật (trích từ `rpc_top_practitioners` trong `001_auraclinic_schema.sql`):**
```sql
WITH agg AS (
    SELECT a.practitioner_id, a.branch_id,
           COUNT(*)::BIGINT AS completed_count,
           SUM(a.total_amount)::BIGINT AS completed_revenue
    FROM public.appointments a
    WHERE a.status = 'completed'
      AND a.branch_id = 1
      AND a.start_time >= ('2026-07-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')
      AND a.start_time <  ('2026-10-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')
    GROUP BY a.practitioner_id, a.branch_id
)
SELECT
    DENSE_RANK() OVER (ORDER BY agg.completed_revenue DESC, agg.completed_count DESC, agg.practitioner_id ASC) AS rank_position,
    agg.practitioner_id, p.full_name, agg.completed_count, agg.completed_revenue
FROM agg
JOIN public.practitioners p ON p.id = agg.practitioner_id;
```
3. **Giải thích:** Gom nhóm 10.000 dòng xuống còn 5–15 dòng trong CTE `agg` trước, rồi mới JOIN sang `practitioners` và đánh hạng `DENSE_RANK()`! Nhờ Index `idx_appointments_completed_branch_start_inc`, PostgreSQL quét chỉ số trong vài mili-giây.
4. **Bài tập:** Dùng `CTE` kết hợp `FILTER` tính tỷ lệ phần trăm khách có `>= 2` lịch `'completed'` trong toàn bảng `appointments`.
5. **Đáp án:** Xem **Bài 36** trong `docs/SQL_PRACTICE.sql`.

---

## CHƯƠNG 3: TỰ TÍNH TOÁN 3 KPI QUẢN TRỊ (MINH HỌA & THỰC TẾ)

> **Lưu ý quan trọng:** Bảng ví dụ dưới đây là **dữ liệu minh họa nhỏ (6 dòng)** để bạn tự tính nhẩm bằng tay hiểu công thức. Con số thực tế trên 10.000 dòng của AuraClinic nằm riêng trong `docs/KPI_VERIFICATION.md`.

### 3.1. KPI 1 — Thực thu ròng (`rpc_net_revenue`)
- **Công thức:** $\text{Thực thu ròng} = \sum \text{deposit} + \sum \text{final\_payment} - \sum \text{refund}$
- **Ví dụ minh họa nhỏ (6 dòng sổ cái tại Quận 1 ngày 15/07/2026):**

| `id` | `appointment_id` | `transaction_type` | `amount` (VNĐ) | `transacted_at` (`Asia/Ho_Chi_Minh`) | Giải thích |
|---:|---:|---|---:|---|---|
| 1 | 101 | `deposit` | 200.000 | `2026-07-15 09:00+07` | Khách A đặt cọc |
| 2 | 101 | `final_payment` | 300.000 | `2026-07-15 11:00+07` | Khách A thanh toán nốt |
| 3 | 102 | `deposit` | 100.000 | `2026-07-15 14:00+07` | Khách B đặt cọc rồi hủy |
| 4 | 102 | `refund` | 100.000 | `2026-07-15 15:00+07` | Hoàn toàn bộ cọc cho Khách B |
| 5 | 103 | `final_payment` | 600.000 | `2026-07-15 23:55+07` | Khách C trả đủ sát nửa đêm VN (`16:55 UTC`) |
| 6 | 104 | `deposit` | 250.000 | `2026-07-16 00:05+07` | Giao dịch ngày hôm sau (KHÔNG tính vào 15/07) |

- **Tính thủ công cho ngày 15/07/2026:**
  - Tổng thu (`deposit + final_payment` dòng 1,2,3,5): `200.000 + 300.000 + 100.000 + 600.000 = 1.200.000 VNĐ`
  - Tổng hoàn (`refund` dòng 4): `100.000 VNĐ`
  - **Thực thu ròng:** `1.200.000 - 100.000 = 1.100.000 VNĐ` *(riêng với ca 101+102 theo ví dụ trong đề: `200.000 + 300.000 - 100.000 = 400.000 VNĐ`)*.
- **Tính bằng Python (không dùng `float`):**
  ```python
  collected = sum(amt for t, amt in txs if t in ("deposit", "final_payment"))
  refunded = sum(amt for t, amt in txs if t == "refund")
  net_revenue = collected - refunded  # Hoàn toàn là int chính xác từng đồng
  ```
- **Lỗi dễ mắc:** Quên trừ `refund`, tính nhầm theo `appointments.total_amount` (làm gộp cả lịch chưa đóng tiền!), hoặc dùng `(transacted_at AT TIME ZONE 'UTC')::date` làm giao dịch `23:55+07` bị nhảy sai hoặc dòng `00:05+07` (`17:05 UTC` ngày 15/07) bị tính nhầm sang ngày 15!

### 3.2. KPI 2 — Top chuyên viên (`rpc_top_practitioners`)
- **Công thức:** Nhóm theo `(practitioner_id, branch_id)` trên các lịch `status = 'completed'`, đếm số ca `COUNT(*)` và tính doanh thu từ `SUM(appointments.total_amount)` (vốn bằng tổng `unit_price_snapshot` trong `appointment_items`).
- **Ví dụ minh họa:** Bác sĩ Khang hoàn thành 1 lịch gồm 2 dịch vụ (`450.000` + `320.000` = `770.000`) và 1 lịch gồm 1 dịch vụ (`600.000`) -> **Số ca = 2** (không phải 3!), **Doanh thu = 1.370.000 VNĐ**.
- **Lỗi dễ mắc:** JOIN trực tiếp `appointment_items` rồi chạy `COUNT(*)` sẽ đếm thành `3` ca (sai số ca!), hoặc JOIN vào `services.current_price` làm sai doanh thu lịch sử.

### 3.3. KPI 3 — Repeat Customer Rate (`rpc_repeat_customer_rate`)
- **Công thức (theo giả định nghiệp vụ minh bạch của AuraClinic):**
  $$\text{Repeat Rate (\%)} = \begin{cases} 0.00 & \text{nếu } N = 0 \\ \text{ROUND}\left(\frac{K}{N} \times 100, 2\right) & \text{nếu } N > 0 \end{cases}$$
  Trong đó: $N$ là số `customer_id` duy nhất có $\ge 1$ lịch `completed` trong khoảng thời gian & phạm vi chi nhánh đang xét; $K$ là số `customer_id` trong nhóm trên có $\ge 2$ lịch `completed`.
- **Ví dụ minh họa:** Có 5 khách hoàn thành khám: Khách A (3 ca), Khách B (2 ca), Khách C (1 ca), Khách D (1 ca), Khách E (chỉ có lịch `cancelled`, không có ca `completed`).
  - Khách E bị loại khỏi cả $N$ và $K$ vì chưa có lịch `completed`.
  - $N = 4$ (A, B, C, D), $K = 2$ (A, B) -> $\text{Rate} = 2 / 4 \times 100 = 50.00\%$.
- **Lỗi dễ mắc:** Chia cho 0 khi lọc khoảng ngày không có dữ liệu, hoặc tính cả lịch `booked`/`cancelled` vào số lần khám.

---

## CHƯƠNG 4: HIỂU MÃ NGUỒN PYTHON TỪ DỰ ÁN (`seed_10k.py` & `test_db_integrity.py`)

### 4.1. Biến môi trường & Kết nối PostgreSQL an toàn
```python
load_dotenv()
db_url = os.getenv("DATABASE_URL", "").strip()
with psycopg.connect(db_url, autocommit=False) as conn:
    with conn.cursor() as cur:
        cur.execute("SELECT COUNT(*) FROM public.appointments;")
```
- **Giải thích từng dòng:**
  - `load_dotenv()`: Đọc các biến bí mật từ file `.env` cục bộ vào bộ nhớ tiến trình mà không gõ mật khẩu vào code.
  - `psycopg.connect(..., autocommit=False)`: Mở kết nối TCP/SSL tới PostgreSQL ở chế độ Transaction tường minh; mọi thay đổi chỉ có hiệu lực khi gọi `conn.commit()`, nếu gặp lỗi Python nhảy vào `except` hoặc tự động `conn.rollback()`.
  - `with ... as cur`: Tự động đóng con trỏ và kết nối khi thoát khối lệnh, tránh rò rỉ kết nối (connection leak).
- **Bài tập nhỏ:** Viết đoạn Python 8 dòng đọc `DATABASE_URL` từ `.env`, kết nối và in ra tên 3 chi nhánh trong bảng `public.branches`.

### 4.2. Random Seed cố định & Sinh dữ liệu có cấu trúc (`List`, `Dict`, `Datetime`)
```python
SEED = 20260401
VN_TZ = timezone(timedelta(hours=7))
rng = random.Random(SEED)
```
- **Giải thích:** Khởi tạo bộ sinh số ngẫu nhiên `random.Random(SEED)` độc lập với giá trị cố định giúp mỗi lần chạy lại trên máy mới đều tạo ra phân phối dữ liệu giống hệt nhau (tái lập khoa học dữ liệu). `VN_TZ` gắn múi giờ `+07:00` ngay từ Python để không bao giờ chèn giờ UTC trần vào lịch khám của chi nhánh Việt Nam.

### 4.3. Đồng thời & Kiểm thử tự động (`ThreadPoolExecutor`, `Barrier`, `Pytest`, `Try/Except`)
Trích từ **Test 1** trong `scripts/test_db_integrity.py`:
```python
barrier = threading.Barrier(len(request_specs))

def attempt_booking(spec):
    start_ts, phone, cust_name = spec
    with psycopg.connect(db_url, autocommit=False) as t_conn:
        barrier.wait(timeout=15)
        try:
            with t_conn.cursor() as t_cur:
                t_cur.execute("SELECT ... FROM public.create_public_booking(...)", ...)
            t_conn.commit()
            return {"ok": True, ...}
        except pg_errors.ExclusionViolation as exc:
            t_conn.rollback()
            return {"ok": False, "sqlstate": exc.sqlstate, ...}
```
- **Giải thích bản chất:**
  - `threading.Barrier(5)`: Tạo "vạch xuất phát" chặn cả 5 luồng Python lại cho đến khi đủ cả 5 luồng sẵn sàng kết nối PostgreSQL, rồi mới thả cửa cùng một tích tắc để tạo đua tranh thực sự (race condition)!
  - `except pg_errors.ExclusionViolation`: Chỉ bắt đúng lỗi Exclusion Constraint (`SQLSTATE 23P01`), nếu là lỗi mạng hay sai tham số test sẽ văng lỗi và **FAIL** ngay (không che giấu lỗi!).
  - `assert len(successes) == 1 and len(conflicts) == 4`: Pytest kiểm chứng kết quả toán học cứng rắn thay vì tin vào cảm giác.

---

## CHƯƠNG 5: 20 CÂU HỎI BẢO VỆ DỰ ÁN DÀNH CHO SINH VIÊN TỰ ÔN LUYỆN

1. Vì sao AuraClinic chọn `BIGINT` lưu tiền VNĐ thay vì `FLOAT` hoặc `REAL`?
2. Khác biệt giữa `TIMESTAMP` và `TIMESTAMPTZ` trong PostgreSQL là gì? Vì sao chọn `TIMESTAMPTZ`?
3. Nếu lưu số điện thoại bằng `INTEGER`, chuyện gì xảy ra với số `0912345678`?
4. Hàm `normalize_vn_phone` xử lý `+84`, `84`, khoảng trắng và dấu gạch ngang như thế nào?
5. Vì sao phải tách `appointment_items` khỏi `appointments`? Đây là quan hệ gì?
6. Trong `appointment_items`, tại sao lưu cả `unit_price_snapshot` lẫn `duration_minutes_snapshot` mà không chỉ lưu giá?
7. Chuyện gì xảy ra với `appointments.end_time` nếu dịch vụ đổi từ 60 phút lên 90 phút?
8. Vì sao không được dùng `DELETE FROM services` khi phòng khám ngừng kinh doanh một dịch vụ?
9. `ON DELETE RESTRICT` khác gì `ON DELETE CASCADE`?
10. Vì sao `UNIQUE (practitioner_id, start_time)` không chặn được lịch `14:00–15:00` và `14:30–15:30`?
11. Ký hiệu `'[)'` trong `tstzrange(start_time, end_time, '[)')` có ý nghĩa gì đối với lịch `14:00–15:00` và `15:00–16:00`?
12. Nếu lịch bị hủy (`status = 'cancelled'`), vì sao người khác đặt lại được khung giờ đó?
13. Khi 5 luồng bắn cùng lúc, mã lỗi SQLSTATE nào do PostgreSQL trả về cho 4 luồng bị từ chối?
14. Làm thế nào tầng Database đảm bảo chuyên viên của lịch hẹn luôn thuộc đúng chi nhánh của lịch hẹn đó?
15. Vì sao dùng sổ cái `payment_transactions` (append-only) thay vì 1 cột `paid_amount`?
16. Hai trigger nào đang bảo vệ bảng `payment_transactions` và `status_history` khỏi `DELETE` và `TRUNCATE`?
17. Làm sao ngăn hai request hoàn tiền đồng thời làm tổng tiền hoàn vượt quá số tiền khách đã nộp?
18. Tại sao không được dựa vào `user_metadata` của Supabase Auth để phân quyền `branch_manager` và `hq_admin`?
19. Vì sao câu truy vấn báo cáo dùng khoảng nửa mở `[from_ts, to_ts)` trực tiếp trên cột `transacted_at` thay vì viết `WHERE DATE(transacted_at AT TIME ZONE 'Asia/Ho_Chi_Minh') = ...`?
20. `EXPLAIN (ANALYZE, BUFFERS)` cho thấy `Index Only Scan` khác `Seq Scan` ở điểm nào, và tại sao `Client RTT` luôn lớn hơn `PostgreSQL Execution Time`?

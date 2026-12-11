# RISK REGISTER — PHASE 4A

| Risk ID | Mô tả rủi ro | Mức độ | Khả năng | Biện pháp giảm thiểu | Trạng thái |
|---|---|---|---|---|---|
| `RSK-01` | Tạo nhầm project trả phí hoặc đụng vào project Supabase cũ (`lcfxdjdresjlqmreonsg`) | `CRITICAL` | Thấp | Chỉ sử dụng project mới tên `AuraClinic`; xin xác nhận gói Free của Founder trước khi tạo; luôn kiểm tra project ref trước khi chạy migration/seed. | `MITIGATING` |
| `RSK-02` | Lỗi kết nối IPv6 từ Windows tới Direct Postgres (`db.<ref>.supabase.co:5432`) | `HIGH` | Trung bình | Kiểm tra kết nối ngay khi có `.env`; nếu IPv6 không thông trên mạng local thì dùng Supabase Session Pooler (`aws-0-ap-southeast-1.pooler.supabase.com:5432`) kèm SSL `sslmode=require` (không tắt SSL). | `PLANNED` |
| `RSK-03` | Seed 10.000 lịch hẹn qua kết nối mạng từ xa bị chậm hoặc dính overlap ngẫu nhiên | `MEDIUM` | Trung bình | Lập lịch slot theo từng chuyên viên + từng ngày/ca làm việc tuần tự không trùng nhau trước khi batch insert; tối ưu pipeline theo lô 500–1000 dòng trong transaction nhưng giữ nguyên 100% triggers & constraints. | `PLANNED` |
| `RSK-04` | Lộ secret (`.env`, password DB, JWT, Service Role Key) ra log terminal hoặc GitHub | `CRITICAL` | Thấp | `.gitignore` chặn `.env*`; không in biến bí mật ra console; quét toàn bộ repo + git history trước khi push GitHub. | `ACTIVE_GUARD` |
| `RSK-05` | Execution Time báo cáo vượt 25ms do cache lạnh hoặc Planner chọn Seq Scan trên tập dữ liệu phân bố rộng | `MEDIUM` | Trung bình | Đánh Covering/Partial B-tree indexes (`INCLUDE`), dùng khoảng nửa mở `[from, to)`, chạy `ANALYZE`, đo lặp nhiều lần và giải thích trung thực Buffer Hit/Read vs Network Latency. | `PLANNED` |

# AuraClinic · Phase 4A

Cơ sở dữ liệu PostgreSQL cho ba chi nhánh phòng khám. Phạm vi gồm đặt lịch nhiều dịch vụ, lịch sử giá, thu cọc, hoàn tiền, phân quyền Supabase Auth và ba báo cáo quản trị.

**[Hồ sơ thiết kế và bốn câu hỏi bảo vệ](DB_ARCHITECTURE.md)** · [Từ điển dữ liệu](docs/DATA_DICTIONARY.md) · [Schema Visualizer](docs/db_schema_proof.png)

## Kết quả trên Supabase

| Hạng mục | Bằng chứng ngày 12/12/2026 |
|---|---|
| Schema | 10 bảng có RLS, 24 policy, 23 trigger, 34 index. Migration [001](supabase/migrations/001_auraclinic_schema.sql) và [002](supabase/migrations/002_booking_and_ledger_integrity.sql) |
| [Dữ liệu](docs/seed_summary.md) | 10.000 lịch năm 2026, 3.000 khách, 18 dịch vụ. Tổng cộng 10.007 lịch do còn dữ liệu thử cũ |
| [Kiểm thử](docs/pytest_results.txt) | 5 đạt, 0 lỗi, 0 bỏ qua. Có 8 cảnh báo thư viện |
| [KPI](docs/KPI_VERIFICATION.md) | 84 phép đối chiếu khớp. Năm 2026 thực thu 5.349.290.000 đồng, tỷ lệ quay lại 66,45% |
| [Trước](docs/explain_before.txt) và [sau tối ưu](docs/explain_after.txt) | Doanh thu Quận 1 quý III, trung vị 5 lần trên bản sao 10.000 lịch giảm từ 2,023 xuống 0,594 ms. RPC trên dữ liệu hiện hành mất 1,329 ms |

## Tái kiểm tra

Dùng Python 3.13 và chạy từ thư mục gốc. Cấu hình cục bộ theo `.env.example` với kết nối PostgreSQL, URL dự án, khóa anon và hai tài khoản sandbox. Các script kiểm tra mã dự án AuraClinic. Bộ kiểm thử cần quyền tạo schema riêng. Không cần service role key.

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe scripts/check_schema.py
.\.venv\Scripts\python.exe scripts/verify_data.py
.\.venv\Scripts\python.exe -m pytest -v --tb=short --no-header scripts/test_db_integrity.py
.\.venv\Scripts\python.exe scripts/verify_kpis.py
.\.venv\Scripts\python.exe scripts/benchmark_queries.py
```

Với Supabase trống, áp dụng từng migration trong một transaction theo thứ tự 001 rồi 002. Chỉ chạy `scripts/seed_10k.py` khi khởi tạo dữ liệu mô phỏng. Gắn UUID của hai người dùng Auth đã xác nhận vào `staff_profiles` với vai trò HQ và quản lý Quận 1. Môi trường hiện tại đã có đủ dữ liệu và hai tài khoản.

Nhật ký nhập cũ có 5.253 mốc thời gian đi lùi. Dùng `status_timeline.effective_at` để đọc thời gian nghiệp vụ đã đối chiếu với giao dịch cọc. Các dòng gốc được giữ nguyên.

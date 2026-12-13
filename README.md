# AuraClinic · Đặt lịch và quản lý phòng khám

AuraClinic quản lý lịch hẹn nhiều dịch vụ tại ba chi nhánh. PostgreSQL kiểm soát khoảng giờ của chuyên viên, giữ giá tại thời điểm đặt và ghi riêng từng giao dịch thu, hoàn. Supabase Auth và chính sách bảo mật theo dòng (RLS) giới hạn quyền theo chi nhánh. React phục vụ giao diện khách và quản trị. Hono chạy trên Cloudflare Workers.

## Hồ sơ bàn giao

| Thành phần | Nội dung |
|---|---|
| [Thiết kế hệ thống](DB_ARCHITECTURE.md) | ERD, toàn vẹn dữ liệu, phân quyền, bốn vấn đề thiết kế và kế hoạch thực thi |
| [Từ điển dữ liệu](docs/DATA_DICTIONARY.md) | 10 bảng, 99 cột cơ sở, 3 kiểu liệt kê và view thời gian nghiệp vụ |
| [Migration](supabase/README.md) | Thứ tự áp dụng, thay đổi quyền và giới hạn kiểm chứng cài đặt |
| [Bàn giao ứng dụng](SUBMISSION_4B.md) | Website, tài khoản kiểm thử, phạm vi xác minh và kết quả Live |
| [Ảnh Schema Visualizer](docs/db_schema_proof.png) | Mô hình 10 bảng trên Supabase |

## Kết quả đã ghi nhận

Số liệu KPI và hiệu năng ngày 12/12/2026 thuộc phiên bản [f6a5ab0](https://github.com/buiyen06/phase4-auraclinic-db-cloudflare/tree/f6a5ab076cf7bb17e1445ed8360031cb9f2006a7). Tập năm 2026 gồm 3 chi nhánh, 15 chuyên viên trong danh mục, 18 dịch vụ được sử dụng, 3.000 khách và 10.000 lịch. Tại thời điểm đo, tính cả dữ liệu thử cũ, cơ sở dữ liệu có 19 dịch vụ, 3.007 khách và 10.007 lịch.

| Phép kiểm | Kết quả |
|---|---|
| [Dữ liệu](docs/seed_summary.md) | 18 kiểm tra không ghi nhận vi phạm theo quy tắc đối soát. Nhật ký gốc có 5.253 mốc đi lùi, được đối chiếu qua `status_timeline.effective_at`. |
| [Pytest](docs/pytest_results.txt) | 7 bài đạt, 8 cảnh báo thư viện trong bản lưu |
| [KPI](docs/KPI_VERIFICATION.md) | 84 đối chiếu khớp. Năm 2026 thực thu 5.349.290.000 đồng, tỷ lệ quay lại 66,45%. |
| [Trước](docs/explain_before.txt) và [sau tối ưu](docs/explain_after.txt) | Quận 1 quý III/2026, trung vị truy vấn doanh thu trên bản sao 10.000 lịch giảm từ 2,023 xuống 0,594 ms. RPC trên dữ liệu hiện hành đạt 1,329 ms. |

## Điều kiện vận hành

Python 3.13 và [các phụ thuộc](requirements.txt) phục vụ seed, kiểm thử và đối soát. Cấu hình cục bộ theo `.env.example` gồm kết nối PostgreSQL, URL và mã dự án, khóa truy cập công khai cùng hai tài khoản thử nghiệm. Các script kiểm tra mã dự án AuraClinic. Kiểm thử RLS dùng phiên đăng nhập nhân sự. Tài khoản PostgreSQL cho kiểm thử cô lập cần quyền tạo schema.

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe scripts/check_schema.py
.\.venv\Scripts\python.exe scripts/verify_data.py
.\.venv\Scripts\python.exe -m pytest -v --tb=short --no-header scripts/test_db_integrity.py
.\.venv\Scripts\python.exe scripts/verify_kpis.py
.\.venv\Scripts\python.exe scripts/benchmark_queries.py
```

Các script đối soát và benchmark ghi lại tệp kết quả trong `docs/`. Các lệnh trên không bao gồm seed. [Quy trình khởi tạo](supabase/README.md) chỉ áp dụng cho dữ liệu trống.

## Giới hạn nghiệm thu

Bằng chứng hiện có ghi nhận việc chạy lại DDL trong schema cô lập trên dự án hiện hữu. Việc cài đặt nguyên bản migration 001 trên một dự án Supabase Free mới chưa được xác minh. [Kiểm tra trước và sau 003](docs/phase4a_verification.txt) xác nhận thanh toán cuối cần cọc trước. Nhật ký cũ vẫn giữ 2.506 trường hợp chuyển thẳng. Seed mới tạo cọc cho từng lịch hoàn thành nên số bút toán khi cài mới có thể khác mẫu đo đã công bố.

## Ứng dụng web

[Đặt lịch](https://auraclinic.auraclinic-buiyen06.workers.dev) · [Quản trị](https://auraclinic.auraclinic-buiyen06.workers.dev/admin)

Cài phụ thuộc bằng `npm ci`. Môi trường phát triển dùng `.dev.vars` riêng với `SUPABASE_URL` và `SUPABASE_ANON_KEY`. Chạy `npm run dev` để đóng gói React và khởi động Wrangler. Trên Workers, cấu hình từng biến bằng `npx wrangler secret put` trước khi chạy `npm run deploy`. Không cấp khóa quản trị cho Worker.

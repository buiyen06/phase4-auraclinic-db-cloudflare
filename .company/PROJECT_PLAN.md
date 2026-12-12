# Trình tự triển khai và xác minh

| Bước | Điều kiện đầu vào | Đầu ra |
|---|---|---|
| Định nghĩa nghiệp vụ | PDF Phase 4 | [Ma trận truy vết](REQUIREMENTS.md) |
| Thiết lập dữ liệu | Supabase Auth và PostgreSQL | [Hai migration theo thứ tự](../supabase/README.md) |
| Tạo mẫu | Danh mục trống và schema hợp lệ | [Dữ liệu mô phỏng](../docs/seed_summary.md) |
| Xác minh quyền và giao dịch | Hồ sơ HQ, quản lý Quận 1 và schema thử | [Kết quả tích hợp](TEST_REPORT.md) |
| Xác minh KPI | Sổ cái, lịch và dữ liệu chi tiết | [Đối chiếu](../docs/KPI_VERIFICATION.md) và [đo hiệu năng](PERFORMANCE_REPORT.md) |
| Bàn giao | Phiên bản mã nguồn, báo cáo và ảnh | [Điều kiện còn mở](ACCEPTANCE_CHECKLIST.md) |

Thứ tự trên mô tả phụ thuộc kỹ thuật. Việc đã có schema trên dự án hiện hành chưa xác nhận bước khởi tạo từ một dự án mới.

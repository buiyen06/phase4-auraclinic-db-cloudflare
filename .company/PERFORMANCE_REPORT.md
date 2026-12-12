# Hiệu năng truy vấn quản trị

[Script đo](../scripts/benchmark_queries.py) dùng cùng bộ lọc Quận 1, ngày 01/07–30/09/2026 theo giờ Việt Nam. Bản sao UNLOGGED có 10.000 lịch seed và 14.016 giao dịch, dùng COPY FREEZE. Kịch bản đo trước khi tạo index trên bản sao và sau khi tạo nhóm index báo cáo. Các thay đổi trong giao dịch đo được hoàn tác.

| Truy vấn | Trước, ms | Sau, ms | SQL public, ms | RPC public, ms |
|---|---:|---:|---:|---:|
| Thực thu | 2,023 | 0,594 | 0,586 | 1,329 |
| Chuyên viên | 1,765 | 0,400 | 0,420 | 1,763 |
| Khách quay lại | 1,882 | 0,536 | 0,518 | 1,297 |

Mỗi ô là trung vị 5 lần sau khi làm nóng. [Tệp trước](../docs/explain_before.txt) chứa 15 kế hoạch. [Tệp sau](../docs/explain_after.txt) chứa 45 kế hoạch gồm bản sao sau tối ưu, SQL và RPC trên dữ liệu hiện hành 10.007 lịch. Các giá trị là thời gian thực thi trong PostgreSQL.

Lần đo doanh thu đầu tiên chuyển từ Seq Scan sang Index Only Scan trên `idx_pt_branch_transacted_inc`. Cả hai quét ra 1.571 giao dịch phù hợp trước tổng hợp. Shared hit giảm từ 248 xuống 12. Đây là số lượt trúng bộ đệm. Kết quả không dự báo lượng đọc đĩa khi bộ đệm lạnh. [Mục 11.4](../DB_ARCHITECTURE.md) giữ nguyên hai kế hoạch tương ứng.

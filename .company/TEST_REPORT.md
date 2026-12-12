# Kiểm thử tích hợp Supabase

[Nhật ký pytest](../docs/pytest_results.txt) ghi nhận 5 bài đạt trong 41,42 giây, 0 lỗi và 0 bỏ qua. Bản lưu có 8 cảnh báo deprecation liên quan tham số timeout và verify của thư viện. Các điều kiện bên dưới lấy từ [mã kiểm thử](../scripts/test_db_integrity.py). Nhật ký lưu kết quả từng bài, không lưu phản hồi chi tiết của từng kết nối.

| Bài | Phạm vi | Điều kiện được kiểm tra |
|---|---|---|
| 1 | Đặt lịch | Năm luồng, một lần thành công, bốn lỗi 23P01 đúng constraint. Đặt lại được sau hủy. |
| 2 | Giá và thời lượng | Giá cũ 450.000 đồng, 60 phút. Giá mới 600.000 đồng, 90 phút. Tổng lịch và hai báo cáo cũ giữ giá trị ban đầu. |
| 3 | Sổ cái và lịch sử | Từ chối UPDATE, DELETE và TRUNCATE. Hai lần hoàn đồng thời chỉ một lần thành công. |
| 4 | RLS | JWT quản lý Quận 1, HQ và truy vấn anon. Kiểm tra phạm vi bảng, RPC, ghi chú và quyền thay đổi hồ sơ. |
| 5 | Độ chính xác | Đối chiếu tổng thu, hoàn, ròng, xếp hạng và tỷ lệ quay lại với dữ liệu gốc. Kiểm tra ranh giới tháng. |

Ba bài đầu dùng [schema riêng](../scripts/isolated.py) trên cùng Supabase. Bài 4–5 dùng Auth, PostgREST và PostgreSQL. Các phép thử ghi nhạy cảm qua SQL dùng quyền authenticated và hoàn tác. [Đối soát dữ liệu](../docs/seed_summary.md) và [đối soát KPI](../docs/KPI_VERIFICATION.md) là hai báo cáo riêng, không cộng vào số bài pytest.

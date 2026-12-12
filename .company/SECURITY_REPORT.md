# Phạm vi kiểm định bảo mật

[Migration 001](../supabase/migrations/001_auraclinic_schema.sql) bật RLS trên 10 bảng. [Migration 002](../supabase/migrations/002_booking_and_ledger_integrity.sql) thu hồi quyền ghi trực tiếp vào lịch, chi tiết và giao dịch theo phạm vi nêu bên dưới. Bằng chứng thực thi nằm trong [bài 4](../scripts/test_db_integrity.py) và [log pytest](../docs/pytest_results.txt).

| Danh tính | Quyền đã đối chiếu | Giới hạn |
|---|---|---|
| `anon` | Xem danh mục hoạt động, gọi RPC đặt lịch và xem giờ bận | Không đọc trực tiếp lịch hoặc số điện thoại khách. |
| `branch_manager` | Đọc lịch và chỉnh ghi chú trong chi nhánh, gọi báo cáo thuộc phạm vi | Không sửa hồ sơ phân quyền, đổi chi nhánh hoặc ghi trực tiếp giao dịch. |
| `hq_admin` | Đọc lịch và báo cáo toàn chuỗi, quản lý danh mục | Việc tạo lịch, thêm chi tiết và ghi tiền vẫn đi qua RPC với vai trò authenticated. |

## Điểm kiểm soát

- Danh tính từ Supabase Auth kết nối với `staff_profiles.id`. Các hàm trong `private` lấy vai trò và chi nhánh của hồ sơ hoạt động.
- `appointments_staff_update` giới hạn dòng và trạng thái sau cập nhật. Quyền theo cột chỉ cho sửa `notes` trực tiếp. Các hàm có quyền chủ sở hữu đặt search_path rỗng và định danh rõ bảng.
- Hai RPC công khai `create_public_booking` và `get_practitioner_busy_slots` là điểm cần rà soát khi thay đổi dữ liệu trả về. Ba RPC báo cáo và các thao tác tài chính không cấp quyền thực thi cho anon.
- View `status_timeline` dùng quyền người gọi. Ràng buộc trên bút toán và nhật ký được kiểm tra riêng trong bài 3.
- Thông tin xác thực nằm ngoài repository. Không có bản xuất Supabase Advisors kèm theo để xác nhận số cảnh báo hiện tại. Kết quả kiểm thử chỉ áp dụng cho các đường truy cập đã kiểm tra.

# Phạm vi triển khai Supabase

| Thứ tự | Tệp | Hiệu lực |
|---|---|---|
| 001 | [Mô hình nền](migrations/001_auraclinic_schema.sql) | Khai báo extension `btree_gist`, schema hỗ trợ `private`, kiểu dữ liệu, bảng, trigger, RLS, index và các RPC. |
| 002 | [Đặt lịch và sổ cái](migrations/002_booking_and_ledger_integrity.sql) | Thay thế năm hàm, siết quyền ghi, phục hồi cột phủ của index khi cần, thêm hai index duy nhất có điều kiện và view `status_timeline`. |
| 003 | [Cọc trước khi hoàn thành](migrations/003_require_deposit_before_completion.sql) | Thay thế hàm kiểm tra giao dịch và hàm chuyển trạng thái, không cập nhật dữ liệu cũ. |
| 004 | [Tiếp nhận xuyên chi nhánh](migrations/004_cross_branch_booking.sql) | Tách quyền đặt lịch khỏi quyền đọc hồ sơ gốc. |

## Điều kiện và thứ tự

Nền tảng cung cấp `auth.users`, `auth.uid()` và các vai trò Supabase. Trên cơ sở dữ liệu trống, mỗi migration chạy một lần trong một giao dịch riêng theo thứ tự trên. Migration 002 đặt thời gian chờ khóa cục bộ 3 giây. Dữ liệu đã có khoản thu hoặc mã tham chiếu trùng có thể làm thao tác tạo index duy nhất thất bại.

[Seed](../scripts/seed_10k.py) tạo dữ liệu mô phỏng theo hai giai đoạn của năm 2026 trong một giao dịch. Chương trình bỏ qua khi có ít nhất 10.000 lịch và từ chối trộn dữ liệu khi có lịch chưa đủ hoặc đã có danh mục. Kiểm thử phân quyền cần hai tài khoản Auth hoạt động liên kết qua `staff_profiles.id`, một HQ và một quản lý Quận 1. Cấu hình đăng nhập nằm ngoài Git.

## Mức xác minh

[Kiểm tra schema](../scripts/check_schema.py) so sánh catalog hiện hành với DDL chạy lại qua [schema cô lập](../scripts/isolated.py). Cơ chế này đổi tên schema và dùng lại extension cùng Auth trên dự án hiện hữu. Chưa có đầu ra chứng minh 001 chạy nguyên bản trên một dự án Supabase Free mới theo trang 4 của PDF.

[Từ điển dữ liệu](../docs/DATA_DICTIONARY.md) phản ánh trạng thái sau cả bốn migration.

[Đối chiếu 001](../docs/phase4a_verification.txt) cho thấy 153 câu lệnh lưu trong lịch sử cài đặt khác bản hiện tại tại năm vị trí dùng `pg_catalog.nullif` thay vì `NULLIF` sau khi chuẩn hóa khoảng trắng đầu cuối dòng. Không sửa lịch sử migration. Bản trong kho đã dùng `NULLIF`. Phép thử riêng 001 đổi tên hai schema và dùng extension hiện hữu, xác nhận được luồng đặt, hủy với trường trống và hoàn tác sau thử.

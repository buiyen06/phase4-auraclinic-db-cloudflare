# Theo dõi sai lệch và biện pháp xử lý

Các mã dưới đây giữ liên hệ với nhật ký phát triển. Cột bằng chứng phân biệt biện pháp đọc được trong SQL với hành vi có kiểm thử. Mã lịch sử không đại diện cho số lượng ca kiểm thử độc lập.

| Mã | Rủi ro đã ghi nhận | Biện pháp trong phiên bản đối chiếu | Bằng chứng |
|---|---|---|---|
| 001 | Tên cột và tham số trả về không rõ phạm vi | Đặt bí danh và chỉ định rõ nguồn cột trong đặt lịch | [002][m], bài 1–2 |
| 002 | Liên kết khách ngoài phạm vi chi nhánh | Thu hồi quyền tạo trực tiếp và kiểm tra phạm vi RPC | [002][m], bài 4 |
| 003 | Ghi đè hồ sơ đã có khi đặt công khai | Xử lý xung đột số điện thoại bằng `DO NOTHING`, giới hạn kết quả trả về | [002][m] |
| 004 | Thay giá trong lúc tạo chi tiết | Khóa danh mục khi đọc, lưu giá và thời lượng theo từng dòng | [002][m], bài 2 |
| 005 | Ghi trực tiếp người thao tác và thời gian giao dịch | Giới hạn ghi qua RPC và trigger | [001][s], [002][m] |
| 006 | Quản lý sửa hồ sơ khách dùng chung | Policy cập nhật dành cho HQ | [002][m] |
| 007 | Sửa chi tiết lịch hoặc lịch sử giá | Trigger chặn sửa, xóa và xóa toàn bảng | [001][s] |
| 008 | Xóa tài khoản có lịch sử liên quan | FK người thao tác dùng RESTRICT. Hồ sơ nhân sự dùng CASCADE riêng. | [Từ điển](../docs/DATA_DICTIONARY.md) |
| 009 | Phân giải tên trong hàm đặc quyền | Cố định search_path và chỉ rõ schema | [Bảo mật](SECURITY_REPORT.md) |
| 010 | Dữ liệu đặt lịch ngoài cửa sổ hoặc hủy lặp | Kiểm tra tham số, giờ và trạng thái | [002][m] |
| 011 | Giới hạn độ dài trước khi chuẩn hóa điện thoại | Dùng TEXT, chuẩn hóa trước CHECK | [001][s] |
| 012 | Phạm vi extension và truy vấn hàm hỗ trợ | Đặt btree_gist trong extensions, tách hàm tra quyền | [001][s] |
| 013 | Index phủ sai khác, thứ hạng khi đồng điểm | Phục hồi cột phủ nếu thiếu, dùng DENSE_RANK | [002][m], [KPI](../docs/KPI_VERIFICATION.md) |
| 014 | Deadlock khi ghi lịch đồng thời | Khóa chuyên viên trước khi kiểm tra loại trừ | [002][m], bài 1 |
| 015 | Thu trùng trong cùng lịch | Hai index duy nhất có điều kiện | [002][m], bài 3 |
| 016 | Trạng thái cọc mang thời gian nhập | Trigger dùng giờ giao dịch cho bản ghi mới, view đối chiếu lịch sử cũ | [Dữ liệu](../docs/seed_summary.md) |

[Bài kiểm thử](../scripts/test_db_integrity.py) và [đầu ra](../docs/pytest_results.txt) được lưu riêng. Các vấn đề chưa kết luận nằm trong [sổ rủi ro](RISK_REGISTER.md).

[s]: ../supabase/migrations/001_auraclinic_schema.sql
[m]: ../supabase/migrations/002_booking_and_ledger_integrity.sql

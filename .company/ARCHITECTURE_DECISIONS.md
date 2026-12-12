# Quyết định kiến trúc

| Mã | Quyết định | Lý do và giới hạn |
|---|---|---|
| ADR-001 | Tách danh mục, khách, nhân sự, lịch và sổ cái thành 10 bảng | Lịch và dịch vụ liên kết qua chi tiết. Mảng ngày làm việc biểu diễn một khung giờ cố định cho nhiều ngày. |
| ADR-002 | Chín khóa chính BIGINT IDENTITY và một UUID | UUID của hồ sơ nhân sự dùng chung khóa với Auth. Mã đặt lịch riêng phục vụ tra cứu nghiệp vụ. |
| ADR-003 | Giá trị tiền dùng BIGINT theo đồng | Tổng hợp nguyên trên cả giá dịch vụ và giao dịch. Tỷ lệ dùng số thập phân. |
| ADR-004 | Loại trừ giao giờ bằng GiST | Hai lịch có giờ bắt đầu khác nhau vẫn có thể giao nhau. Khóa theo chuyên viên trong 002 giảm nguy cơ deadlock, đổi lại các giao dịch cùng chuyên viên phải chờ nhau. |
| ADR-005 | FK ghép với chi nhánh | Ràng buộc chuyên viên với lịch và lịch với sổ cái, lịch sử. Cột chi nhánh lặp lại được kiểm soát bằng FK. |
| ADR-006 | Xác định quyền qua hồ sơ nhân sự | RLS tra cứu theo danh tính Auth. 002 giới hạn chỉnh sửa trực tiếp trên lịch ở cột ghi chú. |
| ADR-007 | Bắt buộc cọc trước khi tất toán | Từ 003, bút toán cuối yêu cầu trạng thái deposit_paid và phải thu đúng số dư. Có thể hủy trước khi cọc. |
| ADR-008 | Giữ nguyên thời gian gốc trong lịch sử | View đối chiếu giao dịch cọc cung cấp mốc nghiệp vụ. Dữ liệu gốc vẫn có 5.253 mốc đi lùi. |

[Hồ sơ thiết kế](../DB_ARCHITECTURE.md) mô tả cơ chế thực thi và số liệu liên quan.

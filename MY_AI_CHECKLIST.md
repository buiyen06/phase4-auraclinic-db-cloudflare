# MY AI CHECKLIST – AuraClinic Phase 4

**Sinh viên:** Bùi Thị Yến

1. Kiểm tra cấu trúc cơ sở dữ liệu do AI xây dựng, bao gồm các bảng, khóa chính, khóa ngoại và ràng buộc toàn vẹn dữ liệu.
2. Kiểm tra cơ chế chống trùng lịch hẹn ở cấp PostgreSQL, bảo đảm khi có 20 yêu cầu đặt lịch đồng thời thì chỉ một yêu cầu thành công.
3. Kiểm tra cơ chế lưu giá tại thời điểm đặt lịch, bảo đảm việc thay đổi giá dịch vụ không ảnh hưởng đến lịch hẹn cũ.
4. Kiểm tra phân quyền RLS, bảo đảm quản lý chi nhánh không được truy cập dữ liệu trái phép của chi nhánh khác.
5. Kiểm tra quy trình đặt cọc, tất toán, hủy lịch và hoàn tiền, bảo đảm lịch sử giao dịch được lưu đầy đủ.
6. Đối chiếu các chỉ số thực thu, hiệu suất chuyên viên và tỷ lệ khách hàng quay lại với dữ liệu trong Supabase.
7. Kiểm tra website triển khai trên Cloudflare Workers, mã nguồn trên GitHub và việc bảo mật thông tin kết nối trước khi bàn giao.

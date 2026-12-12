# Rủi ro và giới hạn kiểm định

| Vấn đề | Ảnh hưởng | Phương án đề xuất |
|---|---|---|
| Chưa có nhật ký chạy 001 trên Supabase Free mới, trang 4 | Dùng lại extension có thể che khuất lỗi khởi tạo | Xác minh riêng trên môi trường mới được phép sử dụng, giữ đầu ra đã loại thông tin nhạy cảm. |
| Chuyển thẳng từ booked sang completed, trang 2–3 | Có thể khác yêu cầu bắt buộc cọc | Chốt quy tắc với Mentor. Nếu yêu cầu cọc bắt buộc, đánh giá tác động lên seed, trigger và kiểm thử trước khi sửa. |
| Cùng khách đến chi nhánh mới, trang 2 | Quản lý không được gắn khách đã tồn tại nhưng chưa có lịch tại chi nhánh của mình | Xác minh quy trình tiếp nhận qua luồng công khai hoặc HQ, tránh mở quyền tra cứu toàn chuỗi. |
| Mốc cọc của dữ liệu nhập cũ | Sắp xếp trực tiếp theo changed_at có thể đảo thứ tự | Dùng effective_at trong status_timeline cho thời gian nghiệp vụ và giữ id để phân định thứ tự. |
| Tổng tiền và thời lượng lặp lại trên lịch | Ghi ngoài RPC bằng quyền đặc biệt có thể thiếu chi tiết | Đối soát theo từng lịch sau nhập dữ liệu. |
| Thử sửa lịch khác chi nhánh bằng giá trị ghi chú cũ | So sánh trước và sau riêng lẻ chưa chứng minh câu lệnh bị chặn | Dựa thêm vào phản hồi 0 dòng hoặc lỗi quyền của bài 4. Có thể bổ sung giá trị phân biệt trong giao dịch hoàn tác ở đợt kiểm thử sau. |
| Phép đo trên tập ổn định | Bảng thường xuyên ghi có thể cần nhiều heap fetches | Đo bổ sung khi có yêu cầu tải khác. Không suy rộng mốc 25 ms sang thời gian mạng. |
| Báo cáo Markdown được sinh lại bởi script | Chạy lại có thể ghi đè phần biên tập | Bảo toàn phiên bản gắn với thời điểm đo và so sánh các dòng số liệu trước khi phát hành. |

Các biện pháp đề xuất chưa thực hiện trong đợt chuẩn hóa tài liệu. [Ma trận](REQUIREMENTS.md) ghi riêng những vấn đề tác động trực tiếp đến nghiệm thu.

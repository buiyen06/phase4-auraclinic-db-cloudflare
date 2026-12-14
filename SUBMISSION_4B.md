# AuraClinic · Bàn giao Phase 4B

- [Mã nguồn trên GitHub](https://github.com/buiyen06/phase4-auraclinic-db-cloudflare)
- [Ứng dụng Cloudflare Workers](https://auraclinic.auraclinic-buiyen06.workers.dev) · đường dẫn quản trị `/admin`
- Hai tài khoản Supabase Auth dành cho kiểm thử gồm quản lý Quận 1 (`branch_manager`) và quản trị toàn chuỗi (`hq_admin`). Thông tin đăng nhập được bàn giao riêng.

## Phạm vi xác minh

| Yêu cầu | Kết quả và bằng chứng |
|---|---|
| Nhận xét 4A, trang 1–2 | [Migration 004](supabase/migrations/004_cross_branch_booking.sql) tách quyền tiếp nhận khỏi quyền đọc hồ sơ. [7 bài kiểm thử](docs/pytest_results.txt) đạt trên Supabase. Đã loại thư mục nội bộ và cache Python khỏi Git. |
| Đề Phase 4, trang 6, hạ tầng | [React](web/main.jsx), [Hono](worker/index.js) và [cấu hình Workers](wrangler.jsonc). Hai biến URL và khóa công khai của Supabase được cấu hình qua Wrangler Secrets. Worker chuyển JWT từ cookie HttpOnly sang PostgREST. Phiên hết hạn yêu cầu đăng nhập lại. |
| Trang 6, đặt lịch | Chrome 390×844 đặt lịch thành công. Tab máy tính giữ cùng khung giờ nhận thông báo trùng. Kiểm thử API kiểm tra tổng tiền và thời lượng của hai dịch vụ. |
| Trang 6, quản trị | Quản lý Quận 1 chỉ thấy một chi nhánh. Truy vấn lịch Hà Nội trả về danh sách rỗng và yêu cầu báo cáo Hà Nội bị từ chối với HTTP 403. HQ có bộ lọc ba chi nhánh và quyền cập nhật giá. |
| Trang 6, giao dịch | Live ghi nhận cọc 10.000 đồng, hủy và hoàn đủ. Thực thu không đổi sau hoàn. Đã tất toán trên Chrome và đối chiếu hai bút toán trên Supabase, xem kết quả bên dưới. |
| Trang 6, báo cáo | Ba RPC chạy song song. Năm lần gọi API trên bản triển khai ngày 13/12/2026 mất 117–173 ms mỗi lần, gồm thời gian mạng đến máy kiểm thử. Đây là thời gian phản hồi API, không bao gồm vẽ giao diện. |
| Trang 7, đồng thời | [Kết quả Live](docs/worker_live.txt) ghi nhận 1 lịch thành công, 19 xung đột và đặt lại được sau khi hủy. |
| Nhận xét 4A, trang 2–3 | Bốn tình huống đã được kiểm tra trên website và API. Video nghiệm thu và checklist cá nhân được nộp riêng theo yêu cầu Mentor. |

Trên Chrome 390×844, quản lý Quận 1 tra mã lịch Hà Nội nhận 0 dòng, sau đó tạo lịch tại quầy `AC-20261213-010058` cho cùng số điện thoại. Giao diện ẩn hồ sơ gốc. Lịch thử đã hủy. Một lần đo từ thao tác mở Báo cáo đến khi bảng xếp hạng xuất hiện mất 229 ms.

## Đối chiếu nghiệp vụ

Trước lần kiểm thử tất toán, bộ lọc từ 01/01 đến 31/12/2026 theo giờ Việt Nam trả về thực thu toàn chuỗi 5.349.290.000 đồng và tỷ lệ quay lại 66,45%. Quận 1 ghi nhận 2.294.720.000 đồng và 63,08% trên cả hai vai trò. Bảng chuyên viên toàn chuỗi trả về 10 vị trí đầu.

Lịch thử `AC-20261213-010035` giữ giá 600.000 đồng khi HQ tăng giá danh mục thêm 1.000 đồng. Giá đã được khôi phục. Để tái hiện xung đột, mở hai tab cùng chọn một giờ trống trước khi xác nhận lần lượt. Với tình huống xuyên chi nhánh, HQ có thể tra lịch giả lập Hà Nội `AC-20260310-003688`. Quản lý Quận 1 dùng số điện thoại từ hồ sơ này ở mục Đặt tại quầy và chỉ thấy lịch thuộc Quận 1.

## Tất toán trên website Live ngày 13/12/2026

Quản lý Quận 1 tạo lịch thử `AC-20261213-010059` tại quầy trên Chrome 390×844. Kiểm thử dùng bộ lọc báo cáo năm 2026.

| Thao tác | Kết quả quan sát |
|---|---|
| Thu cọc bằng tiền mặt | HTTP 200, thực thu 100.000 đồng trên tổng 600.000 đồng. |
| Chọn Hoàn tất thanh toán | Ô số dư chỉ đọc hiển thị 500.000 đồng. Xác nhận thu tiền mặt trả về HTTP 200. |
| Tải lại và tìm bằng mã lịch | Trạng thái Hoàn tất, thực thu 600.000 đồng, không còn nút thu tiền hoặc hủy. |
| Đối chiếu PostgreSQL | `payment_transactions` có đúng hai dòng, `deposit` 100.000 đồng và `final_payment` 500.000 đồng. `status_history` ghi `booked → deposit_paid → completed`. |

Thời điểm hoàn tất trên Supabase là 07:19:02 giờ Việt Nam. Sổ cái giữ giao dịch mô phỏng này. Thực thu Quận 1 tăng từ 2.294.720.000 lên 2.295.320.000 đồng. Số tiền hoàn giữ nguyên 57.950.000 đồng. Tỷ lệ quay lại tại Quận 1 là 832/1.320 (63,03%). Sau tất toán, HQ ghi nhận 5.349.890.000 đồng toàn chuỗi và 1.834/2.761 khách quay lại (66,43%).

## Điều kiện chạy kiểm thử

[Kiểm thử Worker](scripts/test_worker.py) dùng tài khoản sandbox và kết nối đối soát từ cấu hình cục bộ. Đích Live cần trùng với biến `AURACLINIC_TRUSTED_ORIGIN` và đối số URL. Kiểm thử tạo lịch thật trên dữ liệu mô phỏng, đổi giá tạm thời rồi khôi phục, hủy lịch thử và giữ lịch sử giao dịch. Chỉ chạy trong thời gian dành cho kiểm thử, tránh thay đổi giá đồng thời.

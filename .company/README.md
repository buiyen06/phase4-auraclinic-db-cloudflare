# Nhật ký bàn giao cũ của Phase 4A

Các tệp còn lại trong thư mục này ghi lại quá trình phát triển đến commit `1dd8f10`. Xem [README hiện hành](../README.md) và [hồ sơ bảo vệ](../DB_ARCHITECTURE.md) để đối chiếu yêu cầu và bằng chứng của đợt kiểm định mới.

| Tài liệu cũ | Điều cần lưu ý khi đọc |
| --- | --- |
| `PROJECT_PLAN.md`, `REQUIREMENTS.md`, `TASK_BOARD.md` | Các mốc cập nhật khác nhau. Một số việc còn ghi TODO hoặc IN_PROGRESS trong kế hoạch dù bảng công việc đã ghi DONE. |
| `HANDOVER_REPORT.md`, `ACCEPTANCE_CHECKLIST.md` | Kết luận 16/16 chỉ phản ánh đợt tự đánh giá trước. Số lượng ràng buộc, chính sách và chỉ mục cần đối chiếu lại sau khi áp dụng đủ [các migration](../supabase/migrations/). |
| `TEST_REPORT.md`, `SECURITY_REPORT.md` | Bộ kiểm thử cũ bắt ngoại lệ quá rộng, có thể bỏ qua cả lỗi kiểm tra quyền. Bảy lịch năm 2027 được nhắc đến là dữ liệu thử cũ. Các bài kiểm thử mới về đặt lịch, giá và sổ cái chạy trong schema riêng trên Supabase. Xem [mã kiểm thử](../scripts/test_db_integrity.py) và [kết quả](../docs/pytest_results.txt). |
| `PERFORMANCE_REPORT.md` | Các số đo tại Quận 1 trong quý III/2026 chỉ áp dụng cho lần đo đó. Kiểm tra điều kiện lọc, số dòng và kế hoạch thực thi trong [bản trước](../docs/explain_before.txt) và [bản sau](../docs/explain_after.txt). |

Trạng thái nghiệm thu nội bộ trong các báo cáo cũ không xác nhận Mentor đã duyệt Phase 4A.

# TEST REPORT — PHASE 4A (QA & DATABASE TESTING)

**Trạng thái tổng thể:** `ALL PASSED (5/5 PASS, 0 FAIL, 0 SKIP)`  
**Thời điểm chạy thật:** `2026-12-12 03:17 (Asia/Ho_Chi_Minh)` trên Supabase project `AuraClinic` (`pfxnkgtchtnglqborrzx`)  
**Log gốc:** [`docs/pytest_results.txt`](../docs/pytest_results.txt)

| Test ID | Hàm kiểm thử (`scripts/test_db_integrity.py`) | Kết quả | Thời gian / Bằng chứng |
|---|---|---|---|
| `TEST-01` | `test_01_concurrency_overlap_exclusion_and_cancellation_release` | **PASSED** | 5 luồng đồng thời qua `Barrier` -> đúng 1 thắng, 4 lỗi `23P01` (`excl_appointments_no_overlap`); liền kề OK; khác chuyên viên cùng giờ OK; hủy lịch & đặt lại thành công. |
| `TEST-02` | `test_02_historical_snapshot_and_soft_delete` | **PASSED** | Dịch vụ `450.000đ / 60p` -> tăng danh mục lên `600.000đ / 90p` -> lịch cũ & báo cáo cũ giữ nguyên `450.000đ / 60p`, lịch mới lấy `600.000đ / 90p`; chặn sửa snapshot (`42501`); Soft Delete chặn đặt mới & `DELETE services` bị `ForeignKeyViolation`. |
| `TEST-03` | `test_03_anti_delete_immutable_ledger_and_over_refund_guard` | **PASSED** | `DELETE`, `UPDATE`, `TRUNCATE` trên `payment_transactions` & `status_history` đều bị từ chối `42501`; bản ghi giữ nguyên; chặn hoàn tiền vượt mức & chặn race condition 2 luồng hoàn tiền song song. |
| `TEST-04` | `test_04_multi_branch_rls_real_jwt` | **PASSED** | JWT thật của `branch_manager` Q1: thấy Q1, query Cầu Giấy/Hải Châu trả `0` dòng, `UPDATE` Hà Nội không sửa dòng nào, chặn sửa `role`/`branch_id`, chặn sửa `total_amount`/`customer_id`, chặn `INSERT` trực tiếp & chặn RPC chi nhánh khác; `anon` bị chặn bảng nhạy cảm; `hq_admin` xem đủ 3 chi nhánh. |
| `TEST-05` | `test_05_rpc_reporting_accuracy_and_timezone_boundary` | **PASSED** | Đối chiếu độc lập Python `int`/`Decimal` khớp 100% (sai lệch `0`) cả Thực thu ròng, Repeat Rate và biên ngày `Asia/Ho_Chi_Minh`. |

**Ghi chú ảnh hưởng dữ liệu:** Các bài test tạo 7 bản ghi fixture ở năm `2027` (6 `cancelled`, 1 `completed`) để không lẫn vào bộ dữ liệu 10.000 lịch năm `2026`.

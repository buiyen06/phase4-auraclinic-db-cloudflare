# Ma trận đối chiếu yêu cầu Phase 4A

Nguồn là PDF *Phase 4 — Thiết Kế Database Thực Chiến (Supabase) & Triển Khai Cloudflare Workers*, 7 trang. Trang 1 và 3 xác định thứ tự hai chặng, trang 2–3 mô tả nghiệp vụ, trang 4–5 quy định đầu ra và trang 6 quy định nộp bài. Phần 4B từ trang 6 và trang 7 nằm ngoài phạm vi.

Bảng tách yêu cầu thành 40 tiêu chí kiểm tra, gộp các ý lặp giữa phần nghiệp vụ và kỹ thuật. Số lượng tiêu chí dùng để theo dõi mức độ đáp ứng. Bằng chứng nền thuộc [f6a5ab0][g]. Quy tắc cọc và kiểm thử hồi quy được cập nhật theo 003. Kết quả là **37 PASS, 0 PARTIAL, 0 FAIL, 3 NOT VERIFIED**.

- **PASS** có triển khai và bằng chứng phù hợp với phạm vi nêu trong dòng.
- **PARTIAL** đã triển khai nhưng còn khác biệt cần quyết định.
- **FAIL** chưa đáp ứng yêu cầu.
- **NOT VERIFIED** chưa đủ bằng chứng để kết luận.

| Yêu cầu trong PDF | File hoặc bằng chứng tương ứng | Trạng thái | Nội dung còn thiếu |
|---|---|---|---|
| 01 · Tr. 1, 3–4 · Giới hạn ở Database Engineering, chưa triển khai ứng dụng | [Cây tệp](../README.md) và phạm vi trong [kiến trúc][a] | PASS | — |
| 02 · Tr. 4 · Repository riêng, tên chữ thường không dấu | [Repository][g] trên nhánh `main` | PASS | — |
| 03 · Tr. 4 · Migration đúng đường dẫn, chạy nguyên bản trên Supabase Free mới | [001][m1] được [kiểm tra riêng](../docs/phase4a_verification.txt) trong schema trống, dùng lại Auth và extension. | NOT VERIFIED | Thiếu lần chạy nguyên bản trên dự án Free mới. Bản cài cũ khác năm vị trí NULLIF. |
| 04 · Tr. 2, 4 · Tối thiểu 6–8 bảng và phân tách theo nghiệp vụ | [Từ điển][d] và [ERD][a] có 10 bảng, trong đó có bảng nối. Mục 5 nêu rõ phần dư thừa có kiểm soát. | PASS | — |
| 05 · Tr. 4 · PK, FK, CHECK, BIGINT/UUID, TIMESTAMPTZ và tiền nguyên | [001][m1], [từ điển][d]. Tiền lưu bằng `BIGINT`. | PASS | — |
| 06 · Tr. 2, 4 · Ba chi nhánh, khoảng 15 chuyên viên, giờ và trạng thái làm việc | [Seed][s], [số lượng][v], `practitioners` và `create_public_booking` trong [002][m2]. | PASS | — |
| 07 · Tr. 2, 4 · Khoảng 18 dịch vụ có đơn giá và thời lượng | [Seed][s] tạo 18 dịch vụ. [Tổng hiện hành][v] là 19 kể cả dữ liệu thử. | PASS | — |
| 08 · Tr. 2 · Giữ giá, thời lượng khi thay giá hoặc ngừng bán, chặn xóa vật lý | [001][m1] có FK RESTRICT và snapshot. [Bài 2][t] kiểm tra cả ngừng bán và xóa. | PASS | — |
| 09 · Tr. 2 · Một lịch có nhiều dịch vụ nối tiếp, một chuyên viên và một chi nhánh | [Từ điển][d], [RPC][m2] và [đối chiếu tổng chi tiết][v]. | PASS | — |
| 10 · Tr. 2, 4 · Chặn giao khoảng giờ của lịch chưa hủy tại PostgreSQL | `excl_appointments_no_overlap` trong [001][m1] và [bài 1][t]. | PASS | — |
| 11 · Tr. 2 · Hồ sơ theo số điện thoại Việt Nam 10 số dùng chung toàn chuỗi | [001][m1] chuẩn hóa và đặt UNIQUE. [Kiểm tra dữ liệu][v] có 299 khách nhiều chi nhánh. | PASS | — |
| 12 · Tr. 2 · Dữ liệu hỗ trợ tính chi tiêu tích lũy và số lần đến khám | [Kiến trúc][a], mục 5. `customer_id` liên kết lịch và giao dịch. PDF không liệt kê LTV trong ba RPC bắt buộc. | PASS | — |
| 13 · Tr. 2–3 · Chuyển trạng thái chặt chẽ qua cọc, hoàn thành hoặc hủy | [003](../supabase/migrations/003_require_deposit_before_completion.sql), [bài 6][t] và [kiểm tra RPC trên Supabase](../docs/phase4a_verification.txt). | PASS | Quy tắc áp dụng cho giao dịch mới. Giữ nguyên 2.506 lần chuyển thẳng trong nhật ký cũ. |
| 14 · Tr. 3 · Cọc một phần, thanh toán cuối, hoàn một phần hoặc toàn bộ | [Sổ cái][m1], [hai RPC ghi tiền][m2], [kiểm tra hoàn vượt số dư][v]. | PASS | — |
| 15 · Tr. 3–4 · Chỉ thêm bút toán, trigger chặn DELETE và TRUNCATE ở cả hai bảng | `trg_prevent_ledger_mutation` trong [001][m1] và [bài 3][t]. | PASS | — |
| 16 · Tr. 3–4 · Supabase Auth và hai vai trò nội bộ | [Hồ sơ nhân sự][d], [đăng nhập JWT trong bài 4][t], [pytest][p]. | PASS | — |
| 17 · Tr. 3 · HQ đọc được mọi chi nhánh và số liệu toàn chuỗi | [Bài 4][t] và [KPI][k] qua JWT của HQ. | PASS | — |
| 18 · Tr. 3–4 · Quản lý chỉ đọc và cập nhật lịch thuộc chi nhánh | [RLS][m1], [quyền sửa notes][m2], [bài 4][t]. Thay đổi trạng thái đi qua RPC. | PASS | — |
| 19 · Tr. 3–4 · Khách vãng lai không đọc trực tiếp lịch và số điện thoại khách | [Quyền bảng][m1] và [bài 4][t]. | PASS | — |
| 20 · Tr. 3–4 · Báo cáo SQL theo chi nhánh và kỳ Việt Nam | [Ba hàm][m1] với `Asia/Ho_Chi_Minh`. [28 phạm vi cho mỗi KPI][k]. | PASS | — |
| 21 · Tr. 3 · Thực thu ròng từ giao dịch | [KPI 1][k] đối chiếu cả cọc, thu cuối và hoàn. | PASS | — |
| 22 · Tr. 3 · Xếp hạng chuyên viên theo doanh thu và số ca hoàn thành | [KPI 2][k] đối chiếu thứ hạng và doanh thu snapshot. | PASS | — |
| 23 · Tr. 3 · Tỷ lệ khách có từ hai lịch hoàn thành | [KPI 3][k] kiểm tra kỳ có dữ liệu và kỳ mẫu số bằng 0. | PASS | — |
| 24 · Tr. 4 · Index phục vụ FK, truy vấn ghép và lọc có điều kiện | [001][m1] và [002][m2] có index trên các đường truy vấn lịch, dịch vụ, sổ cái và báo cáo. | PASS | — |
| 25 · Tr. 3, 5 · Thời gian thực thi dưới 25 ms trên 10.000 lịch | [Trước][b], [sau][e], [phương pháp][perf]. Phạm vi đo là Quận 1 quý III/2026. | PASS | — |
| 26 · Tr. 4 · Seed có phân phối, 3.000 khách, 10.000 lịch, chi tiết và giao dịch | [Script][s], [số liệu][v] và [mẫu đo][b] với 14.016 giao dịch thuộc tập seed. | PASS | — |
| 27 · Tr. 4 · Test 1 · Năm luồng, hai khung giao nhau, hủy rồi đặt lại | [Bài 1][t] kiểm tra 1 thành công, 4 lỗi `23P01` đúng tên constraint và đặt lại. [Kết quả][p]. | PASS | — |
| 28 · Tr. 5 · Test 2 · Đổi 450.000 thành 600.000 đồng, tổng và báo cáo cũ giữ nguyên | [Bài 2][t] so sánh trước và sau cả hai báo cáo với 450.000 đồng. [Kết quả][p]. | PASS | — |
| 29 · Tr. 5 · Test 3 · PostgreSQL từ chối xóa một bút toán | [Bài 3][t] kiểm tra `42501`. [Kết quả][p]. | PASS | — |
| 30 · Tr. 5 · Test 4 · JWT Quận 1, không thấy hai chi nhánh khác, không sửa được lịch Hà Nội | [Bài 4][t] đọc và thử cập nhật qua PostgREST, kiểm tra lại bản ghi. [Kết quả][p]. | PASS | — |
| 31 · Tr. 5 · Test 5 · Tính độc lập thực thu, sai lệch bằng 0 | [Bài 5][t], [pytest][p], [Python đối chứng][py] và [kết quả][k]. | PASS | — |
| 32 · Tr. 5 · ERD Mermaid có PK, FK và quan hệ 1–N, N–N | [Mục 4][a] thể hiện 10 bảng, khóa Auth và bảng nối. | PASS | — |
| 33 · Tr. 5 · Bảo vệ 1 · Dữ liệu lịch sử và sai số khi JOIN giá hiện hành | [Mục 11.1][a], chênh 150.000 đồng và 30 phút. | PASS | — |
| 34 · Tr. 5 · Bảo vệ 2 · Giới hạn của UNIQUE và SELECT khi đặt đồng thời | [Mục 7 và 11.2][a], hai khoảng giao nhau 30 phút. | PASS | — |
| 35 · Tr. 5 · Bảo vệ 3 · Sổ cái, trigger và nguồn branch_id của RLS | [Mục 8, 9 và 11.3][a] lần theo `auth.uid()` tới `staff_profiles`. | PASS | — |
| 36 · Tr. 5 · Bảo vệ 4 · EXPLAIN nguyên văn, kiểu quét, buffers và thời gian | [Mục 11.4][a] trích lần 1 từ [trước][b] và [sau][e]. | PASS | — |
| 37 · Tr. 5 · Tác giả trực tiếp trình bày bốn quyết định thiết kế | [Mục 11][a] là bản phân tích kỹ thuật. | NOT VERIFIED | Chưa có xác nhận của tác giả về phần giải trình cá nhân. |
| 38 · Tr. 5 · Ảnh Supabase Schema Visualizer hoặc Table Editor | [Ảnh gốc][img] thể hiện 10 bảng và project AuraClinic. | PASS | — |
| 39 · Tr. 6 · Push đủ ba nhóm sản phẩm lên GitHub | [Bản đã công bố][g] gồm SQL, Python và hồ sơ thiết kế kèm bằng chứng. | PASS | — |
| 40 · Tr. 6 · Gửi đường dẫn repository cho Mentor | [Đường dẫn nộp bài](https://github.com/buiyen06/phase4-auraclinic-db-cloudflare) | NOT VERIFIED | Chưa có xác nhận gửi đường dẫn. |

## Giới hạn của kết luận

Không xác định được chức năng bắt buộc nào hoàn toàn vắng mặt trong phạm vi đã đọc. Bằng chứng cài mới, tác giả phần giải trình và việc gửi bài là ba vấn đề độc lập. Số liệu kiểm thử không thay thế các xác nhận này. [Sổ rủi ro](RISK_REGISTER.md) phân biệt các đề xuất kỹ thuật với điều kiện ghi trong PDF.

[a]: ../DB_ARCHITECTURE.md
[d]: ../docs/DATA_DICTIONARY.md
[m1]: ../supabase/migrations/001_auraclinic_schema.sql
[m2]: ../supabase/migrations/002_booking_and_ledger_integrity.sql
[i]: ../scripts/isolated.py
[s]: ../scripts/seed_10k.py
[t]: ../scripts/test_db_integrity.py
[py]: ../scripts/verify_kpis.py
[perf]: ../scripts/benchmark_queries.py
[v]: ../docs/seed_summary.md
[k]: ../docs/KPI_VERIFICATION.md
[p]: ../docs/pytest_results.txt
[b]: ../docs/explain_before.txt
[e]: ../docs/explain_after.txt
[img]: ../docs/db_schema_proof.png
[g]: https://github.com/buiyen06/phase4-auraclinic-db-cloudflare/tree/f6a5ab076cf7bb17e1445ed8360031cb9f2006a7

# TASK BOARD — PHASE 4A (28 TASKS)

Quy ước trạng thái: `TODO` | `IN_PROGRESS` | `IN_REVIEW` | `TESTING` | `FAILED` | `BLOCKED` | `DONE`

| Task ID | Tên nhiệm vụ | Phòng ban | Phụ thuộc | File triển khai | Bằng chứng thực tế | Trạng thái |
|---|---|---|---|---|---|---|
| `TASK A01` | Kiểm tra môi trường Windows & CLI (`git`, `python`, `gh`, `supabase`) | Phòng 8 — DevOps | - | - | `git 2.47.0`, `py 3.13.0`, `gh 2.106.1`, `supabase 3.6.0` | `DONE` |
| `TASK A02` | Tạo `.venv`, cài thư viện Python, `requirements.txt`, `.gitignore`, `.env.example` | Phòng 8 — DevOps | A01 | `.gitignore`, `.env.example`, `requirements.txt` | `MOVED VENV OK` + `PY_COMPILE=0` | `DONE` |
| `TASK A03` | Phân tích toàn bộ PDF Phase 4 & lập Requirement Traceability Matrix | Phòng 1 — BA | - | `.company/REQUIREMENTS.md` | RTM đối chiếu 16 yêu cầu PDF + 1 bổ sung | `DONE` |
| `TASK A04` | Khởi tạo Git repository & cấu trúc thư mục `phase4-auraclinic-db-cloudflare` | Phòng 8 — DevOps | A01 | `supabase/`, `scripts/`, `docs/`, `.company/` | `git init -b main` thành công | `DONE` |
| `TASK A05` | Thiết kế kiến trúc Database chuẩn hóa 10 bảng & ERD | Phòng 2 — DB Arch | A03 | `001_auraclinic_schema.sql`, `DB_ARCHITECTURE.md` | 10 bảng `public` chạy thật trên PG 17 | `DONE` |
| `TASK A06` | Nghiệp vụ đa chi nhánh & ràng buộc chuyên viên cố định chi nhánh | Phòng 2 — DB Arch | A05 | `001_auraclinic_schema.sql` (`branches`, `practitioners`) | `verify_data.py` `0` lỗi gán sai chi nhánh | `DONE` |
| `TASK A07` | Thiết kế Snapshot giá/thời lượng & Soft Delete dịch vụ | Phòng 2 — DB Arch | A05 | `001_auraclinic_schema.sql` (`services`, `appointment_items`) | `pytest` Test 2 **PASSED** | `DONE` |
| `TASK A08` | Chống đặt trùng lịch bằng `btree_gist` + `tstzrange` + Exclusion Constraint | Phòng 2 — DB Arch | A05 | `001_auraclinic_schema.sql` (`excl_appointments_no_overlap`) | `pytest` Test 1 **PASSED** (`23P01`) | `DONE` |
| `TASK A09` | Chuẩn hóa SĐT Việt Nam 10 số & hồ sơ khách hàng xuyên chi nhánh | Phòng 2 — DB Arch | A05 | `001_auraclinic_schema.sql` (`customers`, `normalize_vn_phone`) | `verify_data.py`: `0` trùng/sai định dạng (3.000 khách, 299 đa chi nhánh) | `DONE` |
| `TASK A10` | Thiết kế State Machine trạng thái lịch hẹn & `status_history` | Phòng 2 — DB Arch | A05 | `001_auraclinic_schema.sql` (`trg_appointments_state_machine`) | `verify_data.py` `0` sai trạng thái + `status_history` 24.450 dòng | `DONE` |
| `TASK A11` | Thiết kế Payment Ledger append-only & Trigger chống `UPDATE`/`DELETE`/`TRUNCATE` | Phòng 2 & 5 | A05 | `001_auraclinic_schema.sql` (`payment_transactions`) | `pytest` Test 3 **PASSED** (`42501`) | `DONE` |
| `TASK A12` | Thiết kế Supabase Auth & RLS đa vai trò (`anon`, `branch_manager`, `hq_admin`) | Phòng 5 — Security | A05 | `001_auraclinic_schema.sql` (`staff_profiles`, `private.*`) | `pytest` Test 4 **PASSED** + `supabase db advisors` sạch | `DONE` |
| `TASK A13` | Tạo Supabase Free project mới tên `AuraClinic` (Singapore) & cấu hình `.env` | Phòng 8 — DevOps | A01, A05 | `.env` (local only) | `ref: pfxnkgtchtnglqborrzx`, `ACTIVE_HEALTHY`, Session Pooler SSL | `DONE` |
| `TASK A14` | Hoàn thiện & chạy sạch `supabase/migrations/001_auraclinic_schema.sql` | Phòng 2 & 8 | A05–A13 | `supabase/migrations/001_auraclinic_schema.sql` | `Finished supabase db push` + 22 hàm đồng bộ | `DONE` |
| `TASK A15` | Viết & chạy `scripts/seed_10k.py` (3 chi nhánh, 15 CV, 18 DV, 3k khách, 10k lịch) | Phòng 3 — DE | A14 | `scripts/seed_10k.py` | Chạy thành công trong 34s (10.000 lịch hẹn thật) | `DONE` |
| `TASK A16` | Viết & chạy `scripts/verify_data.py` + xuất `docs/seed_summary.md` | Phòng 3 — DE | A15 | `scripts/verify_data.py`, `docs/seed_summary.md` | 13/13 checks PASS (`0` bất thường) | `DONE` |
| `TASK A17` | Xây dựng 3 PostgreSQL Reporting RPC (`Asia/Ho_Chi_Minh`) | Phòng 4 — Analytics | A14 | `001_auraclinic_schema.sql` (`rpc_*`) | Đã kiểm chứng qua JWT `hq_admin` & `branch_manager` | `DONE` |
| `TASK A18` | Viết & chạy `scripts/verify_kpis.py` đối chiếu độc lập + `docs/KPI_VERIFICATION.md` | Phòng 4 — Analytics | A15, A17 | `scripts/verify_kpis.py`, `docs/KPI_VERIFICATION.md` | `mismatches=0` trên 6 kịch bản × 3 KPI | `DONE` |
| `TASK A19` | Viết & chạy 5 bài pytest thật (`scripts/test_db_integrity.py`) -> `docs/pytest_results.txt` | Phòng 6 — QA | A14, A15 | `scripts/test_db_integrity.py`, `docs/pytest_results.txt` | `5 passed, 0 failed, 0 skipped in 20.32s` | `DONE` |
| `TASK A20` | Tối ưu Index & chạy `scripts/benchmark_queries.py` (`EXPLAIN ANALYZE` < 25ms) | Phòng 7 — Perf | A15, A17 | `scripts/benchmark_queries.py`, `docs/explain_*.txt` | `0.600ms`, `0.385ms`, `0.524ms` (`Index Only Scan`) | `DONE` |
| `TASK A21` | Viết `docs/DATA_DICTIONARY.md` khớp schema thực tế | Phòng 9 — Docs | A05 | `docs/DATA_DICTIONARY.md` | Khớp 100% 10 bảng trong `001_auraclinic_schema.sql` | `DONE` |
| `TASK A22` | Viết `docs/SQL_PRACTICE.sql` (45 bài) & phần học SQL trong `LEARNING_GUIDE.md` | Phòng 9 — Docs | A05 | `docs/SQL_PRACTICE.sql`, `docs/LEARNING_GUIDE.md` | 45 bài thực hành dùng bảng/cột thật | `DONE` |
| `TASK A23` | Viết chương tự thiết kế Database trong `docs/LEARNING_GUIDE.md` | Phòng 9 — Docs | A05 | `docs/LEARNING_GUIDE.md` | Đã hoàn thành | `DONE` |
| `TASK A24` | Viết chương tự tính KPI từ dữ liệu ví dụ & dữ liệu AuraClinic | Phòng 9 & 4 | A17 | `docs/LEARNING_GUIDE.md` | Đã hoàn thành | `DONE` |
| `TASK A25` | Viết chương giải thích Python từ `seed_10k.py` & `test_db_integrity.py` | Phòng 9 & 3 | A15, A19 | `docs/LEARNING_GUIDE.md` | Đã hoàn thành | `DONE` |
| `TASK A26` | Chuẩn bị `DB_ARCHITECTURE.md` & `docs/DEFENSE_GUIDE.md` (Founder tự diễn đạt) | Phòng 9 & 2 | A19, A20 | `DB_ARCHITECTURE.md`, `docs/DEFENSE_GUIDE.md` | Đã điền ERD & số liệu thật; **chờ Founder tự viết 4 câu trả lời** | `IN_PROGRESS` |
| `TASK A27` | Chụp ảnh bằng chứng Supabase Schema Visualizer/Table Editor (`docs/db_schema_proof.png`) | Phòng 8 & Browser | A14, A15 | `docs/db_schema_proof.png` | Đã chụp ảnh thật từ Schema Visualizer project `AuraClinic` (`buiyen06's Org FREE`, 10 bảng) | `DONE` |
| `TASK A28` | Viết `README.md`, kiểm định bảo mật, Independent Audit & Push GitHub | Phòng 5, 8, 10 | A01–A27 | `README.md`, `.company/*` | Đã cập nhật `README.md` thật; chờ ảnh `A27`, câu trả lời `A26` & xác nhận push GitHub | `IN_PROGRESS` |

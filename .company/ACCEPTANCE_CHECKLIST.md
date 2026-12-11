# INDEPENDENT AUDIT — ACCEPTANCE CHECKLIST (PHASE 4A)

> **Quy tắc:** Không đánh dấu `PASS` nếu chưa có bằng chứng thực thi thực tế.

| Hạng mục | Yêu cầu PDF | File triển khai | Bằng chứng thực tế | Trạng thái |
|---|---|---|---|---|
| 1 | Repository mới `phase4-auraclinic-db-cloudflare` | `.gitignore`, `.env.example`, `requirements.txt` | Đã khởi tạo riêng tại `Downloads\PHASE 4\phase4-auraclinic-db-cloudflare` | `PASS` |
| 2 | Supabase Free project mới `AuraClinic` (khác project cũ) | `.env` (local) | `ref: pfxnkgtchtnglqborrzx`, region `ap-southeast-1`, `ACTIVE_HEALTHY` | `PASS` |
| 3 | Migration `001_auraclinic_schema.sql` chạy sạch trên project mới | `supabase/migrations/001_auraclinic_schema.sql` | `Finished supabase db push` + 14 bug được vá & đồng bộ 22 hàm | `PASS` |
| 4 | Schema chuẩn hóa (10 bảng), tiền `BIGINT` (không `FLOAT`), `TIMESTAMPTZ` | `001_auraclinic_schema.sql` | Đã kiểm chứng trên PostgreSQL 17 (`10` bảng `public`, `60` constraints) | `PASS` |
| 5 | Snapshot giá/thời lượng & Soft Delete dịch vụ (`ON DELETE RESTRICT`) | `001_auraclinic_schema.sql` | `test_02_historical_snapshot_and_soft_delete` **PASSED** | `PASS` |
| 6 | Exclusion Constraint chống đặt trùng lịch (`btree_gist`, `tstzrange '[)'`) | `001_auraclinic_schema.sql` | `test_01_concurrency_overlap_exclusion_and_cancellation_release` **PASSED** (`23P01`) | `PASS` |
| 7 | Khách hàng duy nhất theo SĐT VN 10 số (`normalize_vn_phone`, `UNIQUE`) | `001_auraclinic_schema.sql` | `verify_data.py`: `0` trùng lặp, `0` sai định dạng trên 3.000 khách | `PASS` |
| 8 | State Machine, `status_history` & Payment Ledger append-only (`DELETE`/`TRUNCATE` blocked) | `001_auraclinic_schema.sql` | `test_03` **PASSED** (`42501`) + `verify_data.py` `0` bất thường | `PASS` |
| 9 | Multi-role RLS (`anon`, `branch_manager`, `hq_admin`) dùng JWT thật | `001_auraclinic_schema.sql` | `test_04_multi_branch_rls_real_jwt` **PASSED** + `supabase db advisors` sạch | `PASS` |
| 10 | Seed thật: 3 chi nhánh, ~15 chuyên viên, ~18 dịch vụ, 3.000 khách, 10.000 lịch hẹn | `scripts/seed_10k.py`, `docs/seed_summary.md` | `3`, `15`, `18`, `3,000`, `10,000` (13/13 checks PASS) | `PASS` |
| 11 | 3 Reporting RPCs & Kiểm chứng độc lập (`Asia/Ho_Chi_Minh`) | `scripts/verify_kpis.py`, `docs/KPI_VERIFICATION.md` | `mismatches=0` trên 6 kịch bản × 3 KPI (`5,349,290,000` VNĐ) | `PASS` |
| 12 | 5 bài pytest bắt buộc chạy thật trên Supabase | `scripts/test_db_integrity.py`, `docs/pytest_results.txt` | `5 passed, 0 failed, 0 skipped in 20.32s` | `PASS` |
| 13 | Benchmark `EXPLAIN (ANALYZE, BUFFERS)` trước/sau tối ưu (< 25ms) | `scripts/benchmark_queries.py`, `docs/explain_*.txt` | `0.600 ms`, `0.385 ms`, `0.524 ms` (`Index Only Scan`, `Heap Fetches: 0`) | `PASS` |
| 14 | Ảnh chụp Supabase Schema Visualizer / Table Editor | `docs/db_schema_proof.png` | Đã chụp thật từ `buiyen06's Org FREE / AuraClinic` Schema Visualizer (10 bảng, 0 secrets) | `PASS` |
| 15 | `DB_ARCHITECTURE.md` (ERD + 4 câu hỏi bảo vệ Founder tự viết) | `DB_ARCHITECTURE.md`, `docs/DEFENSE_GUIDE.md` | ERD, bằng chứng thật và 4 câu trả lời tự viết của Founder chính xác 100% | `PASS` |
| 16 | Tài liệu học tập & `README.md` + Không lộ secrets & Push GitHub | `docs/*`, `README.md` | Đã quét secrets (`0` leaks) & đẩy sạch lên `buiyen06/phase4-auraclinic-db-cloudflare` | `PASS` |

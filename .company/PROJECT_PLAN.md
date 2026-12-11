# PROJECT PLAN — PHASE 4A (AURACLINIC DATABASE ENGINEERING)

## Chiến lược triển khai theo giai đoạn

| Giai đoạn | Mục tiêu | Đầu ra chính | Trạng thái |
|---|---|---|---|
| **Phase 1: Foundation & DevOps** | Kiểm tra công cụ, khởi tạo repo sạch, `.venv`, cấu hình Supabase local | `.venv`, `.gitignore`, `.env.example`, `requirements.txt`, `supabase/config.jsonc` | `DONE` |
| **Phase 2: Governance & Architecture** | Phân tích PDF, lập RTM, thiết kế kiến trúc 10 bảng, viết & review SQL migration | `.company/*`, `001_auraclinic_schema.sql`, `DATA_DICTIONARY.md` | `IN_PROGRESS` |
| **Phase 3: Offline Engineering** | Viết sẵn code `seed_10k.py`, `verify_data.py`, `verify_kpis.py`, `test_db_integrity.py`, `benchmark_queries.py` & bộ tài liệu học tập | `scripts/*.py`, `docs/LEARNING_GUIDE.md`, `docs/SQL_PRACTICE.sql`, `docs/DEFENSE_GUIDE.md` | `IN_PROGRESS` |
| **Phase 4: Cloud Provisioning (Founder Gate)** | Tạo Supabase Free project mới tên `AuraClinic` tại Singapore, cấu hình `.env` cục bộ an toàn | Project ref mới & `.env` (không commit) | `BLOCKED` (Chờ Founder xác nhận/tạo project) |
| **Phase 5: Live Execution & QA** | Chạy migration thật, tạo 2 user Auth Sandbox, chạy `seed_10k.py`, `verify_data.py`, `verify_kpis.py`, `pytest` & `benchmark_queries.py` | `docs/seed_summary.md`, `docs/KPI_VERIFICATION.md`, `docs/pytest_results.txt`, `docs/explain_*.txt` | `TODO` |
| **Phase 6: Evidence & Audit** | Chụp `docs/db_schema_proof.png`, cập nhật số liệu thật vào `DB_ARCHITECTURE.md` & `README.md`, Founder viết phần trả lời bảo vệ, Security + Independent Audit | `.company/ACCEPTANCE_CHECKLIST.md`, `.company/SECURITY_REPORT.md` | `TODO` |
| **Phase 7: GitHub Handover** | Xin xác nhận Founder, tạo repo GitHub công khai/riêng tư theo yêu cầu, push & kiểm chứng repo | Link GitHub repo + `HANDOVER_REPORT.md` | `TODO` |

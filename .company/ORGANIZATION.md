# SƠ ĐỒ TỔ CHỨC AURATECH SOLUTIONS (PHASE 4A)

## Ban điều hành
- **CEO (Chief Executive Officer):** Điều phối tổng thể 10 phòng ban, kiểm soát tiến độ, quản trị rủi ro và báo cáo trực tiếp cho Founder Bùi Thị Yến.
- **CTO (Chief Technology Officer):** Thẩm định kiến trúc 10 bảng, kiểm duyệt SQL `001_auraclinic_schema.sql`, Exclusion Constraint, RLS và hiệu năng Index.
- **COO (Chief Operating Officer):** Theo dõi phụ thuộc giữa các task, phát hiện nút thắt (blocker tạo Supabase project mới) và điều phối công việc song song trong lúc chờ.
- **Project Manager:** Quản lý Task Board 28 đầu việc (`TASK A01` – `TASK A28`), Acceptance Criteria và Bug Tracker.

## 10 Phòng ban chuyên môn
| Phòng | Tên phòng ban | Vai trò phụ trách | Nhiệm vụ trọng tâm Phase 4A |
|---|---|---|---|
| 1 | Business Analysis | Senior BA, Process Analyst, PO | Trích xuất 100% yêu cầu từ PDF Phase 4 thành Requirement Traceability Matrix |
| 2 | Database Architecture | Principal DB Architect, PG Engineer, DBA | Thiết kế ERD, 3NF, Snapshot, Soft Delete, Exclusion Constraint, State Machine, Ledger, Migration |
| 3 | Data Engineering | Lead DE, Python Engineer, DQ Engineer | Xây dựng `seed_10k.py` và `verify_data.py`, sinh 10.000 lịch hẹn hợp lệ không tắt constraint |
| 4 | Data Analytics | Senior/Financial/Ops Data Analysts | Thiết kế 3 Reporting RPCs (`Asia/Ho_Chi_Minh`) và kiểm chứng độc lập bằng `verify_kpis.py` |
| 5 | Cybersecurity | Security Architect, Supabase Security Engineer, Auditor | Thiết kế & audit RLS (`anon`, `branch_manager`, `hq_admin`), chống leo thang quyền, quét secrets |
| 6 | QA & Database Testing | QA Manager, DB Tester, Python Automation | Xây dựng & chạy thật 5 bài pytest bắt buộc (`test_db_integrity.py`) trên Supabase |
| 7 | Performance Engineering | PG Performance Engineer, Query Optimizer | Đo `EXPLAIN (ANALYZE, BUFFERS)` trước/sau Index, tối ưu truy vấn báo cáo `< 25ms` |
| 8 | DevOps & Infrastructure | DevOps, GitHub, Supabase Infra Engineers | Kiểm tra Windows CLI, `.venv`, tạo & link Supabase project `AuraClinic`, push GitHub |
| 9 | Technical Docs & Education | Tech Writer, SQL/DE Instructors, Mentor | Viết `DATA_DICTIONARY.md`, `LEARNING_GUIDE.md`, `SQL_PRACTICE.sql`, `DEFENSE_GUIDE.md`, `README.md` |
| 10 | Independent Audit | Independent DB Auditor, Senior Reviewer | Đối chiếu độc lập từng yêu cầu PDF với bằng chứng chạy thật trước bàn giao |

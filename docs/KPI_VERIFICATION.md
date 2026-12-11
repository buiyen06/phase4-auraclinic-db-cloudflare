# AuraClinic Phase 4A — Independent KPI Verification Report

- **Thời điểm đối soát:** `2026-12-12 03:17:03 +0700`
- **Phương thức gọi RPC:** Supabase PostgREST RPC bằng JWT `hq_admin` thật (`rpc_net_revenue`, `rpc_top_practitioners`, `rpc_repeat_customer_rate`).
- **Phương thức tính độc lập:** Python truy xuất dữ liệu gốc từ PostgreSQL và tính bằng `int` / `Decimal` (tuyệt đối không dùng `FLOAT`, không dùng chính RPC làm expected value).

## 1. Đối chiếu KPI 1 — Thực thu ròng (`rpc_net_revenue`)

| Phạm vi | Khoảng ngày (VN) | RPC Net Revenue (VNĐ) | Python Net Revenue (VNĐ) | Tổng thu | Tổng hoàn | Sai lệch | Trạng thái |
|---|---|---:|---:|---:|---:|---:|---|
| Toàn chuỗi — Cả năm 2026 | `2026-01-01`..`2026-12-31` | 5,349,290,000 | 5,349,290,000 | 5,478,990,000 | 129,700,000 | 0 | **PASS** |
| Toàn chuỗi — Quý 3/2026 (sau điều chỉnh giá) | `2026-07-01`..`2026-09-30` | 1,447,260,000 | 1,447,260,000 | 1,470,140,000 | 22,880,000 | 0 | **PASS** |
| Toàn chuỗi — Khoảng không có dữ liệu (2024) | `2024-01-01`..`2024-01-31` | 0 | 0 | 0 | 0 | 0 | **PASS** |
| Chi nhánh Q1_HCM (Quận 1 — TP.HCM) — Cả năm 2026 | `2026-01-01`..`2026-12-31` | 2,294,720,000 | 2,294,720,000 | 2,352,640,000 | 57,920,000 | 0 | **PASS** |
| Chi nhánh CG_HN (Cầu Giấy — Hà Nội) — Cả năm 2026 | `2026-01-01`..`2026-12-31` | 1,776,190,000 | 1,776,190,000 | 1,818,420,000 | 42,230,000 | 0 | **PASS** |
| Chi nhánh HC_DN (Hải Châu — Đà Nẵng) — Cả năm 2026 | `2026-01-01`..`2026-12-31` | 1,278,380,000 | 1,278,380,000 | 1,307,930,000 | 29,550,000 | 0 | **PASS** |

## 2. Đối chiếu KPI 2 — Top chuyên viên (`rpc_top_practitioners`)

| Phạm vi | Số dòng RPC | Khớp hoàn toàn Ranking, Count & Revenue Snapshot | Trạng thái |
|---|---:|---|---|
| Toàn chuỗi — Cả năm 2026 | 10 | 100% Exact Match | **PASS** |
| Toàn chuỗi — Quý 3/2026 (sau điều chỉnh giá) | 10 | 100% Exact Match | **PASS** |
| Toàn chuỗi — Khoảng không có dữ liệu (2024) | 0 | 100% Exact Match | **PASS** |
| Chi nhánh Q1_HCM (Quận 1 — TP.HCM) — Cả năm 2026 | 6 | 100% Exact Match | **PASS** |
| Chi nhánh CG_HN (Cầu Giấy — Hà Nội) — Cả năm 2026 | 5 | 100% Exact Match | **PASS** |
| Chi nhánh HC_DN (Hải Châu — Đà Nẵng) — Cả năm 2026 | 4 | 100% Exact Match | **PASS** |

### Top 5 chuyên viên toàn chuỗi năm 2026 (số liệu thật)

| Hạng | Chuyên viên | Chi nhánh | Số ca hoàn thành | Doanh thu snapshot (VNĐ) |
|---:|---|---|---:|---:|
| 1 | BS. Trần Minh Khang | Quận 1 — TP.HCM | 565 | 403,790,000 |
| 2 | BS. Võ Thanh Hà | Quận 1 — TP.HCM | 568 | 397,460,000 |
| 3 | CV. Đặng Thu Phương | Quận 1 — TP.HCM | 553 | 393,970,000 |
| 4 | CV. Nguyễn Ngọc Thảo | Quận 1 — TP.HCM | 573 | 387,160,000 |
| 5 | CV. Lê Hoàng Nam | Quận 1 — TP.HCM | 531 | 383,970,000 |

## 3. Đối chiếu KPI 3 — Repeat Customer Rate (`rpc_repeat_customer_rate`)

| Phạm vi | Tổng khách (`>=1` ca) | Khách quay lại (`>=2` ca) | RPC Rate (%) | Python Rate (%) | Sai lệch | Trạng thái |
|---|---:|---:|---:|---:|---:|---|
| Toàn chuỗi — Cả năm 2026 | 2,760 | 1,834 | 66.45% | 66.45% | 0.00% | **PASS** |
| Toàn chuỗi — Quý 3/2026 (sau điều chỉnh giá) | 1,268 | 348 | 27.44% | 27.44% | 0.00% | **PASS** |
| Toàn chuỗi — Khoảng không có dữ liệu (2024) | 0 | 0 | 0.00% | 0.00% | 0.00% | **PASS** |
| Chi nhánh Q1_HCM (Quận 1 — TP.HCM) — Cả năm 2026 | 1,319 | 832 | 63.08% | 63.08% | 0.00% | **PASS** |
| Chi nhánh CG_HN (Cầu Giấy — Hà Nội) — Cả năm 2026 | 1,051 | 638 | 60.70% | 60.70% | 0.00% | **PASS** |
| Chi nhánh HC_DN (Hải Châu — Đà Nẵng) — Cả năm 2026 | 787 | 498 | 63.28% | 63.28% | 0.00% | **PASS** |

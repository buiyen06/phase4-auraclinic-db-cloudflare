# PERFORMANCE REPORT — PHASE 4A (PERFORMANCE ENGINEERING)

**Trạng thái:** `PASS (< 25ms TARGET ACHIEVED ON ALL 3 KPI REPORTS)`  
**Tập dữ liệu đo:** 10.000 lịch hẹn năm 2026 (`14.016+` dòng `payment_transactions`, `10.000+` dòng `appointments`), đo 5 lần lặp mỗi truy vấn qua `scripts/benchmark_queries.py`.

## Kết quả đo thực tế (`docs/explain_before.txt` vs `docs/explain_after.txt`)

| Truy vấn báo cáo (Branch Q1, Q3/2026 `Asia/Ho_Chi_Minh`) | Trước tối ưu (No Reporting Indexes) | Sau tối ưu (Covering & Partial Indexes) | Mức cải thiện | Client+Net RTT (SG) |
|---|---|---|---|---|
| **KPI 1: Thực thu ròng** (`payment_transactions`) | `Index Scan` (`idx_payment_transactions_appointment_time`), Filter bỏ `2.083` dòng, Buffers `shared hit=2,830`, Plan `0.145 ms`, **Exec Median `2.393 ms`** (`2.370 ms` cuối) | **`Index Only Scan`** (`idx_pt_branch_transacted_inc`), `Heap Fetches: 0`, Buffers **`shared hit=12`**, Plan `0.179 ms`, **Exec Median `0.600 ms`** | **3.99x nhanh hơn**, giảm **99.58%** buffers | `51.51 ms` |
| **KPI 2: Top chuyên viên** (`appointments` completed) | `Index Scan` (`appointments_id_branch_id_key`), Filter bỏ `3.576` dòng, Buffers `shared hit=2,063`, Plan `0.345 ms`, **Exec Median `2.711 ms`** (`2.673 ms` cuối) | **`Index Only Scan`** (`idx_appointments_completed_branch_start_inc`), `Heap Fetches: 0`, Buffers **`shared hit=20`** (`9` ở `appointments`), Plan `0.432 ms`, **Exec Median `0.385 ms`** | **7.04x nhanh hơn**, giảm **99.03%** buffers | `52.61 ms` |
| **KPI 3: Repeat Customer Rate** (`appointments` completed) | `Index Scan` (`appointments_id_branch_id_key`), Filter bỏ `3.576` dòng, Buffers `shared hit=2,052`, Plan `0.184 ms`, **Exec Median `2.812 ms`** (`2.803 ms` cuối) | **`Index Only Scan`** (`idx_appointments_completed_branch_start_inc`), `Heap Fetches: 0`, Buffers **`shared hit=9`**, Plan `0.250 ms`, **Exec Median `0.524 ms`** | **5.37x nhanh hơn**, giảm **99.56%** buffers | `44.40 ms` |

## Phân tích kỹ thuật
1. **Không ép buộc Planner:** Không tắt `enable_seqscan` và không xóa PK/UNIQUE/Exclusion constraints.
2. **Tác dụng thực sự của Covering & Partial Index:** Nhờ `INCLUDE (...)` và lọc nửa mở `[v_from_ts, v_to_ts)` trực tiếp trên cột `TIMESTAMPTZ` kết hợp `VACUUM ANALYZE`, PostgreSQL thực hiện **`Index Only Scan` với `Heap Fetches: 0`**, không phải chạm vào bảng gốc (heap) nên độ trễ nội tại giảm xuống dưới **`0.6 ms`** (thấp hơn ngưỡng `25 ms` hơn 40 lần).
3. **Phân biệt nội tại DB vs mạng:** Độ trễ từ máy khách Việt Nam đến Supabase Singapore qua Internet (`Client+Network RTT`) khoảng `44–53 ms` là chi phí mạng TCP/SSL, tách biệt hoàn toàn với thời gian xử lý bên trong nhân PostgreSQL (`0.385–0.600 ms`).

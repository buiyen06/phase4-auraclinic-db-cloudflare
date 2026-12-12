# AuraClinic Phase 4A — Seed & Data Integrity Summary

- **Thời điểm kiểm tra thực tế:** `2026-12-12 07:48:42 +0700`
- **Tập lịch năm 2026** gồm 10,000 lịch.
- **Nhật ký gốc** có 5,253 mốc thời gian đi lùi do giờ nhập cọc. Giữ nguyên lịch sử và kiểm tra thời gian nghiệp vụ qua `status_timeline.effective_at`.
- **Tổng số vi phạm trong các kiểm tra bên dưới** là `0`.

## 1. Số lượng bản ghi thực tế từng bảng

| Bảng (`public.*`) | Số bản ghi thực tế |
|---|---:|
| `branches` | 3 |
| `practitioners` | 15 |
| `services` | 19 |
| `service_price_history` | 23 |
| `customers` | 3,007 |
| `appointments` | 10,007 |
| `appointment_items` | 14,556 |
| `payment_transactions` | 14,019 |
| `status_history` | 24,465 |
| `staff_profiles` | 2 |

## 2. Phân phối lịch hẹn theo trạng thái (`appointments.status`)

| Trạng thái | Số lượng | Tỷ lệ |
|---|---:|---:|
| `booked` | 803 | 8.02% |
| `cancelled` | 1,024 | 10.23% |
| `completed` | 7,175 | 71.70% |
| `deposit_paid` | 1,005 | 10.04% |

## 3. Phân phối lịch hẹn theo chi nhánh

| Mã chi nhánh | Tên chi nhánh | Số lịch hẹn |
|---|---|---:|
| `Q1_HCM` | Quận 1 — TP.HCM | 4,313 |
| `CG_HN` | Cầu Giấy — Hà Nội | 3,294 |
| `HC_DN` | Hải Châu — Đà Nẵng | 2,400 |

## 4. Chỉ số nghiệp vụ dữ liệu mô phỏng

- Khách hàng đặt lịch ở từ 2 chi nhánh trở lên: **299** khách hàng
- Dịch vụ đã ngừng kinh doanh (Soft Delete): **3** dịch vụ
- Chuyên viên đã nghỉ việc nhưng còn lịch sử khám: **1** chuyên viên

## 5. Kết quả kiểm tra toàn vẹn dữ liệu (`verify_data.py`)

| Kiểm tra | Số dòng vi phạm | Trạng thái | Mô tả |
|---|---:|---|---|
| Seed cohort | 0 | **PASS** | Absolute difference from target. |
| Status timeline | 0 | **PASS** | Business times and state chain after reconciling deposit timestamps. |
| Missing history | 0 | **PASS** | Every booking has history. |
| Invalid customer or branch link | 0 | **PASS** | Required customer, practitioner and branch. |
| Child branch mismatch | 0 | **PASS** | Ledger and audit scope. |
| Duplicate normalized customer phones | 0 | **PASS** | Mỗi SĐT chuẩn hóa chỉ được tồn tại 1 hồ sơ khách hàng. |
| Invalid Vietnamese phone formats | 0 | **PASS** | Tất cả SĐT phải là 10 chữ số chuẩn Việt Nam. |
| Overlapping active appointments for same practitioner | 0 | **PASS** | Không được tồn tại hai lịch chưa hủy giao nhau trên cùng 1 chuyên viên. |
| Practitioner assigned to mismatched branch | 0 | **PASS** | Chuyên viên của lịch hẹn phải thuộc đúng chi nhánh của lịch hẹn. |
| Appointments with invalid duration or start/end mismatch | 0 | **PASS** | end_time - start_time phải khớp chính xác total_duration_minutes. |
| Appointments missing appointment_items | 0 | **PASS** | Mọi lịch hẹn phải có ít nhất 1 dịch vụ chi tiết. |
| Appointments whose totals diverge from snapshot items | 0 | **PASS** | Tổng tiền & thời lượng lịch hẹn phải khớp tuyệt đối tổng snapshot. |
| Invalid snapshot prices or durations in appointment_items | 0 | **PASS** | Giá và thời lượng snapshot phải dương. |
| Invalid transaction amounts in payment_transactions | 0 | **PASS** | Số tiền mỗi dòng sổ cái phải dương. |
| Over-refunded appointments (refund > collected) | 0 | **PASS** | Tổng tiền hoàn không được vượt tổng tiền thu. |
| Completed appointments not fully settled | 0 | **PASS** | Mọi lịch hẹn completed phải thu ròng đủ 100% total_amount. |
| Orphaned records across child tables | 0 | **PASS** | Không được tồn tại bản ghi mồ côi giữa bảng cha và bảng con. |
| Status history inconsistent with current appointment status | 0 | **PASS** | Bản ghi cuối cùng trong status_history phải khớp trạng thái hiện tại của lịch hẹn. |

# Quy mô và toàn vẹn dữ liệu

- **Thời điểm kiểm tra** `2026-12-12 07:48:42 +0700`
- **Tập lịch năm 2026** gồm 10,000 lịch.
- **Nhật ký gốc** có 5,253 mốc thời gian đi lùi do giờ nhập cọc. Giữ nguyên lịch sử và kiểm tra thời gian nghiệp vụ qua `status_timeline.effective_at`.
- **Tổng số vi phạm trong các kiểm tra bên dưới** là `0`.

[Nguồn đối soát](../scripts/verify_data.py) đọc dữ liệu trong cùng một giao dịch. Các bảng giữ dấu phẩy tách hàng nghìn và dấu chấm thập phân của lần chạy.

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

## 5. Kết quả kiểm tra toàn vẹn dữ liệu

| Kiểm tra | Số vi phạm hoặc độ lệch | Trạng thái | Mô tả |
|---|---:|---|---|
| Quy mô tập lịch theo năm | 0 | **PASS** | Độ lớn của chênh lệch giữa số lịch trong kỳ và quy mô mục tiêu. |
| Trình tự trạng thái | 0 | **PASS** | Đối chiếu chuỗi trạng thái và thời gian sau khi khớp giao dịch cọc. |
| Lịch thiếu nhật ký | 0 | **PASS** | Mỗi lịch có ít nhất một bản ghi nhật ký. |
| Liên kết lịch hẹn | 0 | **PASS** | Kiểm tra khách hàng, số điện thoại, chi nhánh và chuyên viên. |
| Chi nhánh của bản ghi con | 0 | **PASS** | Chi nhánh trên sổ cái và nhật ký khớp với lịch. |
| Trùng số điện thoại | 0 | **PASS** | Mỗi SĐT chuẩn hóa chỉ được tồn tại 1 hồ sơ khách hàng. |
| Định dạng số điện thoại | 0 | **PASS** | Tất cả SĐT phải là 10 chữ số chuẩn Việt Nam. |
| Giao giờ theo chuyên viên | 0 | **PASS** | Không được tồn tại hai lịch chưa hủy giao nhau trên cùng 1 chuyên viên. |
| Chi nhánh của chuyên viên | 0 | **PASS** | Chuyên viên của lịch hẹn phải thuộc đúng chi nhánh của lịch hẹn. |
| Thời lượng lịch | 0 | **PASS** | end_time - start_time phải khớp chính xác total_duration_minutes. |
| Lịch thiếu dịch vụ | 0 | **PASS** | Mọi lịch hẹn phải có ít nhất 1 dịch vụ chi tiết. |
| Tổng theo chi tiết | 0 | **PASS** | Đối chiếu tổng tiền và số phút trên lịch với tổng giá và thời lượng đã chốt của các dòng chi tiết. |
| Đơn giá và thời lượng đã chốt | 0 | **PASS** | Giá và thời lượng snapshot phải dương. |
| Giá trị bút toán | 0 | **PASS** | Số tiền mỗi dòng sổ cái phải dương. |
| Hoàn vượt mức | 0 | **PASS** | Tổng tiền hoàn không được vượt tổng tiền thu. |
| Lịch hoàn thành chưa tất toán | 0 | **PASS** | So sánh số tiền thu ròng với `total_amount` của từng lịch có trạng thái `completed`. |
| Bản ghi mồ côi | 0 | **PASS** | Không được tồn tại bản ghi mồ côi giữa bảng cha và bảng con. |
| Trạng thái gần nhất | 0 | **PASS** | Bản ghi cuối cùng trong status_history phải khớp trạng thái hiện tại của lịch hẹn. |

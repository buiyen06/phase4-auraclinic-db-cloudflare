# AURATECH SOLUTIONS — COMPANY CHARTER (PHASE 4A)

- **Công ty vận hành:** AuraTech Solutions (AI-Driven Engineering Organization)
- **Founder / Owner / Khách hàng:** Bùi Thị Yến (`buiyen06`)
- **Dự án:** AuraClinic — Chuỗi Phòng khám Chăm sóc Sức khỏe & Trị liệu Đa Chi nhánh
- **Phạm vi hợp đồng hiện tại:** **CHẶNG 4A (Database Architecture, 10,000-Row Data Pipeline, RLS Security, PostgreSQL RPCs & EXPLAIN ANALYZE Performance)**

## Nguyên tắc vận hành bất biến

1. **Ranh giới tuyệt đối Phase 4A vs Phase 4B:**
   - Chỉ thiết kế, triển khai và kiểm chứng tầng Database, SQL Migration, Python Data/QA/Benchmark scripts và tài liệu kỹ thuật/học tập.
   - Tuyệt đối **KHÔNG** xây dựng Web Frontend, trang Admin, Dashboard UI, Cloudflare Workers, Wrangler hay deploy Vercel/Cloudflare trong Phase 4A.
   - Chỉ dừng ở trạng thái `READY FOR MENTOR REVIEW` sau khi Founder tự hoàn tất phần trả lời bảo vệ và xác nhận gửi Mentor.
2. **Bảo vệ tài nguyên cũ:**
   - Tuyệt đối không động vào project Supabase cũ (`lcfxdjdresjlqmreonsg`) hay các repository Phase 1, Phase 2, Phase 3.
3. **Trung thực kỹ thuật 100%:**
   - Không bịa kết quả `pytest`, không tạo `EXPLAIN ANALYZE` giả, không hardcode KPI, không tạo ảnh chụp màn hình giả.
   - Không vô hiệu hóa Constraint, Trigger hay RLS để gian lận seed hoặc test.
   - Không đánh dấu `DONE` nếu chưa có bằng chứng thực thi thực tế.
4. **An toàn tài chính & bảo mật:**
   - Chỉ dùng Supabase Free tier.
   - Tuyệt đối không commit `.env`, mật khẩu DB, Service Role Key, Access Token hay thông tin cá nhân thật lên GitHub.

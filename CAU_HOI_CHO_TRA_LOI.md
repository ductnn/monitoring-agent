# Câu hỏi chờ trả lời — kubeopt-recommender

> Tạo ngày 2026-12-02. Chủ sở hữu trả lời: người review dự án.
> **Phần A chặn T21** (kết nối LLM). Các task T10–T20 vẫn làm được với **giả định tạm** ở phần C. Khi trả lời, điền cột “Trả lời”, đổi trạng thái thành `ĐÃ TRẢ LỜI` và ghi ngày.
> Nguồn: `KUBEOPT_RECOMMENDER.md` §5.1 và §10, `AI_RECOMMENDATION_PLAN.md` §10.

## A. LLM gateway nội bộ (chặn T21)

| # | Câu hỏi | Ảnh hưởng | Trả lời | Trạng thái |
|---|---|---|---|---|
| A1 | Gateway expose giao thức nào: Anthropic Messages API passthrough, OpenAI-compatible (`/v1/chat/completions`), hay API riêng? | Chọn adapter | | CHỜ |
| A2 | Có những model nào? Tên/alias ra sao (vd `claude-opus-5-5`, `claude-sonnet-5-5`, model nội bộ)? Có alias theo tier không? | Cấu hình model | | CHỜ |
| A3 | Xác thực bằng gì: API key theo ứng dụng, OAuth2 client credentials, mTLS, hay token workload? | Mount secret, refresh token | | CHỜ |
| A4 | Header bắt buộc để định danh ứng dụng/team và phân bổ chi phí? | Header cố định trong adapter | | CHỜ |
| A5 | Quota/rate limit cấp cho ứng dụng (RPM, TPM, ngân sách/tháng)? | Concurrency, ngân sách mỗi run | | CHỜ |
| A6 | Gateway có hỗ trợ structured output / JSON schema, tool use, prompt caching, batch API, streaming không? | Bật/tắt tính năng | | CHỜ |
| A7 | Chính sách dữ liệu: gateway có log prompt/response không, lưu bao lâu, có lọc PII không? Dữ liệu hạ tầng (tên namespace, workload) thuộc mức phân loại nào, có được gửi ra nhà cung cấp bên ngoài không? | Ẩn danh hóa, có lưu prompt hay không | | CHỜ |
| A8 | Gateway có guardrail chặn nội dung không? Khi chặn thì trả mã lỗi gì? | Phân loại lỗi không retry | | CHỜ |
| A9 | Endpoint nội bộ, CA certificate riêng, proxy egress? | TLS, NetworkPolicy | | CHỜ |
| A10 | Có môi trường staging/sandbox của gateway để chạy eval không? | Chạy eval không tốn quota prod | | CHỜ |

## B. Môi trường công ty (cần trước khi đưa ra ngoài lab, không chặn task lab)

| # | Câu hỏi | Trả lời | Trạng thái |
|---|---|---|---|
| B1 | Có Prometheus/Thanos/Mimir/VictoriaMetrics tập trung không? Retention bao lâu (cần ≥ 14d)? | | CHỜ |
| B2 | Quy ước label team/owner trên namespace/workload là gì? | | CHỜ |
| B3 | Cơ chế secret chuẩn (Vault, External Secrets, CSI…) và SSO (OIDC) để tích hợp? | | CHỜ |
| B4 | Có repo GitOps chung để sau này mở PR đề xuất tự động không? | | CHỜ |
| B5 | Có loại workload nào ngoài Deployment cần ưu tiên (StatefulSet, DaemonSet, CronJob)? | | CHỜ |
| B6 | Kênh thông báo (chat/email) cho digest đề xuất? | | CHỜ |

## C. Quyết định chính sách — đang dùng giả định tạm

Các task T10–T20 dùng giả định dưới đây. Đổi giả định thì sửa `recommender/policy.default.yaml` (tạo ở T10) và chạy lại test của T15.

| # | Quyết định | Giả định tạm | Xác nhận |
|---|---|---|---|
| C1 | Có tự động apply đề xuất không? | **Không**. Chỉ đề xuất + patch YAML | |
| C2 | Lưu text/lịch sử ở đâu? | **PostgreSQL** (T11) | |
| C3 | Headroom CPU / RAM | 15% / 15% | |
| C4 | Chính sách CPU limit | `none` (đề xuất bỏ CPU limit), cấu hình được `ratio` | |
| C5 | Cửa sổ chính | 7d (24h để phát hiện thay đổi gần đây) | |
| C6 | Giảm tối đa mỗi lần | 50% | |
| C7 | Tần suất chạy | 1 lần/ngày, 02:00 +07 | |
| C8 | Model mặc định | Chưa chốt, phụ thuộc A2 và kết quả eval ở T21 | |
| C9 | Có làm MCP tương tác (T22) không? | Tùy chọn, làm sau T21 | |

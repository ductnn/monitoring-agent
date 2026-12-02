# Lab Grafana Kubernetes Resource Dashboard

Dùng cụm Minikube lab hiện có. Đầu ra gồm bốn dashboard theo luồng **Cluster Overview → Namespace → Deployment Resource Usage → Resource Optimization**. Tầng cuối so sánh bằng PromQL và ngưỡng tham khảo trên Grafana. Phạm vi là dashboard và dữ liệu phục vụ dashboard.

## Cách chạy với Codex hoặc Claude Code

1. Giải nén vào thư mục làm việc của lab. Mở agent tại thư mục chứa README này.
2. Dùng câu lệnh bên dưới và thay ID task theo thứ tự trong `PLAN.md`.
3. Sau mỗi task, xem `STATUS.md`, mở đúng file đầu ra và kiểm tra kết quả. Có thể mở phiên mới để tiếp tục từ checkpoint.

```text
Thực hiện đúng task T01 trong tasks/01-kiem-tra-du-lieu.md. Đọc README.md, PLAN.md phần T01, QUY_TAC_CHAY.md và STATUS.md. Đọc các mục tham chiếu của task khi cần. Thực hiện trong workspace lab, lưu đúng các đầu ra, kiểm chứng và cập nhật STATUS.md trước khi trả lời. Dừng sau task T01.
```

Các prompt dùng được với Codex hoặc Claude Code có quyền đọc/ghi workspace và gọi CLI. Với giao diện chat thuần, cung cấp file và kết quả lệnh tương ứng để agent có thể hướng dẫn; trạng thái chạy thật phải dựa trên bằng chứng đã thu được.

- `PLAN.md` mô tả thiết kế và ma trận dashboard.
- `PROMQL.md` là nguồn duy nhất cho công thức và quy ước metric.
- `QUY_TAC_CHAY.md` quy định ngân sách token, đầu ra, cách resume.
- `STATUS.md` là checkpoint sống. Trạng thái ban đầu là `PENDING`.
- `tasks/` gồm các prompt, mỗi file xử lý một đầu việc.

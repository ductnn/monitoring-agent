# T06 — Resource Optimization trong Grafana

Bạn đang thực thi lab Grafana trên Minikube. Chỉ làm task T06. Đọc `STATUS.md`, `QUY_TAC_CHAY.md` và phần T06 trong `PLAN.md`. Xác nhận phụ thuộc đã có bằng chứng. Nếu còn thiếu phụ thuộc, xử lý phần độc lập, ghi mục bị chặn và dừng đúng task.

## Thực hiện

Đọc PROMQL.md §6. Xây bảng theo container, gồm P95/P99/max, sample count, request/limit min–max và số Pod có config. Dùng ngưỡng Grafana để đánh dấu mục cần rà soát; tỷ lệ chỉ diễn giải với config đồng nhất và đủ coverage. Hiển thị throttle, OOM và HPA trong panel phụ nếu nguồn có. Xử lý N/A, mixed rollout, thiếu baseline, đổi cấu hình. Liên kết quay về biểu đồ theo workload và thời gian.

## Đầu ra bắt buộc

`grafana/dashboards/optimization.json`; `evidence/T06.md` với một ví dụ thực và một case thiếu dữ liệu.

## Nghiệm thu

P95 1 container không bị so với config tổng Deployment. Không chia 0, có trạng thái thiếu config và mixed, link đi/về đúng phạm vi, thresholds chỉ hỗ trợ đánh giá thủ công.

Trước khi trả lời, cập nhật dòng T06 và checkpoint trong `STATUS.md`. Nêu file, kết quả kiểm chứng, phần pending và prompt kế tiếp. Dừng sau task này.

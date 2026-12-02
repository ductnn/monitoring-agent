# T05 — Deployment usage và thống kê 24h/7d

Bạn đang thực thi lab Grafana trên Minikube. Chỉ làm task T05. Đọc `STATUS.md`, `QUY_TAC_CHAY.md` và phần T05 trong `PLAN.md`. Xác nhận phụ thuộc đã có bằng chứng. Nếu còn thiếu phụ thuộc, xử lý phần độc lập, ghi mục bị chặn và dừng đúng task.

## Thực hiện

Đọc PROMQL.md §4–5. Xây time series deployment, replicas, breakdown Pod/container. Tạo bảng/row 24h và 7d gồm min/max/avg/P95/P99 CPU/RAM (20 kết quả), kèm coverage và history. Dùng Instant cho thống kê, Range cho charts. Chọn 1 workload có nhiều Pod để kiểm tra tổng; dùng fixture có các giá trị đã biết để đối chiếu percentile và cửa sổ. Cài link sang optimization.

## Đầu ra bắt buộc

`grafana/dashboards/deployment.json`; `evidence/T05.md` kèm bảng đối chiếu kỳ vọng/thực tế.

## Nghiệm thu

Đúng thứ tự min ≤ avg ≤ max và min ≤ P95 ≤ P99 ≤ max, đúng đơn vị, rollouts nối lịch sử cùng deployment, chart có gap khi thiếu. Kiểm tra link từ Namespace và ghi trạng thái 7d live riêng.

Trước khi trả lời, cập nhật dòng T05 và checkpoint trong `STATUS.md`. Nêu file, kết quả kiểm chứng, phần pending và prompt kế tiếp. Dừng sau task này.

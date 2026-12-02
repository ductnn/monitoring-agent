# T03 — Provisioning và Cluster Overview

Bạn đang thực thi lab Grafana trên Minikube. Chỉ làm task T03. Đọc `STATUS.md`, `QUY_TAC_CHAY.md` và phần T03 trong `PLAN.md`. Xác nhận phụ thuộc đã có bằng chứng. Nếu còn thiếu phụ thuộc, xử lý phần độc lập, ghi mục bị chặn và dừng đúng task.

## Thực hiện

Đọc PLAN ma trận và PROMQL.md §3–4. Kết nối datasource có sẵn hoặc provision datasource riêng khi cần. Dùng UID cố định và folder lab. Xây các stat, time series CPU/RAM workload, requests, allocatable, bảng namespace, inventory count và độ phủ. Giữ scope và time range trong link sang namespace. Có thể tạo link đích trước khi T04 hoàn tất; ghi rõ kiểm tra link cuối ở T04.

## Đầu ra bắt buộc

`grafana/provisioning/` (cấu hình lab hoặc hướng dẫn import tương ứng); `grafana/dashboards/cluster.json`; `evidence/T03.md`.

## Nghiệm thu

Dashboard import được, datasource truy cập được từ Grafana, stat khớp Prometheus API, unit đúng. Phân biệt workload usage và node allocatable.

Trước khi trả lời, cập nhật dòng T03 và checkpoint trong `STATUS.md`. Nêu file, kết quả kiểm chứng, phần pending và prompt kế tiếp. Dừng sau task này.

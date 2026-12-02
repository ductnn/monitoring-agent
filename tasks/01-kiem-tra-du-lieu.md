# T01 — Kiểm tra dữ liệu và phạm vi

Bạn đang thực thi lab Grafana trên Minikube. Chỉ làm task T01. Đọc `STATUS.md`, `QUY_TAC_CHAY.md` và phần T01 trong `PLAN.md`. Xác nhận phụ thuộc đã có bằng chứng. Nếu còn thiếu phụ thuộc, xử lý phần độc lập, ghi mục bị chặn và dừng đúng task.

## Thực hiện

Kiểm tra context Minikube và các namespace cần đưa vào dashboard. Kiểm kê mọi Deployment gồm scale 0 bằng Kubernetes API. Ghi phiên bản, namespace/service/URL truy cập của Prometheus và Grafana, datasource UID, cluster label, scrape cadence, retention, rule selector và khả năng ghi manifest. Chạy probe ở PROMQL.md §1 cho KSM và cAdvisor. Kiểm tra duplicate theo cluster/namespace/pod/container, jobs scrape, resource/unit và metric HPA. Nếu monitoring chưa đủ, bổ sung tối thiểu trong lab đã xác nhận rồi kiểm tra lại trước khi đánh dấu DONE.

## Đầu ra bắt buộc

`lab/inventory.tsv` (cluster, namespace, deployment, desired, available); `lab/env.md`; `evidence/T01.md`.

## Nghiệm thu

Inventory có cả scale 0, probe trả đúng cluster và labels, xác định endpoint/query datasource, ghi rõ source nào thiếu hoặc duplicate. So sánh một Deployment với kubectl.

Trước khi trả lời, cập nhật dòng T01 và checkpoint trong `STATUS.md`. Nêu file, kết quả kiểm chứng, phần pending và prompt kế tiếp. Dừng sau task này.

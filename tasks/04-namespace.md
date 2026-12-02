# T04 — Namespace và inventory coverage

Bạn đang thực thi lab Grafana trên Minikube. Chỉ làm task T04. Đọc `STATUS.md`, `QUY_TAC_CHAY.md` và phần T04 trong `PLAN.md`. Xác nhận phụ thuộc đã có bằng chứng. Nếu còn thiếu phụ thuộc, xử lý phần độc lập, ghi mục bị chặn và dừng đúng task.

## Thực hiện

Đọc PROMQL.md §3–4. Xây tổng CPU/RAM, requests và bảng Deployment từ inventory join theo full scope. Hiển thị desired/available, P95 và trạng thái coverage. Thử Deployment scale 0, thiếu metrics và có đủ metrics. Thêm link drill-down sang deployment và link lên cluster. Giữ variables và from/to.

## Đầu ra bắt buộc

`grafana/dashboards/namespace.json`; `evidence/T04.md`.

## Nghiệm thu

Số dòng đúng inventory ở namespace, deployment scale 0 vẫn có dòng, null giữ nguyên, link từ cluster truyền đúng namespace; link sang T05 được kiểm chứng sau khi dashboard đích tồn tại.

Trước khi trả lời, cập nhật dòng T04 và checkpoint trong `STATUS.md`. Nêu file, kết quả kiểm chứng, phần pending và prompt kế tiếp. Dừng sau task này.

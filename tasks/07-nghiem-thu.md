# T07 — Nghiệm thu và tái lập

Bạn đang thực thi lab Grafana trên Minikube. Chỉ làm task T07. Đọc `STATUS.md`, `QUY_TAC_CHAY.md` và phần T07 trong `PLAN.md`. Xác nhận phụ thuộc đã có bằng chứng. Nếu còn thiếu phụ thuộc, xử lý phần độc lập, ghi mục bị chặn và dừng đúng task.

## Thực hiện

Kiểm tra JSON parse, UID/datasource, variables và links cả bốn dashboard. Chạy lại PromQL chính qua API, ghi runtime/warnings cho truy vấn 7d trên một Deployment mẫu và thử refresh. Đối chiếu inventory với kubectl. Kiểm tra rollout, scale 0, thiếu metrics, thiếu config, nhiều container, HPA hoặc trạng thái thiếu nguồn. Ghi cách cài lại, thao tác cập nhật và gỡ riêng tài nguyên được thêm vào lab. Lưu danh sách case fixture và live riêng.

## Đầu ra bắt buộc

`lab/RUNBOOK.md`; `lab/ACCEPTANCE.md` (case / expected / actual / PASS-PENDING-BLOCKED / evidence); `evidence/T07.md`.

## Nghiệm thu

Luồng drill-down đầy đủ và bốn JSON có thể import lại, unit rõ, kiểm tra không lẫn namespace/cluster, dashboard giữ gaps. Ghi mốc đủ 7 ngày live nếu còn pending và cách chạy lại check.

Trước khi trả lời, cập nhật dòng T07 và checkpoint trong `STATUS.md`. Nêu file, kết quả kiểm chứng, phần pending và prompt kế tiếp. Dừng sau task này.

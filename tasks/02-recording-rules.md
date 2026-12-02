# T02 — Tạo và kiểm thử recording rules

Bạn đang thực thi lab Grafana trên Minikube. Chỉ làm task T02. Đọc `STATUS.md`, `QUY_TAC_CHAY.md` và phần T02 trong `PLAN.md`. Xác nhận phụ thuộc đã có bằng chứng. Nếu còn thiếu phụ thuộc, xử lý phần độc lập, ghi mục bị chặn và dừng đúng task.

## Thực hiện

Đọc PROMQL.md §1–2 và §4. Xuất rules lab theo selector đã xác minh. Tạo fixture promtool cho hai Deployment trùng tên ở hai cluster, hai ReplicaSet khi rollout, container thiếu metrics và counter reset. Kiểm tra config resource/unit và inventory desired=0. Dùng promtool đúng phiên bản Prometheus hoặc container tool phù hợp. Apply rules vào lab và kiểm tra nhóm đã load; query một Deployment, đối chiếu mapping với ownerReferences.

## Đầu ra bắt buộc

`prometheus/rules.yaml`, `prometheus/rules.test.yaml`, manifest hoặc hướng dẫn load rules theo stack, `evidence/T02.md`.

## Nghiệm thu

`promtool check rules` và `promtool test rules` pass, rule health ok nếu lab live, mapping không lẫn cluster, dữ liệu thiếu không thành 0. Ghi cadence và mốc bắt đầu tích lũy history.

Trước khi trả lời, cập nhật dòng T02 và checkpoint trong `STATUS.md`. Nêu file, kết quả kiểm chứng, phần pending và prompt kế tiếp. Dừng sau task này.

# Plan triển khai dashboard

## Phạm vi và điều kiện đầu vào

- Minikube đã có. Tái sử dụng Grafana, Prometheus, kube-state-metrics (KSM), kubelet/cAdvisor nếu khả dụng. Nếu lab thiếu cả stack, T01 xác định gap và có thể cài một stack lab riêng phù hợp với cluster, pin phiên bản đã kiểm tra. Không đụng context khác.
- Chọn một Prometheus datasource cố định bằng UID hoặc biến datasource; mỗi series nguồn mang `cluster` ổn định và duy nhất giữa cụm. Minikube chỉ cần một cluster. Nhiều cluster được hỗ trợ về mô hình nhãn; kiểm tra cách lựa chọn datasource nếu mỗi cụm có Prometheus riêng.
- Cửa sổ `24h`, `7d` lăn theo thời điểm kết thúc truy vấn. Các bảng dùng Instant. Biểu đồ dùng Range và theo time picker. Default timezone `Asia/Ho_Chi_Minh` để đọc giờ. Khi xem quá khứ, so sánh với cấu hình tại thời điểm truy vấn và ghi timestamp.
- Đề xuất scrape 15–30s, recording interval 1m, retention 14d hoặc hơn tùy disk. CPU rate 5m. Profile mới thu dữ liệu theo thời gian; kiểm thử công thức bằng fixture và ghi rõ độ phủ thực tế của lab.
- Tên dashboard UID cố định, datasource và biến được provision/import lặp lại. Bản lab để single-select theo nhánh drill-down; biến cluster → namespace → deployment → container. Dùng timezone, unit và legend nhất quán.

## Ma trận panel

| Tầng và UID gợi ý | Panels | Điều hướng |
|---|---|---|
| Cluster `k8s-res-cluster` | CPU/RAM của container workload quan sát được, requests quan sát được, allocatable theo node, số Deployment trong inventory, độ phủ hiện tại, bảng namespace | Bấm namespace để mở tầng 2; giữ cluster và from/to |
| Namespace `k8s-res-namespace` | CPU/RAM namespace, requests, bảng Deployment từ inventory với desired/available, CPU/RAM hiện tại, trạng thái monitoring và P95 cửa sổ chọn | Bấm Deployment để mở tầng 3; giữ cluster, namespace, from/to |
| Deployment `k8s-res-deployment` | CPU/RAM tổng theo thời gian, replicas theo thời gian, bảng min/max/avg/P95/P99 hai cửa sổ, sample coverage, tùy chọn breakdown Pod và container | Mở tầng 4 cùng ngữ cảnh |
| Optimization `k8s-res-optimization` | Theo container: P95/P99/max của Pod dùng nhiều nhất tại mỗi mốc, request/limit min–max hiện tại, tỷ lệ usage/config, cảnh báo mixed hoặc thiếu config, throttle, OOM và HPA (nếu có metric) | Link quay lại biểu đồ gốc cùng khoảng thời gian |

Cluster/namespace hiển thị tổng container có metrics (gồm workload ngoài Deployment); ghi rõ đây là workload usage, còn allocatable là tài nguyên node cấp cho Pod. Tầng Deployment chỉ dùng Pod do ReplicaSet thuộc Deployment quản lý. Báo cáo requests quan sát được từ container, không diễn giải thành toàn bộ tài nguyên scheduler tính cho Pod (init containers, Pod overhead, Pod-level resources).

## Trình tự và mốc bàn giao

| ID | Task | Phụ thuộc | Đầu ra |
|---|---|---|---|
| T01 | Kiểm tra dữ liệu và scope | Cụm lab | `lab/inventory.tsv`, `lab/env.md`, `evidence/T01.md` |
| T02 | Mapping, recording rules, test công thức | T01 | `prometheus/`, `evidence/T02.md` |
| T03 | Grafana nền và Cluster Overview | T02 | `grafana/provisioning/`, `grafana/dashboards/cluster.json`, `evidence/T03.md` |
| T04 | Namespace và bảng độ phủ | T03 | `grafana/dashboards/namespace.json`, `evidence/T04.md` |
| T05 | Deployment usage và thống kê 24h/7d | T04 | `grafana/dashboards/deployment.json`, `evidence/T05.md` |
| T06 | Resource Optimization | T05 | `grafana/dashboards/optimization.json`, `evidence/T06.md` |
| T07 | Nghiệm thu, hướng dẫn tái lập | T06 | `lab/RUNBOOK.md`, `lab/ACCEPTANCE.md`, `evidence/T07.md` |

Ước lượng 2–3 phiên lab cho setup và dashboard, tùy monitoring hiện có. Nghiệm thu 7 ngày dữ liệu live cần đủ lịch sử hoặc cập nhật trạng thái pending riêng cho bằng chứng đó. Có thể dùng dữ liệu tổng hợp để xác minh hàm và biên thời gian ngay.

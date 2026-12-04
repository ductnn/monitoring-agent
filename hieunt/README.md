# kubeopt — recording rules và dashboard tài nguyên K8s

Áp dụng cho một cụm K8s **đã có sẵn Prometheus và Grafana**. Mỗi cụm làm theo cùng các bước dưới đây.

| File | Nội dung |
|---|---|
| `kubeopt-rules.yaml` | 23 recording rules `kubeopt:*` (group `kubeopt-k8s-resource`, 1m) |
| `cluster.json`, `namespace.json`, `workload.json`, `optimization.json` | 4 dashboard theo tầng: Cluster → Namespace → Workload → Optimization |
| `deploy.sh` | Kiểm tra trước, sinh manifest, apply (mặc định dry-run), verify, gỡ |

## 1. Yêu cầu

| Thành phần | Yêu cầu | Bắt buộc |
|---|---|---|
| kube-state-metrics | `kube_pod_owner`, `kube_replicaset_owner`, `kube_deployment_*`, `kube_statefulset_*`, `kube_pod_container_resource_{requests,limits}`, `kube_pod_container_status_running`, `kube_node_status_allocatable` | Có |
| cAdvisor (kubelet) | `container_cpu_usage_seconds_total`, `container_memory_working_set_bytes` có nhãn `namespace`, `pod`, `container` | Có |
| Prometheus | ≥ 2.53 (vì `query_offset`). Bản cũ hơn: `--no-query-offset`. Retention khuyến nghị ≥ 14 ngày | Có |
| Grafana | ≥ 10 (đã kiểm import trên 12.4.16) | Có |
| Throttle, OOM, HPA | `container_cpu_cfs_*`, `kube_pod_container_status_last_terminated_reason`, `kube_horizontalpodautoscaler_*` | Không. Thiếu thì panel tương ứng trống |
| Label/annotation | `kube_namespace_labels`, `kube_deployment_annotations`… (KSM `--metric-labels-allowlist`, `--metric-annotations-allowlist`) | Không. Chỉ dùng ở các cột team/annotation trên dashboard Namespace |

Máy chạy script cần `kubectl`, `jq`, và `curl` nếu dùng chế độ Grafana API.

## 2. Những gì đã chỉnh để dùng được trên nhiều cụm

1. **Datasource không còn cứng.** Thay UID `kubeopt-prom` bằng biến `$datasource` (kiểu Prometheus) ở đầu mỗi dashboard. Mỗi cụm tự chọn datasource Prometheus của mình, không cần tạo datasource UID riêng.
2. **Nhãn `cluster` thành tùy chọn.**
   - Rules bỏ điều kiện `cluster!=""`. Prometheus của từng cụm thường không gắn nhãn `cluster` lên series (external_labels không áp cho query nội bộ), nên trước đây rules ra rỗng.
   - Dashboard đổi `cluster="${cluster}"` thành `cluster=~"${cluster}"`. Biến Cluster có thêm `All` (`.*`).
   - Không có nhãn `cluster` thì chọn `All` (mặc định) và dashboard vẫn chạy. Có nhãn `cluster`, ví dụ Thanos/Mimir gom nhiều cụm, thì chọn cụm cần xem. Lưu ý chọn `All` khi đó sẽ cộng dồn mọi cụm ở các ô tổng.
3. **Link drill-down** giữa các tầng dùng `${cluster:queryparam}`, nên giữ đúng lựa chọn kể cả `All`.
4. Chú thích trong rules viết lại cho dùng chung, không còn tham chiếu môi trường lab.

Công thức tính và UID dashboard (`k8s-res-cluster`, `k8s-res-namespace`, `k8s-res-workload`, `k8s-res-optimization`) giữ nguyên.

## 3. Quy trình cho mỗi cụm

`deploy.sh` luôn cần `--context` và không có context mặc định. `apply` và `uninstall` mặc định chỉ chạy `--dry-run=server`; phải thêm `--yes` mới ghi thật.

### 3.1. Cụm dùng Prometheus Operator / kube-prometheus-stack (thường gặp)

```bash
cd hieunt
CTX=<kube-context>
PROM=monitoring/kube-prometheus-stack-prometheus:9090   # namespace/service:port của Prometheus

# 1) Kiểm tra trước: dữ liệu nguồn, phiên bản, ruleSelector, sidecar Grafana
./deploy.sh preflight --context $CTX --prom-svc $PROM

# 2) Dry-run. Nhãn --rule-label phải khớp ruleSelector mà preflight in ra
#    (kube-prometheus-stack mặc định: release=<tên helm release>)
./deploy.sh apply --context $CTX --namespace monitoring --rule-label release=kube-prometheus-stack

# 3) Apply thật
./deploy.sh apply --context $CTX --namespace monitoring --rule-label release=kube-prometheus-stack --yes

# 4) Đợi 2–3 phút rồi verify: rule health, số workload/container có số liệu
./deploy.sh verify --context $CTX --prom-svc $PROM
```

Grafana của kube-prometheus-stack có sidecar nạp dashboard từ ConfigMap có nhãn `grafana_dashboard=1`. Script tạo 4 ConfigMap `kubeopt-dashboard-*` với nhãn này và annotation thư mục `grafana_folder=kubeopt`.
- Nếu sidecar dùng nhãn khác: `--dashboard-label <key>=<value>`.
- Nếu sidecar chỉ theo dõi một namespace: đặt `--namespace` bằng namespace đó.
- Annotation thư mục chỉ có tác dụng khi sidecar bật `folderAnnotation`. Nếu không bật, dashboard nằm ở thư mục mặc định.

Preflight in các biến môi trường `LABEL`, `LABEL_VALUE`, `FOLDER_ANNOTATION`, `NAMESPACE` của sidecar để bạn đối chiếu.

### 3.2. Cụm dùng Prometheus thuần (không có Operator)

```bash
./deploy.sh apply --context $CTX --namespace <ns-prometheus> --rules-mode configmap --yes
```

Script chỉ tạo ConfigMap `kubeopt-rules`. Bạn tự sửa cấu hình Prometheus của cụm:
1. Mount ConfigMap `kubeopt-rules` vào Pod Prometheus, ví dụ tại `/etc/prometheus/kubeopt/`.
2. Thêm `- /etc/prometheus/kubeopt/kubeopt-rules.yaml` vào `rule_files`.
3. Reload: `POST /-/reload` nếu bật `--web.enable-lifecycle`, hoặc restart.
4. Chạy `./deploy.sh verify`.

### 3.3. Grafana không có sidecar: import qua API

```bash
export GRAFANA_URL=https://grafana.<cụm>   GRAFANA_TOKEN=<token service account quyền Editor>
./deploy.sh apply --context $CTX --rules-mode skip --grafana-mode api --folder kubeopt --yes
```

Script tạo thư mục nếu chưa có và import 4 dashboard với `overwrite=true`. Có thể import tay qua UI (Dashboards → New → Import) từ 4 file JSON. Không cần map datasource vì dashboard dùng biến.

### 3.4. Chỉ sinh file để đưa vào GitOps (Argo CD/Flux)

```bash
./deploy.sh render --context $CTX --rule-label release=kube-prometheus-stack --out ./out/$CTX
```

Lệnh này sinh `prometheusrule.yaml` và các ConfigMap dashboard vào `out/$CTX/` để commit vào repo cấu hình của cụm. Nó không ghi gì lên cụm.

## 4. Sau khi apply

- Rules chỉ tính từ thời điểm nạp, không có số liệu quá khứ. Cửa sổ 24h đầy sau 1 ngày; cửa sổ 7d (dùng cho đề xuất) đầy sau 7 ngày. Ghi lại thời điểm apply của từng cụm.
- Cột "trạng thái" ở dashboard Optimization báo thiếu config, mixed, độ phủ thấp… Chỉ đọc tỷ lệ usage/config khi trạng thái đủ điều kiện.
- Chi phí cho Prometheus: số series mới xấp xỉ 15 × (số container đang chạy trong cụm) + 5 × (số Deployment/StatefulSet). Ví dụ cụm có 2.000 container, 500 workload ≈ 32.500 series. Rules chạy mỗi phút.

## 5. Gỡ

```bash
./deploy.sh uninstall --context $CTX --namespace monitoring          # dry-run
./deploy.sh uninstall --context $CTX --namespace monitoring --yes    # xóa PrometheusRule + ConfigMap dashboard
```

Thêm `--rules-mode configmap` hoặc `--grafana-mode api` nếu đã cài theo các chế độ đó. Series `kubeopt:*` đã ghi sẽ tự hết hạn theo retention.

## 6. Xử lý sự cố

| Hiện tượng | Nguyên nhân thường gặp | Cách xử lý |
|---|---|---|
| `verify` báo chưa thấy group | PrometheusRule không khớp `ruleSelector`/`ruleNamespaceSelector` | Sửa `--rule-label` hoặc `--namespace` theo preflight |
| Apply PrometheusRule lỗi field `query_offset` | CRD Operator cũ | `--no-query-offset` |
| Dashboard trống hoàn toàn | Chọn sai datasource, hoặc rules chưa nạp | Chọn đúng biến Prometheus; chạy `verify` |
| CPU/RAM trống, config có số | cAdvisor không có nhãn `namespace/pod/container` (một số runtime docker + cgroup v2) | Kiểm tra preflight mục cAdvisor; cần relabel hoặc bản rules có nhánh join `container_id` |
| Cột team/annotation trống | KSM chưa bật allowlist label/annotation | Bật `--metric-labels-allowlist` / `--metric-annotations-allowlist` nếu cần |
| Số bị nhân đôi giữa nhiều cụm | Prometheus gom nhiều cụm nhưng thiếu nhãn `cluster` | Gắn nhãn `cluster` lúc scrape/remote-write rồi chọn cụm trên dashboard |

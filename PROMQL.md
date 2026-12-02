# Thư viện PromQL

## 1. Quy ước và kiểm tra nguồn

- Nhãn `cluster` phải có mặt trong dữ liệu truy vấn được ở **cả gốc cAdvisor, KSM và node**. Nếu Prometheus local chỉ có external labels, xác nhận trước khi dùng vì chúng không tự xuất hiện trên truy vấn local. Khi cần gắn ở scrape/relabel cho Minikube, chọn một tên ổn định. Với multi-cluster, kiểm tra thêm namespace và tên Pod trùng giữa cụm.
- Trong mọi truy vấn raw cAdvisor, chốt một job/endpoint chuẩn sau T01. `max by` gộp series giống khoá như nhiều scrape replicas trong lab; nếu gặp series khác runtime ID trong cùng khoá pod/container (restart, stale) hoặc role khác nhau, điều tra timestamp/label và chọn đúng series nguồn trước khi nghiệm thu. Xác minh `container` không trống, loại pseudo-container `POD`. Dùng `rate` trước khi aggregate để xử lý reset.
- Xác minh metric CPU, working set, KSM owner, config và trạng thái running. Cấu hình recording rules bên dưới giả định resource labels `cpu/core` và `memory/byte`; chỉ sửa theo evidence. Phạm vi chính là container ứng dụng thường do KSM theo dõi, bao gồm sidecar thường. Ghi rõ native init sidecar/ephemeral container nếu tồn tại và nằm ngoài đo lường.
- Tổng CPU/RAM theo Deployment là tổng đồng thời của các container đang chạy ở mỗi phút, sau đó mới tính percentile. Tầng Optimization dùng **Pod cao nhất tại mỗi phút cho từng tên container**, phù hợp so với request/limit đơn vị một container. Percentile là theo thời gian của chuỗi đó, không phải phân phối tất cả Pod; P99 không thay max.
- Grafana variables single-select `cluster`, `namespace`, `deployment`, `container`. Dùng `label_values` trong Grafana variable editor, lấy cluster/namespace/deployment từ `lab:deployment:inventory` hoặc namespace từ `kube_namespace_status_phase` để giữ namespace rỗng. Container lấy từ expected hoặc chuỗi lịch sử tùy case, tránh khiến Pod chạy xong biến mất khỏi bảng lịch sử. `window` là custom variable cố định `24h,7d`, nếu dùng thì range selector `[${window:raw}]`. Thay biến bằng giá trị cụ thể khi gọi Prometheus API.

```promql
count by (cluster,job) (container_cpu_usage_seconds_total{namespace!="",pod!="",container!="",container!="POD"})
count by (cluster,job) (container_memory_working_set_bytes{namespace!="",pod!="",container!="",container!="POD"})
count by (cluster,job,owner_kind) (kube_pod_owner)
count by (cluster,job,owner_kind) (kube_replicaset_owner)
count by (cluster,resource,unit) (kube_pod_container_resource_requests)
count by (cluster,resource,unit) (kube_pod_container_resource_limits)
count by (cluster,job) (kube_pod_container_status_running)
count by (cluster,resource,unit) (kube_node_status_allocatable)
```
Mỗi dòng là truy vấn độc lập.

## 2. Recording rules

Tạo một group theo đúng thứ tự phụ thuộc dưới đây. Với Prometheus Operator, đưa `groups` vào `spec.groups` của PrometheusRule và kiểm tra selector của instance; với Prometheus thường, đưa file vào `rule_files`. Mốc 1m. Nếu đã có rules tương đương, xác minh hợp đồng nhãn và công thức trước khi tái sử dụng. Mỗi lần scrape cần có dữ liệu đủ mới theo cadence đã chọn; kiểm tra `up`, `timestamp()` và tình huống target bị ngắt, vì stale marker/lookback có thể khiến mất dữ liệu ngắn chưa lộ ngay.

```yaml
groups:
  - name: lab-k8s-resource
    interval: 1m
    rules:
      - record: lab:pod_deployment:info
        expr: |
          max by (cluster,namespace,pod,deployment) (
            max by (cluster,namespace,pod,replicaset) (label_replace(kube_pod_owner{cluster!="",owner_kind="ReplicaSet",owner_is_controller="true"}, "replicaset", "$1", "owner_name", "(.+)"))
            * on(cluster,namespace,replicaset) group_left(deployment)
            max by (cluster,namespace,replicaset,deployment) (label_replace(kube_replicaset_owner{cluster!="",owner_kind="Deployment",owner_is_controller="true"}, "deployment", "$1", "owner_name", "(.+)"))
          )
      - record: lab:deployment:inventory
        expr: |
          max by (cluster,namespace,deployment) (kube_deployment_spec_replicas{cluster!=""})
      - record: lab:deployment:available
        expr: |
          max by (cluster,namespace,deployment) (kube_deployment_status_replicas_available{cluster!=""})
      - record: lab:container_cpu:cores
        expr: |
          max by (cluster,namespace,pod,container) (rate(container_cpu_usage_seconds_total{cluster!="",namespace!="",pod!="",container!="",container!="POD"}[5m]))
      - record: lab:container_ram:bytes
        expr: |
          max by (cluster,namespace,pod,container) (container_memory_working_set_bytes{cluster!="",namespace!="",pod!="",container!="",container!="POD"})
      - record: lab:container_running:bool
        expr: |
          max by (cluster,namespace,pod,container) (kube_pod_container_status_running{cluster!=""}) == 1
      - record: lab:deployment_container:expected
        expr: |
          lab:container_running:bool * on(cluster,namespace,pod) group_left(deployment) lab:pod_deployment:info
      - record: lab:deployment_container:expected_count
        expr: |
          count by (cluster,namespace,deployment,container) (lab:deployment_container:expected)
      - record: lab:deployment:expected_containers
        expr: |
          count by (cluster,namespace,deployment) (lab:deployment_container:expected)
      - record: lab:deployment_container_cpu:cores
        expr: |
          (lab:container_cpu:cores * on(cluster,namespace,pod) group_left(deployment) lab:pod_deployment:info)
            and on(cluster,namespace,deployment,container,pod) lab:deployment_container:expected
      - record: lab:deployment_cpu:cores
        expr: |
          sum by (cluster,namespace,deployment) (lab:deployment_container_cpu:cores)
            and on(cluster,namespace,deployment) (
              count by (cluster,namespace,deployment) (lab:deployment_container_cpu:cores)
              == on(cluster,namespace,deployment) lab:deployment:expected_containers
            )
      - record: lab:deployment_container_peak_cpu:cores
        expr: |
          max by (cluster,namespace,deployment,container) (lab:deployment_container_cpu:cores
            and on(cluster,namespace,deployment,container) (
              count by (cluster,namespace,deployment,container) (lab:deployment_container_cpu:cores)
              == on(cluster,namespace,deployment,container) count by (cluster,namespace,deployment,container) (lab:deployment_container:expected)
            ))
      - record: lab:deployment_container_ram:bytes
        expr: |
          (lab:container_ram:bytes * on(cluster,namespace,pod) group_left(deployment) lab:pod_deployment:info)
            and on(cluster,namespace,deployment,container,pod) lab:deployment_container:expected
      - record: lab:deployment_ram:bytes
        expr: |
          sum by (cluster,namespace,deployment) (lab:deployment_container_ram:bytes)
            and on(cluster,namespace,deployment) (
              count by (cluster,namespace,deployment) (lab:deployment_container_ram:bytes)
              == on(cluster,namespace,deployment) lab:deployment:expected_containers
            )
      - record: lab:deployment_container_peak_ram:bytes
        expr: |
          max by (cluster,namespace,deployment,container) (lab:deployment_container_ram:bytes
            and on(cluster,namespace,deployment,container) (
              count by (cluster,namespace,deployment,container) (lab:deployment_container_ram:bytes)
              == on(cluster,namespace,deployment,container) count by (cluster,namespace,deployment,container) (lab:deployment_container:expected)
            ))
      - record: lab:container_cpu_requests:value
        expr: |
          max by (cluster,namespace,pod,container) (
            kube_pod_container_resource_requests{cluster!="",resource="cpu",unit="core"}
          )
      - record: lab:deployment_container_cpu_requests:value
        expr: |
          (lab:container_cpu_requests:value * on(cluster,namespace,pod) group_left(deployment) lab:pod_deployment:info)
            and on(cluster,namespace,deployment,container,pod) lab:deployment_container:expected
      - record: lab:container_ram_requests:value
        expr: |
          max by (cluster,namespace,pod,container) (
            kube_pod_container_resource_requests{cluster!="",resource="memory",unit="byte"}
          )
      - record: lab:deployment_container_ram_requests:value
        expr: |
          (lab:container_ram_requests:value * on(cluster,namespace,pod) group_left(deployment) lab:pod_deployment:info)
            and on(cluster,namespace,deployment,container,pod) lab:deployment_container:expected
      - record: lab:container_cpu_limits:value
        expr: |
          max by (cluster,namespace,pod,container) (
            kube_pod_container_resource_limits{cluster!="",resource="cpu",unit="core"}
          )
      - record: lab:deployment_container_cpu_limits:value
        expr: |
          (lab:container_cpu_limits:value * on(cluster,namespace,pod) group_left(deployment) lab:pod_deployment:info)
            and on(cluster,namespace,deployment,container,pod) lab:deployment_container:expected
      - record: lab:container_ram_limits:value
        expr: |
          max by (cluster,namespace,pod,container) (
            kube_pod_container_resource_limits{cluster!="",resource="memory",unit="byte"}
          )
      - record: lab:deployment_container_ram_limits:value
        expr: |
          (lab:container_ram_limits:value * on(cluster,namespace,pod) group_left(deployment) lab:pod_deployment:info)
            and on(cluster,namespace,deployment,container,pod) lab:deployment_container:expected
```

Inventory lấy từ KSM và đối chiếu Deployment API snapshot ở T01/T07. Nếu inventory exporter mất dữ liệu, gắn trạng thái snapshot không đáng tin và kiểm tra lại số lượng. Với Deployment, tổng chỉ có điểm khi số container đo được khớp số container KSM đang báo running. Rollout có thể có đồng thời Pod cũ và mới, cả hai thuộc cùng Deployment nếu owner mapping đúng.

## 3. Cluster và Namespace

Mỗi dòng là một query. CPU chuyển sang mCPU (`* 1000`), RAM chuyển sang MiB (`/ 1048576`). Đặt Grafana unit theo giá trị đã chuyển, không nhân/đổi lần hai.

### Cluster

```promql
sum by (cluster) (lab:container_cpu:cores{cluster="${cluster}"}) * 1000
sum by (cluster) (lab:container_cpu_requests:value{cluster="${cluster}"} and on(cluster,namespace,pod,container) lab:container_running:bool{cluster="${cluster}"}) * 1000
sum by (cluster) (lab:container_ram:bytes{cluster="${cluster}"}) / 1048576
sum by (cluster) (lab:container_ram_requests:value{cluster="${cluster}"} and on(cluster,namespace,pod,container) lab:container_running:bool{cluster="${cluster}"}) / 1048576
count by (cluster) (lab:deployment:inventory{cluster="${cluster}"})
```

### Bảng từng Namespace

```promql
sum by (cluster,namespace) (lab:container_cpu:cores{cluster="${cluster}"}) * 1000
sum by (cluster,namespace) (lab:container_cpu_requests:value{cluster="${cluster}"} and on(cluster,namespace,pod,container) lab:container_running:bool{cluster="${cluster}"}) * 1000
sum by (cluster,namespace) (lab:container_ram:bytes{cluster="${cluster}"}) / 1048576
sum by (cluster,namespace) (lab:container_ram_requests:value{cluster="${cluster}"} and on(cluster,namespace,pod,container) lab:container_running:bool{cluster="${cluster}"}) / 1048576
count by (cluster,namespace) (lab:deployment:inventory{cluster="${cluster}"})
```

### Namespace đang chọn

```promql
sum by (cluster,namespace) (lab:container_cpu:cores{cluster="${cluster}",namespace="${namespace}"}) * 1000
sum by (cluster,namespace) (lab:container_cpu_requests:value{cluster="${cluster}",namespace="${namespace}"} and on(cluster,namespace,pod,container) lab:container_running:bool{cluster="${cluster}",namespace="${namespace}"}) * 1000
sum by (cluster,namespace) (lab:container_ram:bytes{cluster="${cluster}",namespace="${namespace}"}) / 1048576
sum by (cluster,namespace) (lab:container_ram_requests:value{cluster="${cluster}",namespace="${namespace}"} and on(cluster,namespace,pod,container) lab:container_running:bool{cluster="${cluster}",namespace="${namespace}"}) / 1048576
count by (cluster,namespace) (lab:deployment:inventory{cluster="${cluster}",namespace="${namespace}"})
```

```promql
sum by (cluster) (max by (cluster,node) (kube_node_status_allocatable{cluster="${cluster}",resource="cpu",unit="core"})) * 1000
sum by (cluster) (max by (cluster,node) (kube_node_status_allocatable{cluster="${cluster}",resource="memory",unit="byte"})) / 1048576
lab:deployment:inventory{cluster="${cluster}",namespace="${namespace}"}
lab:deployment:available{cluster="${cluster}",namespace="${namespace}"}
lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}"} * 1000
lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}"} / 1048576
quantile_over_time(0.95, lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}"}[7d]) * 1000
quantile_over_time(0.95, lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}"}[7d]) / 1048576
```

## 4. Độ phủ và bảng inventory

Độ phủ theo cửa sổ gồm hai số. **Độ phủ theo phút đang chạy** = số phút đủ metrics / số phút có expected containers. **Độ dài lịch sử quan sát** = số phút có mẫu inventory / số phút danh nghĩa (1440/10080). Số thứ hai thấp có thể do rules mới, workload mới hoặc gián đoạn KSM/Prometheus; dùng tuổi workload, `up` và lịch sử rules để phân loại. Khi denominator không có dữ liệu, để N/A. Kiểm tra duplicate joins bằng API warnings/errors. Chỉ điền 0 cho cột đếm mẫu khi có mốc đối chiếu.

```promql
100 * count_over_time(lab:deployment:inventory{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]) / 1440
count_over_time(lab:deployment:expected_containers{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h])
100 * ((count_over_time(lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]) or on(cluster,namespace,deployment) (0 * count_over_time(lab:deployment:expected_containers{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]))) / on(cluster,namespace,deployment) count_over_time(lab:deployment:expected_containers{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]))
100 * ((count_over_time(lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]) or on(cluster,namespace,deployment) (0 * count_over_time(lab:deployment:expected_containers{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]))) / on(cluster,namespace,deployment) count_over_time(lab:deployment:expected_containers{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]))
100 * count_over_time(lab:deployment:inventory{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]) / 10080
count_over_time(lab:deployment:expected_containers{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d])
100 * ((count_over_time(lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]) or on(cluster,namespace,deployment) (0 * count_over_time(lab:deployment:expected_containers{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]))) / on(cluster,namespace,deployment) count_over_time(lab:deployment:expected_containers{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]))
100 * ((count_over_time(lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]) or on(cluster,namespace,deployment) (0 * count_over_time(lab:deployment:expected_containers{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]))) / on(cluster,namespace,deployment) count_over_time(lab:deployment:expected_containers{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]))
```

### Trạng thái monitoring hiện tại

Join các query trên bảng inventory bằng cả `cluster/namespace/deployment`. Giữ bên trái là inventory. Nếu transformation không hỗ trợ khóa tổng hợp, tạo khóa ổn định bằng `label_join` cho từng vector và outer join rồi lọc theo inventory. Quy tắc hiển thị: desired = 0 → **Scale 0**; desired > 0 và thiếu expected → **Chưa có container chạy / kiểm tra KSM**; có expected nhưng thiếu CPU hoặc RAM → **Thiếu metrics**; có cả hai → **Có metrics hiện tại**. Kiểm tra `up` độc lập để phân biệt target mất scrape. Có thể thêm bảng coverage theo namespace bằng đổi selector `D` thành phần cluster/namespace. Dùng `count by (cluster)` cho cluster overview. Tổng quan cluster có thể hiển thị độ phủ trên Deployment đang có expected, và số Deployment inventory riêng để tránh trộn mẫu số.

```promql
count by (cluster) (
  lab:deployment:expected_containers{cluster="${cluster}"}
  and on(cluster,namespace,deployment) lab:deployment_cpu:cores{cluster="${cluster}"}
  and on(cluster,namespace,deployment) lab:deployment_ram:bytes{cluster="${cluster}"}
)
count by (cluster) (lab:deployment:expected_containers{cluster="${cluster}"})
lab:deployment:expected_containers{cluster="${cluster}",namespace="${namespace}"}
lab:deployment:inventory{cluster="${cluster}",namespace="${namespace}"} == 0
```

## 5. Deployment Resource Usage và thống kê

### Biểu đồ theo time picker

```promql
lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"} * 1000
lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"} / 1048576
lab:deployment:inventory{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}
lab:deployment:available{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}
sum by (cluster,namespace,deployment,pod) (lab:deployment_container_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) * 1000
sum by (cluster,namespace,deployment,pod) (lab:deployment_container_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) / 1048576
lab:deployment_container_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}",container="${container}"} * 1000
lab:deployment_container_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}",container="${container}"} / 1048576
```

Breakdown Pod/container là điểm quan sát được; tổng Deployment dùng quy tắc đủ metrics. Giữ gap khi thiếu, không connect nulls.

### CPU 24h — Instant

```promql
min_over_time(lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]) * 1000
max_over_time(lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]) * 1000
avg_over_time(lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]) * 1000
quantile_over_time(0.95, lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]) * 1000
quantile_over_time(0.99, lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]) * 1000
```

### RAM 24h — Instant

```promql
min_over_time(lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]) / 1048576
max_over_time(lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]) / 1048576
avg_over_time(lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]) / 1048576
quantile_over_time(0.95, lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]) / 1048576
quantile_over_time(0.99, lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[24h]) / 1048576
```

### CPU 7d — Instant

```promql
min_over_time(lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]) * 1000
max_over_time(lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]) * 1000
avg_over_time(lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]) * 1000
quantile_over_time(0.95, lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]) * 1000
quantile_over_time(0.99, lab:deployment_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]) * 1000
```

### RAM 7d — Instant

```promql
min_over_time(lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]) / 1048576
max_over_time(lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]) / 1048576
avg_over_time(lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]) / 1048576
quantile_over_time(0.95, lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]) / 1048576
quantile_over_time(0.99, lab:deployment_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[7d]) / 1048576
```

Cho phép bảng hiển thị thống kê với độ phủ thấp kèm cảnh báo. Dùng min/max/avg/P95/P99 của giá trị từng phút; CPU đã làm mượt bởi rate 5m. Các rule mới không tự backfill. Nếu cần kiểm chứng lịch sử raw trước đó, dùng bản sao biểu thức tương đương re-evaluate trên lịch sử có đủ input qua subquery `(expression)[24h:1m]`, giới hạn một workload một lần. Không trộn series subquery và recording rules vào cùng số liệu báo cáo khi điều kiện lấy mẫu khác nhau.

## 6. Resource Optimization

### Percentile, max và cấu hình hiện tại

Dùng cửa sổ `window` mặc định 7d. Tất cả dòng bên dưới là Instant. Tạo cột config min/max để thấy Pod nào đang dùng cấu hình khác nhau trong rollout. Dựa trên config của container đang chạy ở mốc kết thúc truy vấn. Bổ sung số mẫu cấu hình so với expected để phát hiện trường hợp chỉ một phần Pod có cấu hình.

```promql
quantile_over_time(0.95, lab:deployment_container_peak_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}]) * 1000
quantile_over_time(0.99, lab:deployment_container_peak_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}]) * 1000
max_over_time(lab:deployment_container_peak_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}]) * 1000
count_over_time(lab:deployment_container_peak_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}])
min by (cluster,namespace,deployment,container) (lab:deployment_container_cpu_requests:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) * 1000
max by (cluster,namespace,deployment,container) (lab:deployment_container_cpu_requests:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) * 1000
count by (cluster,namespace,deployment,container) (lab:deployment_container_cpu_requests:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"} > 0)
100 * quantile_over_time(0.95, lab:deployment_container_peak_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}]) / on(cluster,namespace,deployment,container) (min by (cluster,namespace,deployment,container) (lab:deployment_container_cpu_requests:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) > 0)
min by (cluster,namespace,deployment,container) (lab:deployment_container_cpu_limits:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) * 1000
max by (cluster,namespace,deployment,container) (lab:deployment_container_cpu_limits:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) * 1000
count by (cluster,namespace,deployment,container) (lab:deployment_container_cpu_limits:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"} > 0)
100 * quantile_over_time(0.95, lab:deployment_container_peak_cpu:cores{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}]) / on(cluster,namespace,deployment,container) (min by (cluster,namespace,deployment,container) (lab:deployment_container_cpu_limits:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) > 0)
quantile_over_time(0.95, lab:deployment_container_peak_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}]) / 1048576
quantile_over_time(0.99, lab:deployment_container_peak_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}]) / 1048576
max_over_time(lab:deployment_container_peak_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}]) / 1048576
count_over_time(lab:deployment_container_peak_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}])
min by (cluster,namespace,deployment,container) (lab:deployment_container_ram_requests:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) / 1048576
max by (cluster,namespace,deployment,container) (lab:deployment_container_ram_requests:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) / 1048576
count by (cluster,namespace,deployment,container) (lab:deployment_container_ram_requests:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"} > 0)
100 * quantile_over_time(0.95, lab:deployment_container_peak_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}]) / on(cluster,namespace,deployment,container) (min by (cluster,namespace,deployment,container) (lab:deployment_container_ram_requests:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) > 0)
min by (cluster,namespace,deployment,container) (lab:deployment_container_ram_limits:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) / 1048576
max by (cluster,namespace,deployment,container) (lab:deployment_container_ram_limits:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) / 1048576
count by (cluster,namespace,deployment,container) (lab:deployment_container_ram_limits:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"} > 0)
100 * quantile_over_time(0.95, lab:deployment_container_peak_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}]) / on(cluster,namespace,deployment,container) (min by (cluster,namespace,deployment,container) (lab:deployment_container_ram_limits:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) > 0)
count by (cluster,namespace,deployment,container) (lab:deployment_container:expected{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"})
```

Tỷ lệ hiển thị theo **config nhỏ nhất hiện tại**. Chỉ diễn giải khi mọi Pod running có config > 0, min=max, có coverage phù hợp và không có thay đổi cấu hình đáng kể trong cửa sổ. Nếu rollout mixed hoặc thiếu config, gắn nhãn riêng. Có thể dùng `changes()` trên chuỗi min/max đã thu theo thời gian hoặc kiểm tra rollout; metric không có không chứng minh rằng cấu hình ổn định.

### Tín hiệu bổ sung

- Throttling % là tỷ lệ CFS periods bị throttle trên tổng periods, theo container và cộng qua Pod. Dùng time series và đọc các đỉnh; CPU không bật CFS quota hoặc thiếu counter có thể ra N/A.
- RAM dùng working set. OOM signal có thể dùng `container_oom_events_total` nếu nguồn có; `last_terminated_reason` chỉ phản ánh lý do cuối và có thể còn tồn tại, không đếm lịch sử OOM. Đối chiếu Kubernetes events/restart khi lab kiểm tra.
- HPA lấy target Deployment từ KSM nếu metric có mặt; nếu thiếu, ghi evidence `kubectl get hpa` và panel đánh dấu nguồn chưa có. Khi HPA dùng CPU utilization, thay CPU request làm thay đổi mẫu số.

```promql
100 * sum by (cluster,namespace,deployment,container) ((max by (cluster,namespace,pod,container) (rate(container_cpu_cfs_throttled_periods_total{pod!="",container!="",container!="POD",cluster="${cluster}",namespace="${namespace}"}[5m])) * on(cluster,namespace,pod) group_left(deployment) lab:pod_deployment:info{deployment="${deployment}"}) and on(cluster,namespace,deployment,container,pod) lab:deployment_container:expected)
  / on(cluster,namespace,deployment,container) (sum by (cluster,namespace,deployment,container) ((max by (cluster,namespace,pod,container) (rate(container_cpu_cfs_periods_total{pod!="",container!="",container!="POD",cluster="${cluster}",namespace="${namespace}"}[5m])) * on(cluster,namespace,pod) group_left(deployment) lab:pod_deployment:info{deployment="${deployment}"}) and on(cluster,namespace,deployment,container,pod) lab:deployment_container:expected) > 0)

max by (cluster,namespace,deployment,container) (
  (max by (cluster,namespace,pod,container) (kube_pod_container_status_last_terminated_reason{cluster="${cluster}",namespace="${namespace}",reason="OOMKilled"} == 1) * on(cluster,namespace,pod) group_left(deployment) lab:pod_deployment:info{deployment="${deployment}"})
  and on(cluster,namespace,deployment,container,pod) lab:deployment_container:expected
)

max by (cluster,namespace,horizontalpodautoscaler) (kube_horizontalpodautoscaler_spec_max_replicas{cluster="${cluster}",namespace="${namespace}"})
  * on(cluster,namespace,horizontalpodautoscaler) group_left(deployment) max by (cluster,namespace,horizontalpodautoscaler,deployment) (
  label_replace(kube_horizontalpodautoscaler_info{cluster="${cluster}",namespace="${namespace}",scaletargetref_kind="Deployment",scaletargetref_name="${deployment}"}, "deployment", "$1", "scaletargetref_name", "(.+)")
)
```

Thêm selector job cAdvisor đã chốt ở T01 cho cả hai counter throttle. Xác nhận nhãn HPA trên phiên bản KSM thực tế.

### Tỷ lệ RAM max / limit và số phút kỳ vọng theo container

```promql
100 * max_over_time(lab:deployment_container_peak_ram:bytes{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}])
  / on(cluster,namespace,deployment,container) (min by (cluster,namespace,deployment,container) (lab:deployment_container_ram_limits:value{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}) > 0)

count_over_time(lab:deployment_container:expected_count{cluster="${cluster}",namespace="${namespace}",deployment="${deployment}"}[${window:raw}])
```

Độ phủ theo container = số mẫu peak / số phút kỳ vọng của cùng container, cùng cửa sổ. Khi không có mẫu kỳ vọng, hiển thị N/A.

### Ngưỡng gợi ý cho lab

| Tín hiệu | Gợi ý ban đầu |
|---|---|
| Độ phủ mục tiêu | ≥95% phút đủ dữ liệu, đồng thời lịch sử rules/workload đủ cho cửa sổ được chọn. P99 chỉ đọc như tín hiệu bổ sung, ưu tiên cửa sổ dài. |
| CPU request | P95/request < 40% → rà soát cấp dư nếu P99/max, throttle và HPA cho phép. ≥80% → kiểm tra tải đỉnh/HPA. |
| RAM request/limit | P95/request < 50% → cân nhắc rà soát request. Max/limit ≥85%, P99 cao hoặc có OOM → kiểm tra headroom trước khi giảm. |
| CPU limit | Throttle >10% kéo dài, ví dụ 15 phút → kiểm tra workload và độ trễ. CPU usage/limit thấp cũng có thể đi cùng throttle ngắn. |
| Trạng thái giữ lại | Thiếu metrics/config, rollout mixed, history ngắn hoặc HPA chưa rõ thì gắn trạng thái xem xét. Dashboard chỉ hỗ trợ đánh giá thủ công. |

## 7. Tài liệu tham khảo

- [Prometheus query functions](https://prometheus.io/docs/prometheus/latest/querying/functions/)
- [Prometheus recording rules](https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/)
- [kube-state-metrics Pod metrics](https://github.com/kubernetes/kube-state-metrics/blob/main/docs/metrics/workload/pod-metrics.md)
- [Grafana provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/)
- [Grafana Prometheus datasource](https://grafana.com/docs/grafana/latest/datasources/prometheus/)

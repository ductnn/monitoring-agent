# kubeopt — cài lên một cụm

Cụm cần có sẵn Prometheus (Prometheus Operator / kube-prometheus-stack) và Grafana có sidecar nạp dashboard.

## Thứ tự apply

```bash
# 1. Recording rules (sửa namespace và nhãn release trong file cho đúng cụm trước)
kubectl --context <cụm> apply -f apply/01-prometheus-rules.yaml

# 2. Dashboard
kubectl --context <cụm> apply -f apply/02-grafana-dashboards.yaml
```

## Kiểm tra

- Prometheus UI → Status → Rules: có group `kubeopt-k8s-resource`, các rule `OK`.
- Sau 2–3 phút, query `kubeopt:workload:inventory` có kết quả.
- Grafana: thư mục dashboard có 4 dashboard `kubeopt / 1. Cluster` … `4. Optimization`. Chọn datasource Prometheus ở biến đầu tiên.
- Số liệu tính từ lúc apply: cửa sổ 24h đầy sau 1 ngày, 7d sau 7 ngày.

## Gỡ

```bash
kubectl --context <cụm> delete -f apply/02-grafana-dashboards.yaml
kubectl --context <cụm> delete -f apply/01-prometheus-rules.yaml
```

## Ghi chú

- Nhãn `release` trong `01-prometheus-rules.yaml` phải khớp `ruleSelector` của Prometheus, nếu không rules không được nạp. Xem bằng:
  `kubectl get prometheus -A -o jsonpath='{.items[*].spec.ruleSelector}'`
- Prometheus cũ hơn 2.53: xóa dòng `query_offset: 1m` trong `01-prometheus-rules.yaml`.
- Prometheus không dùng Operator: lấy `kubeopt-rules.yaml` đưa vào `rule_files` của Prometheus.
- Grafana không có sidecar: import tay 4 file `*.json` qua Dashboards → New → Import.
- Sửa rules hoặc dashboard: sửa `kubeopt-rules.yaml` / `*.json` gốc, rồi cập nhật lại 2 file trong `apply/`.

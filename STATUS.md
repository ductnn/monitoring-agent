# Trạng thái thực thi

| Task | Trạng thái | Đầu ra / bằng chứng | Việc còn lại |
|---|---|---|---|
| T01 | DONE | `lab/inventory.tsv`, `lab/env.md`, `lab/manifests/fixture-scale-zero.yaml`, `evidence/T01.md` | Không có HPA (metric HPA vắng); chưa có `rule_files` → T02 |
| T02 | DONE | `prometheus/rules.yaml`, `prometheus/rules.test.yaml`, `prometheus/k8s/prometheus-config.cm.yaml`, `prometheus/LOAD_RULES.md`, `evidence/T02.md` | History `lab:*` từ 2026-12-02T04:43:15Z; chưa test stale live |
| T03 | DONE | `grafana/provisioning/`, `grafana/dashboards/cluster.json`, `grafana/build/`, `grafana/k8s/`, `evidence/T03.md` | Link → namespace kiểm ở T04; chưa xem trực quan (không có renderer) |
| T04 | DONE | `grafana/dashboards/namespace.json`, `grafana/build/namespace.py`, `prometheus/namespace-status.test.yaml`, `lab/manifests/fixture-{pending,warmup}.yaml`, `evidence/T04.md` | Link → deployment kiểm ở T05; chưa xem trực quan |
| T05 | DONE | `grafana/dashboards/deployment.json`, `grafana/build/deployment.py`, `prometheus/deployment-stats.test.yaml`, `evidence/T05.md` | 7d live PENDING (đủ 2026-12-09 11:43 +07); link → optimization kiểm ở T06 |
| T06 | DONE | `grafana/dashboards/optimization.json`, `grafana/build/optimization.py`, `prometheus/optimization.test.yaml`, `lab/manifests/fixture-{mixed,mixed-v2,hpa}.yaml`, `evidence/T06.md` | 7d live PENDING; chưa xem trực quan |
| T07 | DONE | `lab/RUNBOOK.md`, `lab/ACCEPTANCE.md`, `lab/acceptance_check.{sh,py}`, `lab/uninstall.sh`, `lab/manifests/fixture-multi.yaml`, `evidence/T07.md`, `evidence/T07-check.txt` | PENDING: 24h live (2026-12-03 11:43 +07), 7d live (2026-12-09 11:43 +07), xem trực quan |
| T08 | DONE | `lab/testing/manifests/`, `lab/testing/promtool/`, `lab/testing/RUNBOOK.md`, `lab/testing/evidence/`, `evidence/T08.md` | PENDING: 24h live T08 (2026-12-03 08:10Z), 7d (2026-12-09 08:10Z), xem trực quan; F1 cột OOM events luôn 0 (nguồn cAdvisor) |
| T09 | DONE | `grafana/build/*.py`, `grafana/dashboards/{deployment,optimization,namespace}.json`, `grafana/k8s/apply.sh`, `lab/testing/promtool/overview.test.yaml`, `lab/acceptance_check.py`, `evidence/T09.md` | PENDING: 24h/7d live, xem trực quan (row lặp, chọn All trên UI) |

## Checkpoint gần nhất

- Task và thời điểm: T09 DONE, 2026-12-02 09:35Z (16:35 +07)
- Context / cluster label / Grafana datasource UID: `dev` / `cluster="minikube-dev"` / `prometheus`; tầng 3/4 biến `deployment` multi + All (mặc định All) trong namespace
- Phiên bản và cấu hình đã chốt: selector `deployment=~"${deployment}"` (không dùng `:regex`); Overview mỗi dòng một Deployment; bảng 20 giá trị trong row lặp; Optimization Deployment × container + tóm tắt/tín hiệu; apply.sh server-side
- Kiểm chứng đạt và còn thiếu: fixture overview + toàn bộ fixture cũ PASS; một Deployment không đổi (161/161, 322/322, 171/171 @T_ref); All: số dòng = inventory 6/6 namespace, 0 lệch scope; acceptance ALL PASS; PENDING 24h/7d live, xem trực quan
- Đường dẫn output: `grafana/`, `lab/testing/evidence/t09-*.txt`, `evidence/T09.md`
- Lệnh hoặc prompt để tiếp tục: sau 2026-12-09 11:43 +07: `bash lab/acceptance_check.sh`; xem các URL ở `evidence/T09.md` §5

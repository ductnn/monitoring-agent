# kubeopt-recommender — Mô tả chi tiết cách hoạt động

> Trạng thái: **THIẾT KẾ — chờ review**. Bổ sung cho `AI_RECOMMENDATION_PLAN.md`.
> Bối cảnh: triển khai cho **hệ thống nội bộ công ty**, gọi LLM qua **LLM gateway nội bộ** (không gọi thẳng nhà cung cấp LLM).
> Ngày soạn: 2026-12-02.

---

## 0. Tóm tắt

`kubeopt-recommender` là một service chạy định kỳ. Mỗi lần chạy, nó:

1. **Liệt kê workload** cần xét (Deployment/StatefulSet…) trên các cluster được cấu hình.
2. **Thu thập số liệu** usage và config từ Prometheus (qua recording rules đã kiểm thử ở lab), cùng ngữ cảnh từ Kubernetes API.
3. **Lọc qua cổng chất lượng dữ liệu**. Ví dụ: thiếu config, mixed rollout, độ phủ < 95%, cửa sổ quá ngắn thì không ra con số.
4. **Tính đề xuất cơ sở bằng thuật toán cố định** (rule engine) cùng **biên an toàn** (giá trị thấp nhất và cao nhất được phép).
5. **Gửi gói bằng chứng qua LLM gateway** để LLM chọn hành động, đánh giá rủi ro và giải thích, trong biên đã cho.
6. **Kiểm tra và kẹp kết quả**. Nếu LLM lỗi thì dùng đề xuất cơ sở.
7. **Ghi kết quả** ra `/metrics` (Prometheus scrape → Grafana) và PostgreSQL (giải thích, lịch sử, duyệt).

Tool **chỉ đọc** cluster, **không bao giờ tự sửa** workload.

---

## 1. Khác biệt giữa lab và môi trường công ty

| Khía cạnh | Lab hiện tại | Nội bộ công ty — cách xử lý |
|---|---|---|
| Số cluster | 1 (`minikube-dev`) | Nhiều cluster. Mỗi series phải có label `cluster` ổn định (đã là quy ước từ T01) |
| Nguồn metrics | 1 Prometheus | Thường có tầng tập trung (Thanos / Mimir / VictoriaMetrics) → recommender query **một endpoint tập trung**. Nếu mỗi cluster có Prometheus riêng → cấu hình danh sách endpoint theo cluster |
| Recording rules | `kubeopt:*` trong Prometheus lab (đổi từ `lab:*` ngày 2026-12-02) | Giữ prefix `kubeopt:*`, deploy tới **mọi Prometheus thu thập cluster** (hoặc ruler của Thanos/Mimir). Phải chạy đủ 7d trước khi đề xuất có độ tin cậy cao |
| cAdvisor | Docker + cgroup v2, phải join qua `container_id` | containerd thường có sẵn `namespace/pod/container`. Rules lab đã có nhánh `or` cho đường nhãn gốc, cần kiểm lại trên từng loại cluster |
| Loại workload | Deployment | Giai đoạn 1: Deployment + StatefulSet. DaemonSet, CronJob/Job để giai đoạn sau (xem §3.2) |
| LLM | Gọi trực tiếp API | Gọi qua **LLM gateway công ty** (xem §5) |
| Bí mật | Secret K8s | Theo chuẩn công ty: Vault / External Secrets / CSI secret store |
| Chủ sở hữu workload | Không cần | Map namespace/workload → team (label/annotation) để lọc dashboard và gửi thông báo |
| Áp dụng đề xuất | Không | Không auto-apply. Sinh patch / PR vào repo GitOps của team (giai đoạn sau) |

---

## 2. Kiến trúc bên trong

```
                         ┌────────────────────────────── kubeopt-recommender ───────────────────────────────┐
                         │                                                                                    │
   cron nội bộ / API ───▶│  Scheduler ──▶ RunOrchestrator ───────────────────────────────────────────────┐    │
   POST /runs            │                    │                                                          │    │
                         │                    ▼                                                          │    │
 Kubernetes API(s) ◀─────│  Discovery   (workload, owner, HPA, opt-out, rollout)                         │    │
                         │                    │  WorkloadRef[]                                           │    │
 Prometheus/Thanos ◀─────│  Collector   (PromQL dùng chung với dashboard)                                │    │
                         │                    │  Evidence[]                                              │    │
                         │  Gate        (trạng thái 1–6 + điều kiện bổ sung)                             │    │
                         │                    │                                                          │    │
                         │  RuleEngine  (đề xuất cơ sở + biên an toàn)                                   │    │
                         │                    │  BaselineRec[]                                           │    │
                         │  Triage      (ca nào cần LLM, ca nào không)                                   │    │
                         │                    │                                                          │    │
 LLM gateway công ty ◀───│  LLMReasoner (PromptBuilder → GatewayAdapter → OutputParser)                  │    │
                         │                    │  LLMDecision[]                                           │    │
                         │  Guardrail   (validate, kẹp biên, fallback)                                   │    │
                         │                    │  FinalRec[]                                              │    │
 PostgreSQL ◀────────────│  Writers ─┬─ PostgresWriter (runs, recommendations, evidence, feedback)       │    │
 Prometheus scrape ─────▶│           ├─ MetricsRegistry (/metrics)                                       │    │
 Grafana API ◀───────────│           ├─ AnnotationWriter (tùy chọn)                                      │    │
 Chat/Email ◀────────────│           └─ Notifier (tùy chọn)                                              │    │
                         │                                                                                │    │
 Người duyệt ───────────▶│  HTTP API: /metrics /healthz /api/... /feedback (/mcp ở giai đoạn sau)  ◀──────┘    │
                         └────────────────────────────────────────────────────────────────────────────────────┘
```

Mỗi module là một lớp Python có input/output là kiểu dữ liệu rõ ràng (pydantic), test riêng được. Không module nào cần biết module sau nó làm gì.

---

## 3. Vòng đời một lần chạy

```
Scheduler        Orchestrator      Discovery/Collector     RuleEngine     LLM gateway        Postgres / metrics
    │ tick (02:00)      │                    │                   │               │                    │
    │──────────────────▶│ lấy lock, tạo run_id                   │               │                    │
    │                   │───── list workload ▶│                   │               │                    │
    │                   │◀──── WorkloadRef[] ─│                   │               │                    │
    │                   │───── PromQL (theo lô namespace) ───────▶│               │                    │
    │                   │◀──── Evidence[] ────│                   │               │                    │
    │                   │ Gate (1–6)          │                   │               │                    │
    │                   │──────────────────────────────────────▶ │ baseline+biên │                    │
    │                   │ Triage                                  │               │                    │
    │                   │───────────────── request (song song, giới hạn N) ─────▶│                    │
    │                   │◀──────────────── JSON decision / lỗi ──────────────────│                    │
    │                   │ Guardrail, fallback                                                          │
    │                   │──────────────────────────────────────────────────────────────── ghi run ───▶│
    │                   │ publish metrics (đổi snapshot nguyên khối), nhả lock                         │
```

### 3.1. Kích hoạt và khóa

- **Lịch**: mặc định 1 lần/ngày, ngoài giờ cao điểm (vd 02:00 +07). Cấu hình bằng cron expression.
- **Chạy tay**: `POST /api/runs` với phạm vi tùy chọn (`cluster`, `namespace`, `workload`). Dùng khi team muốn xem đề xuất ngay sau khi đổi config.
- **Khóa**: chỉ một run toàn cục tại một thời điểm, khóa bằng `pg_advisory_lock` trong PostgreSQL. Vì vậy chạy 2 replica để HA vẫn an toàn: replica nào lấy được khóa thì chạy.
- Mỗi run có `run_id` (UUID), `started_at`, `scope`, `config_hash` (hash chính sách sizing + prompt version + model). Nhờ đó biết mọi đề xuất được tạo bằng chính sách nào.

### 3.2. Discovery — xác định workload cần xét

Nguồn: Kubernetes API (ServiceAccount read-only, mỗi cluster một kubeconfig/token), hoặc lấy hoàn toàn từ kube-state-metrics qua Prometheus nếu không muốn recommender kết nối tới từng cluster.

> **Khuyến nghị**: giai đoạn 1 lấy inventory **từ KSM qua Prometheus** (`kube_deployment_*`, `kube_statefulset_*`, `kube_horizontalpodautoscaler_*`, `kube_*_annotations`/`labels`). Như vậy recommender chỉ cần đường mạng tới Prometheus tập trung. Chỉ thêm kết nối K8s API khi cần thông tin KSM không có, ví dụ events.

Với mỗi workload, thu:

| Trường | Nguồn | Dùng để |
|---|---|---|
| `cluster, namespace, kind, name, containers[]` | KSM / API | Khóa định danh |
| `owner_team` | label namespace/workload (vd `team=`) | Lọc dashboard, gửi thông báo |
| `opt_out` | annotation `kubeopt.io/ignore: "true"` | Bỏ qua (vẫn ghi `status=ignored`) |
| `policy_override` | annotation `kubeopt.io/headroom-cpu`, `kubeopt.io/min-memory`… | Team tự chỉnh chính sách cho workload đặc thù |
| `created_at`, `last_rollout_at` | KSM | Cửa sổ dữ liệu hợp lệ (không lấy dữ liệu trước lần đổi config) |
| `replicas` desired/available | KSM | Ước tính tiết kiệm |
| HPA: metric, target, min/max replicas | KSM (`kube_horizontalpodautoscaler_spec_*`) | Cảnh báo tương tác HPA (§3.5) |
| `image` (chỉ repo:tag) | KSM `kube_pod_container_info` | Gợi ý runtime (JVM, Node, Go) cho LLM |
| QoS class | suy ra từ request/limit | Ngữ cảnh |

**Loại workload:**

- **Deployment**: dùng nguyên logic lab, Pod ← ReplicaSet ← Deployment.
- **StatefulSet**: tương tự, owner trực tiếp là StatefulSet. Cần bổ sung recording rule `kubeopt:pod_workload:info` tổng quát với label `workload_kind`.
- **DaemonSet** (sau): usage phụ thuộc node, nên dùng peak per-container như Deployment, nhưng tiết kiệm nhân với số node.
- **CronJob/Job** (sau): Pod sống ngắn nên thống kê theo **lần chạy**, không theo phút. Cần logic riêng.

### 3.3. Collector — thu số liệu

Nguyên tắc: **dùng đúng các biểu thức PromQL của dashboard** để số trên Grafana và số AI nhìn thấy trùng nhau. Tách biểu thức trong `grafana/build/optimization.py` ra module chung `kubeopt_queries` (Python). Cả script build dashboard và recommender cùng import module này.

**Cửa sổ:** `7d` (chính), `24h` (để phát hiện thay đổi gần đây). Thời điểm kết thúc `T_end` cố định cho cả run, nên các query trong run nhất quán và có thể chạy lại.

**Truy vấn theo lô:** query theo `cluster + namespace`, không query từng container, để giảm tải Prometheus. Có giới hạn đồng thời (vd 4 query song song) và timeout từng query (vd 60s).

Các nhóm số liệu cho mỗi `(cluster, namespace, workload, container)`:

| Nhóm | Biểu thức (rút gọn) |
|---|---|
| Usage peak CPU | `quantile_over_time(q, kubeopt:workload_container_peak_cpu:cores[7d])` với q = 0.5/0.9/0.95/0.99, `max_over_time(...)` |
| Usage peak RAM | tương tự với `..._peak_ram:bytes` |
| Số mẫu, độ phủ | `count_over_time(peak[7d])` / `count_over_time(expected_count[7d])` (công thức `coverage()` hiện có) |
| Config hiện tại | `min/max by (...) (kubeopt:workload_container_{cpu,ram}_{requests,limits}:value)`, số Pod có config |
| Config có đổi trong cửa sổ | `max_over_time(max(...)[7d:1m]) != min_over_time(min(...)[7d:1m])` |
| Throttle | `rate(container_cpu_cfs_throttled_periods_total[5m]) / rate(container_cpu_cfs_periods_total[5m])`, lấy P95 và max trong 7d |
| OOM | `kube_pod_container_status_last_terminated_reason{reason="OOMKilled"}`, `increase(kube_pod_container_status_restarts_total[7d])`, và `container_oom_events_total` nếu cluster có nguồn tin cậy |
| Replicas | min/avg/max của `kube_deployment_status_replicas_available` trong 7d |
| Hình dạng chuỗi | `max_over_time(peak[1h])` lấy mẫu mỗi 1h → 168 điểm/7d, làm tròn 2 chữ số có nghĩa |
| Xu hướng | độ dốc hồi quy tuyến tính của RAM 7d (`deriv()` trên chuỗi 1h), để nhận biết nghi leak |

Kết quả là một `Evidence` cho mỗi container (ví dụ đầy đủ ở §6.1).

### 3.4. Gate — cổng chất lượng dữ liệu

Dùng lại 6 trạng thái của dashboard tầng 4 và thêm vài điều kiện:

| Mã | Điều kiện | Hành vi |
|---|---|---|
| 1 | Thiếu config (có Pod không đặt request/limit) | `action=set_config`: rule engine đề xuất giá trị khởi điểm từ usage, risk ≥ medium |
| 2 | Mixed (các Pod khác config) | `insufficient_data`, lý do “đang rollout / kẹt rollout” |
| 3 | Config đổi trong cửa sổ | Thu hẹp cửa sổ về sau `last_rollout_at`. Nếu cửa sổ mới < 3d thì `insufficient_data` |
| 4 | Độ phủ < 95% | `insufficient_data` (nếu 80–95% thì vẫn tính nhưng `confidence` tối đa 0.5) |
| 5 | Không chạy hiện tại (replicas = 0) | `skip` |
| 6 | Đủ điều kiện | Đi tiếp |
| + | Workload tuổi < 3d | `insufficient_data` |
| + | `opt_out` | `ignored` |

Các ca không qua cổng **không gửi LLM**. Vẫn ghi vào DB để dashboard hiển thị lý do.

### 3.5. RuleEngine — đề xuất cơ sở và biên an toàn

Chính sách mặc định (cấu hình được toàn cục, ghi đè được theo namespace/annotation):

**CPU**
- `cpu_request_base = round_up(P95_7d × (1 + headroom_cpu), step_cpu)`, với `headroom_cpu = 0.15`, `step_cpu = 5m` (< 100m) hoặc `10m`, sàn `min_cpu = 10m`.
- `cpu_limit_base`: theo chính sách công ty, chọn một:
  - `none`: không đặt limit (tránh throttle). Khuyến nghị cho workload thường.
  - `ratio`: `max(P99_7d × 1.5, cpu_request_base × limit_ratio)`.
  - Throttle P95 > 5% thì **không được giảm** limit hiện tại.

**RAM**
- `mem_request_base = round_up(max(P99_7d, P95_7d × 1.1) × (1 + headroom_mem), step_mem)`, với `headroom_mem = 0.15`, `step_mem = 16Mi`, sàn `min_mem = 32Mi`.
- `mem_limit_base = round_up(max(max_7d × 1.25, mem_request_base), step_mem)`.
- Có OOMKilled hoặc restart do OOM trong cửa sổ thì `mem_request` và `mem_limit` **chỉ được tăng**, tối thiểu +25% so với hiện tại.

**Biên an toàn** (LLM chỉ được chọn trong khoảng này):

| Trường | Cận dưới | Cận trên |
|---|---|---|
| `cpu_request` | `max(base, hiện_tại × 0.5)` (giảm tối đa 50%/lần) | `max(hiện_tại, P99 × 1.5)` |
| `mem_request` | `max(base, P99_7d, hiện_tại × 0.5)` | `max(hiện_tại, max_7d × 1.5)` |
| `mem_limit` | `max(max_7d × 1.1, mem_request)` (không bao giờ < max quan sát) | `max(hiện_tại, max_7d × 2)` |
| `cpu_limit` | `none`, hoặc ≥ `max(P99, cpu_request)` | — |

**Tương tác HPA** (tính sẵn cho LLM):
- Nếu HPA scale theo CPU utilization với target `t`: `util_mới = avg_usage / cpu_request_mới`. Ước tính `replicas_mới ≈ replicas_hiện_tại × util_mới / t`, kẹp trong `[minReplicas, maxReplicas]`.
- Nếu replicas ước tính chạm `maxReplicas` thì gắn cờ `hpa_saturation_risk`.
- Ghi `savings_net = savings_request − chi_phí_replica_tăng_thêm`. Giảm request mà HPA scale thêm Pod có thể không tiết kiệm.

**Ước tính tiết kiệm:** `Δrequest × replicas_avg_7d`, tính cho cả CPU (cores) và RAM (bytes). Nếu công ty có đơn giá nội bộ (chargeback) thì quy ra tiền.

Kết quả: `BaselineRec { values, bounds, flags[], savings }`.

### 3.6. Triage — ca nào cần LLM

Không phải ca nào cũng cần LLM. Gọi LLM chỉ khi có giá trị, để tiết kiệm chi phí và giảm phụ thuộc vào gateway:

| Ca | Gửi LLM? | Lý do |
|---|---|---|
| Đề xuất cơ sở lệch < 10% so với hiện tại, không có cờ | Không | `action=keep`, giải thích bằng template |
| Có cờ: OOM, throttle, HPA, xu hướng RAM tăng, spike (P99/P50 > 3), config đổi gần đây, mixed image | **Có** | Cần phán đoán |
| Lệch ≥ 10% không có cờ | **Có** (hoặc chỉ dùng template nếu muốn rẻ) | Cần giải thích cho người duyệt |
| Không qua Gate | Không | Lý do đã rõ |

Có ngân sách cứng mỗi run, ví dụ tối đa 500 lượt gọi hoặc N token. Khi vượt, các ca còn lại dùng đề xuất cơ sở và ghi `source=rule_engine_budget`.

### 3.7. PromptBuilder

Prompt có 3 phần, sắp theo thứ tự **ổn định trước, thay đổi sau** để tận dụng prompt caching nếu gateway hỗ trợ:

1. **System prompt (cố định, có version `prompt_version`)**
   - Vai trò: kỹ sư SRE thẩm định đề xuất sizing.
   - Ý nghĩa các trường evidence, đơn vị (CPU millicores, RAM MiB).
   - Quy tắc cứng: chỉ chọn giá trị trong `bounds`; RAM limit không dưới max quan sát; có OOM thì không giảm RAM; khi nghi ngờ thì chọn `investigate`.
   - Hướng dẫn nhận diện mẫu: spike định kỳ, xu hướng tăng (leak), JVM (heap cố định nên RAM phẳng cao, giảm request RAM rủi ro nếu không đổi `-Xmx`), HPA.
   - Giới hạn nguồn dữ liệu riêng của cluster (vd OOM counter không tin cậy).
   - Yêu cầu: trả lời **tiếng Việt**, ngắn, đúng JSON schema.
2. **Chính sách đang áp dụng** (headroom, limit policy, override của namespace). Thay đổi theo namespace nên đặt sau system prompt.
3. **Evidence của một container**, JSON đã chuẩn hóa: key sắp xếp cố định, số làm tròn, chuỗi 168 điểm.

**Tối thiểu hóa và ẩn danh dữ liệu** (bật/tắt theo chính sách công ty):
- Thay `cluster/namespace/workload/container` bằng mã giả `c1/ns3/w12/ctr1` trước khi gửi, và lưu bảng map trong bộ nhớ của run. LLM không cần tên thật để suy luận.
- `image` chỉ giữ phần nhận diện runtime (vd `eclipse-temurin:21`), bỏ registry nội bộ.
- **Không bao giờ gửi**: env, args, configmap, secret, log, annotation tự do, IP, hostname node.

Mỗi container là một request độc lập. Không gộp nhiều container vào một prompt, để lỗi của một ca không kéo theo ca khác và có thể retry riêng.

### 3.8. Gọi LLM gateway

Chi tiết tích hợp ở §5. Tóm tắt luồng:

1. `GatewayAdapter.complete(prompt, schema, metadata)`.
2. Gắn header định danh theo quy định gateway: ứng dụng, team, môi trường, `run_id`. Dùng cho cost attribution và audit.
3. Giới hạn đồng thời (vd 8 request song song) và rate limit phía client (token bucket) thấp hơn quota gateway cấp.
4. Timeout từng request (vd 120s), retry có backoff + jitter cho 429/5xx/timeout (tối đa 3 lần, tôn trọng `Retry-After`).
5. Không retry khi gặp 400 (request sai), 401/403 (sai cấu hình) hoặc bị gateway chặn vì chính sách nội dung. Ghi lỗi và fallback.
6. Ghi nhận token in/out và độ trễ từ response (hoặc header của gateway) vào metrics.

### 3.9. Guardrail — kiểm tra đầu ra

Thứ tự:

1. **Parse**: đầu ra phải là JSON đúng schema (§6.2). Nếu sai thì **retry 1 lần** kèm thông báo lỗi schema. Sai tiếp thì fallback.
2. **Đổi tên giả về tên thật**.
3. **Kẹp biên**: giá trị nằm ngoài `bounds` thì kẹp lại và ghi `guardrail_clamped=true`. Nếu kẹp nhiều trường thì hạ `confidence`.
4. **Quy tắc cứng** (kiểm lại độc lập với prompt):
   - Có OOM mà `action=decrease` RAM thì đổi thành `keep` và ghi vi phạm.
   - `mem_limit < max_7d` thì nâng lên cận dưới.
   - `mem_limit < mem_request` thì nâng `mem_limit`.
5. **Nhất quán hành động**: `action` phải khớp hướng thay đổi của các giá trị. Ví dụ `decrease` mà mọi giá trị ≥ hiện tại thì đổi thành `keep`.
6. **Làm tròn** theo `step_cpu/step_mem`.
7. **Sinh patch**: `kubectl patch` JSON + snippet YAML (`resources:`) cho container. Có thể sinh thêm Helm values nếu workload có annotation chỉ đường dẫn values.

Fallback luôn có sẵn: `FinalRec` từ `BaselineRec` với `source=rule_engine`, giải thích bằng template ("P95 7 ngày = 42m, request hiện tại 500m → đề xuất 50m…").

### 3.10. Lưu và xuất kết quả

**Idempotent:** mọi bản ghi gắn `run_id`. Bảng `recommendations_latest` (hoặc view) trỏ tới run **thành công gần nhất** cho từng container. Run lỗi giữa chừng không ghi đè kết quả cũ.

**PostgreSQL** (sơ đồ ở §6.3): `runs`, `recommendations`, `evidence` (JSONB, giữ 90 ngày), `llm_calls` (metadata, không lưu nguyên prompt nếu chính sách cấm), `feedback`.

**`/metrics`:**
- Snapshot đề xuất được thay **nguyên khối** khi run kết thúc. Prometheus không bao giờ scrape thấy nửa cũ nửa mới.
- Series của container không còn tồn tại sẽ biến mất.
- Tên metric như `AI_RECOMMENDATION_PLAN.md` §2.1, thêm label `workload_kind`, `owner_team`.

**Grafana annotation** (tùy chọn): một annotation cho mỗi run, tag `kubeopt`.

### 3.11. Thông báo (tùy chọn)

Sau run, gom theo `owner_team` và gửi digest qua kênh chat/email nội bộ: “Team X có 5 đề xuất giảm (tiết kiệm ~2.1 core, 6 GiB), 1 đề xuất tăng do OOM”, kèm link dashboard tầng 5 đã lọc sẵn. Đề xuất `increase` do OOM có thể gửi ngay, không chờ digest.

### 3.12. Feedback

- Người duyệt bấm **Chấp nhận / Từ chối / Đã áp dụng** trên trang của recommender. Có thể đăng nhập qua SSO công ty (OIDC, sau reverse proxy có sẵn).
- Tự phát hiện **đã áp dụng**: run sau thấy config hiện tại ≈ giá trị đề xuất thì đánh `applied` và lưu mốc thời gian.
- **Hậu kiểm** 7d sau khi áp dụng: so usage/throttle/OOM trước và sau. Nếu xấu đi thì đề xuất tiếp theo bị gắn cờ và báo team.
- Lý do từ chối được thống kê để chỉnh chính sách/prompt. Không đưa tự động vào prompt.

---

## 4. Thời gian và tải (ước tính, cần đo)

| Quy mô | Query Prometheus | Gọi LLM (sau triage ~30–50%) | Thời gian run |
|---|---|---|---|
| Lab (~30 container) | ~20 query lô | ~10–15 | < 2 phút |
| 1.000 container | ~200–400 query lô | ~300–500 | 10–30 phút (bị chặn bởi quota gateway) |
| 10.000 container | chia shard theo cluster | cần ngân sách/run, ưu tiên ca có tiết kiệm lớn hoặc có OOM | chạy theo cluster, lệch giờ |

Tải chủ yếu nằm ở query `quantile_over_time(...[7d])` trên Prometheus tập trung. Nếu nặng, thêm recording rule tính sẵn P95/P99 theo giờ rồi lấy tổng hợp 7d trên đó (đổi độ chính xác lấy tốc độ, ghi rõ trong tài liệu).

---

## 5. Tích hợp LLM gateway nội bộ

### 5.1. Thông tin cần hỏi team platform/AI trước khi code

| # | Câu hỏi | Ảnh hưởng đến thiết kế |
|---|---|---|
| 1 | Gateway expose giao thức nào: **Anthropic Messages API passthrough**, **OpenAI-compatible** (`/v1/chat/completions`), hay API riêng? | Chọn adapter (§5.2) |
| 2 | Có những model nào, tên/alias ra sao (vd `claude-opus-5-5`, `claude-sonnet-5-5`, model nội bộ)? Có alias theo tier (`default`, `cheap`) không? | Cấu hình model, không hardcode tên |
| 3 | Xác thực: API key theo ứng dụng, OAuth2 client credentials, mTLS, hay token workload (SPIFFE/K8s SA)? | Cách mount secret, refresh token |
| 4 | Header bắt buộc để định danh ứng dụng/team, phân bổ chi phí? | `GatewayAdapter` gắn header cố định |
| 5 | Quota/rate limit cho ứng dụng (RPM, TPM, ngân sách/tháng)? | Giới hạn đồng thời, ngân sách mỗi run |
| 6 | Gateway có hỗ trợ: **structured output / JSON schema**, **tool use**, **prompt caching**, **batch API**, **streaming**? | Bật/tắt tính năng (§5.3) |
| 7 | Chính sách dữ liệu: gateway có log prompt/response không, lưu bao lâu, có lọc PII không, dữ liệu hạ tầng (tên namespace…) được phân loại mức nào, được gửi ra nhà cung cấp bên ngoài không? | Bật ẩn danh hóa, lưu prompt hay không |
| 8 | Gateway có chặn nội dung (guardrail riêng) không, mã lỗi trả về khi chặn? | Phân loại lỗi không retry |
| 9 | Endpoint nội bộ, CA certificate riêng, proxy egress? | Cấu hình TLS, NetworkPolicy |
| 10 | Có môi trường staging/sandbox của gateway để chạy eval không? | Chạy eval không tốn quota prod |

### 5.2. Adapter

Một interface, nhiều cài đặt. Chọn bằng cấu hình:

```python
class GatewayAdapter(Protocol):
    def complete(self, req: LLMRequest) -> LLMResponse: ...
    # LLMRequest: system, policy_block, evidence_block, json_schema, model, max_tokens, metadata(run_id, team...)
    # LLMResponse: text | parsed_json, usage(in/out/cached), latency_ms, model_used, raw_status
```

| Adapter | Khi nào dùng | Cách cài đặt |
|---|---|---|
| `anthropic_passthrough` | Gateway chuyển tiếp nguyên Anthropic Messages API | SDK chính thức `anthropic` với `base_url` trỏ tới gateway, header/xác thực theo gateway. Dùng được structured outputs, prompt caching, batch **nếu** gateway cho đi qua |
| `openai_compatible` | Gateway chuẩn hóa mọi model về định dạng OpenAI (phổ biến với LiteLLM, Kong AI Gateway…) | Client HTTP theo định dạng gateway công bố. Dùng `response_format: json_schema` nếu gateway hỗ trợ, nếu không thì yêu cầu JSON trong prompt và tự validate |
| `custom_http` | Gateway có API riêng | Viết theo tài liệu gateway |
| `fake` | Test và eval offline | Trả đáp án ghi sẵn theo case id |

Phần còn lại của hệ thống không biết đang dùng adapter nào. Đổi gateway hoặc model chỉ cần đổi cấu hình.

### 5.3. Tính năng có điều kiện

| Tính năng | Nếu gateway hỗ trợ | Nếu không |
|---|---|---|
| Structured output (JSON schema) | Bật, gần như không lỗi parse | Prompt yêu cầu JSON + validate + retry 1 lần + fallback |
| Prompt caching | Đánh dấu cache sau system prompt + policy | Không sao, chỉ tốn token hơn |
| Batch API | Gửi cả run theo batch (rẻ hơn, không cần realtime) | Gọi đồng bộ với giới hạn đồng thời |
| Thinking/effort | Cấu hình `effort` (bắt đầu `medium`) | Bỏ qua |
| Fallback model phía gateway | Để gateway lo | Recommender chỉ fallback về rule engine, không tự đổi model |

### 5.4. Cấu hình ví dụ

```yaml
llm:
  enabled: true
  adapter: anthropic_passthrough          # anthropic_passthrough | openai_compatible | custom_http | fake
  base_url: https://llm-gateway.internal.example/anthropic
  auth:
    type: bearer_from_file                # bearer_from_file | oauth2_client_credentials | mtls
    token_file: /var/run/secrets/kubeopt/llm-token
  ca_bundle: /etc/ssl/company-ca.pem
  headers:                                # theo quy định gateway (ví dụ)
    X-App-Id: kubeopt-recommender
    X-Cost-Center: platform-sre
  model: claude-opus-5-5                  # hoặc alias gateway; đổi sau khi có kết quả eval
  max_output_tokens: 2000
  effort: medium
  features:
    structured_output: true
    prompt_caching: true
    batch: false
  limits:
    concurrency: 8
    requests_per_minute: 60               # thấp hơn quota gateway
    max_calls_per_run: 500
    timeout_seconds: 120
    retries: 3
  privacy:
    pseudonymize_names: true
    store_prompts: false                  # chỉ lưu hash + metadata
```

### 5.5. Quan sát và chi phí

- Metrics: `kubeopt_llm_requests_total{status}`, `kubeopt_llm_tokens_total{type=input|output|cached}`, `kubeopt_llm_latency_seconds` (histogram), `kubeopt_llm_fallback_total{reason}`, `kubeopt_guardrail_clamped_total{field}`.
- Đối soát định kỳ với báo cáo chi phí của gateway (cùng `X-App-Id`).
- Cảnh báo:
  - Tỷ lệ fallback > 20% trong một run.
  - Không có run thành công trong 26h.
  - Token/run tăng đột biến > 2× trung bình 7 run.

---

## 6. Dữ liệu

### 6.1. Evidence (gửi LLM, sau ẩn danh)

```json
{
  "id": "c1/ns3/w12/ctr1",
  "kind": "Deployment",
  "runtime_hint": "eclipse-temurin:21",
  "window": {"days": 7, "coverage_pct": 99.2, "since_last_rollout_days": 12},
  "replicas": {"min": 3, "avg": 3.4, "max": 6},
  "hpa": {"metric": "cpu", "target_util_pct": 70, "min": 3, "max": 8},
  "cpu_m": {"p50": 35, "p90": 80, "p95": 110, "p99": 260, "max": 410,
            "request": 500, "limit": 1000, "throttle_p95_pct": 0.4},
  "mem_mi": {"p50": 610, "p95": 640, "p99": 655, "max": 671, "trend_mi_per_day": 1.2,
             "request": 1024, "limit": 1024, "oom_killed_7d": 0, "restarts_7d": 0},
  "series_1h": {"cpu_m": [40, 38, "…168 điểm"], "mem_mi": [602, 605, "…"]},
  "baseline": {"cpu_request_m": 130, "cpu_limit_m": null, "mem_request_mi": 768, "mem_limit_mi": 848},
  "bounds": {"cpu_request_m": [250, 500], "mem_request_mi": [655, 1024], "mem_limit_mi": [739, 1342]},
  "flags": ["hpa_cpu", "cpu_spiky"],
  "hpa_estimate": {"cpu_request_m": 250, "est_replicas": 4.1, "hits_max": false},
  "policy": {"headroom_cpu": 0.15, "headroom_mem": 0.15, "cpu_limit_policy": "none"}
}
```

Lưu ý `bounds.cpu_request_m` = `[250, 500]`: cận dưới bị chặn bởi quy tắc giảm tối đa 50%/lần, nên đề xuất cơ sở 130m sẽ bị kẹp. LLM thấy cả hai số và giải thích cho người duyệt rằng cần giảm nhiều đợt.

### 6.2. Output schema (LLM phải trả)

```json
{
  "type": "object",
  "additionalProperties": false,
  "required": ["action", "cpu_request_m", "cpu_limit_m", "mem_request_mi", "mem_limit_mi",
               "risk", "confidence", "summary", "reasons", "warnings"],
  "properties": {
    "action":         {"enum": ["decrease", "increase", "keep", "investigate"]},
    "cpu_request_m":  {"type": "integer"},
    "cpu_limit_m":    {"type": ["integer", "null"]},
    "mem_request_mi": {"type": "integer"},
    "mem_limit_mi":   {"type": "integer"},
    "risk":           {"enum": ["low", "medium", "high"]},
    "confidence":     {"type": "number", "minimum": 0, "maximum": 1},
    "summary":        {"type": "string", "maxLength": 200},
    "reasons":        {"type": "array", "items": {"type": "string"}, "maxItems": 5},
    "warnings":       {"type": "array", "items": {"type": "string"}, "maxItems": 5}
  }
}
```

Ví dụ trả về cho evidence trên:

```json
{
  "action": "decrease",
  "cpu_request_m": 250, "cpu_limit_m": null,
  "mem_request_mi": 768, "mem_limit_mi": 896,
  "risk": "medium", "confidence": 0.7,
  "summary": "Giảm CPU request 500m→250m (đợt 1), RAM 1024→768Mi; bỏ CPU limit.",
  "reasons": ["CPU P95 7 ngày 110m, chỉ 22% request.",
              "RAM phẳng quanh 610–671Mi, xu hướng ~1Mi/ngày, không OOM."],
  "warnings": ["HPA theo CPU 70%: request 250m làm utilization tăng, ước tính ~4 replica (max 8).",
               "Runtime JVM: kiểm tra -Xmx/MaxRAMPercentage trước khi giảm RAM limit."]
}
```

### 6.3. PostgreSQL (rút gọn)

```sql
runs(run_id uuid pk, started_at, finished_at, status, scope jsonb, config_hash, prompt_version,
     model, t_end, stats jsonb)

recommendations(id bigserial pk, run_id fk, cluster, namespace, workload_kind, workload, container,
     owner_team, gate_status, action, source,               -- llm | rule_engine | rule_engine_budget | rule_engine_fallback
     current jsonb, baseline jsonb, bounds jsonb, final jsonb,
     risk, confidence, summary, reasons jsonb, warnings jsonb,
     guardrail jsonb, savings_cpu_cores, savings_mem_bytes, patch_yaml text,
     unique(run_id, cluster, namespace, workload_kind, workload, container))

evidence(rec_id fk pk, payload jsonb)                       -- giữ 90 ngày

llm_calls(id, rec_id fk, adapter, model, status, attempts, input_tokens, output_tokens,
     cached_tokens, latency_ms, prompt_sha256, error)

feedback(id, cluster, namespace, workload_kind, workload, container, rec_id fk,
     decision,                                              -- accepted | rejected | applied
     actor, note, created_at)

view recommendations_latest  -- bản ghi của run thành công gần nhất theo khóa container
```

Grafana dùng user PostgreSQL **chỉ đọc**, chỉ được truy cập `recommendations_latest`, `runs`, `feedback`.

---

## 7. HTTP API của tool

| Endpoint | Mục đích | Quyền |
|---|---|---|
| `GET /metrics` | Prometheus scrape | Nội bộ cluster |
| `GET /healthz`, `/readyz` | Probe (ready khi có kết nối DB + đã nạp snapshot gần nhất) | — |
| `POST /api/runs` | Chạy tay theo phạm vi | Nhóm SRE (SSO) |
| `GET /api/runs/{id}` | Trạng thái run | Đọc |
| `GET /api/recommendations?cluster=&namespace=&team=` | Danh sách đề xuất mới nhất | Đọc |
| `GET /api/recommendations/{id}` | Chi tiết + evidence + patch | Đọc |
| `POST /api/recommendations/{id}/feedback` | Chấp nhận/từ chối | Owner team (SSO) |
| `GET /ui/...` | Trang duyệt đơn giản, link từ Grafana | SSO |
| `/mcp` (giai đoạn sau) | MCP read-only cho hỏi đáp | Theo chính sách công ty |

---

## 8. Vận hành

### 8.1. Triển khai

- **Helm chart** `kubeopt-recommender`: Deployment (2 replica, khóa Postgres đảm bảo một run), Service, ServiceMonitor/scrape config, ConfigMap (policy + prompt), Secret (qua cơ chế secret của công ty), NetworkPolicy, PodDisruptionBudget.
- **Đặt ở đâu**: một instance tập trung ở cluster platform, query Prometheus/Thanos tập trung. Nếu không có tầng tập trung thì triển khai mỗi cluster một instance, ghi về Postgres chung.
- Resource cho chính tool: khởi điểm 100m/256Mi. Tool cũng tự đề xuất cho chính nó.

### 8.2. Quyền

- **Kubernetes** (chỉ khi dùng K8s API): ClusterRole `get/list/watch` trên `pods, deployments, statefulsets, replicasets, horizontalpodautoscalers, namespaces, events`. **Không** có `secrets`, `configmaps`, không có verb ghi.
- **Prometheus**: quyền đọc (tenant read nếu Mimir multi-tenant).
- **Grafana**: service account Editor chỉ cho folder annotation (nếu dùng), datasource Postgres read-only.
- **NetworkPolicy egress**: chỉ tới Prometheus/Thanos, Postgres, LLM gateway, (tùy chọn) K8s API, Grafana, kênh thông báo.

### 8.3. Chế độ lỗi

| Lỗi | Hành vi |
|---|---|
| Prometheus timeout một lô | Retry 2 lần. Vẫn lỗi thì namespace đó `collect_failed`, giữ kết quả run trước, run được đánh `partial` |
| Gateway down / hết quota | Toàn bộ ca dùng rule engine (`source=rule_engine_fallback`), dashboard vẫn có số, cảnh báo fallback |
| LLM trả sai schema | Retry 1 lần, sau đó fallback ca đó |
| Postgres down | Run thất bại, `/metrics` giữ snapshot cũ, cảnh báo |
| Recording rules chưa có ở cluster mới | Gate trả `no_data` cho cả cluster, cảnh báo cấu hình |
| Pod restart giữa run | Khóa tự nhả. Run dở được đánh `aborted` khi khởi động. Run sau chạy lại từ đầu |

### 8.4. Kiểm thử trước khi đưa vào công ty

1. Unit test RuleEngine/Gate/Guardrail (pytest).
2. Test collector với Prometheus chứa dữ liệu tổng hợp (`promtool` backfill như `lab/testing/promtool/backfill_7d.py`).
3. **Eval LLM qua gateway staging**: bộ case có nhãn (idle, spike, leak, OOM, throttle, HPA, JVM). Chấm action đúng, 0 vi phạm quy tắc cứng, tỷ lệ phải kẹp biên. Dùng để chọn model/effort.
4. **Shadow mode** 2–4 tuần trên 1–2 cluster thật: chỉ ghi DB, chưa hiện cho team. SRE review ngẫu nhiên. Backtest với dữ liệu tuần sau.
5. Mở dần theo team, thu feedback.

---

## 9. Bảo mật và tuân thủ

- Tool chỉ đọc; không có đường nào tự sửa workload.
- Dữ liệu gửi LLM: chỉ số liệu + tên đã ẩn danh + runtime hint. Danh sách trường được phép gửi là **allowlist** trong code, không phải denylist.
- Không lưu nguyên prompt/response nếu chính sách cấm (chỉ lưu hash + output đã parse). Output đã parse vẫn cần lưu để audit đề xuất.
- Mọi đề xuất truy được về `run_id → config_hash, prompt_version, model`.
- Prompt và policy nằm trong Git, review như code. Đổi prompt thì tăng `prompt_version` và chạy lại eval.
- Nội dung trong evidence (tên image, annotation) coi là dữ liệu, không phải chỉ dẫn. Prompt nói rõ điều này. Guardrail vẫn là lớp chặn cuối nên dù LLM bị dẫn dắt cũng không ra ngoài biên.

---

## 10. Việc cần xác nhận trước khi bắt đầu code

1. Câu trả lời 10 câu hỏi về LLM gateway (§5.1). Quan trọng nhất là giao thức, structured output, chính sách dữ liệu.
2. Có Prometheus/Thanos/Mimir tập trung không, retention bao lâu (cần ≥ 14d).
3. Quy ước label team/owner trên namespace.
4. Chính sách CPU limit của công ty (`none` hay `ratio`).
5. Cơ chế secret và SSO chuẩn để tích hợp.
6. Có repo GitOps chung để sau này mở PR tự động không.

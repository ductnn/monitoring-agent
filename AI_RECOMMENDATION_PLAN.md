# Phương án tích hợp AI đưa ra recommendation tối ưu tài nguyên Pod trên Grafana

> Trạng thái: **ĐỀ XUẤT — chờ review**. Chưa thực thi gì. Tài liệu này nối tiếp T01–T09 (`PLAN.md`, `STATUS.md`).
> Ngày soạn: 2026-12-02.

---

## 0. TL;DR

| Câu hỏi | Trả lời ngắn |
|---|---|
| Có cần viết backend thu thập thông tin cho AI không? | **Có.** Một service nhỏ (`kubeopt-recommender`, Python) chạy định kỳ trong cluster: đọc Prometheus + Kubernetes API → tính số liệu bằng thuật toán xác định → gọi LLM để thẩm định/giải thích → ghi kết quả ra nơi Grafana đọc được. Grafana không tự gọi LLM theo lô được, và không nên để LLM tự đi “lục” dữ liệu mỗi lần. |
| AI làm gì, không làm gì? | **Không để LLM tự tính con số.** Con số (P95, P99, max, request/limit đề xuất) do code tính từ recording rules `lab:*` đã kiểm thử. LLM nhận “gói bằng chứng” đã tính sẵn và làm phần cần suy luận: chọn hành động (giảm/tăng/giữ/chưa đủ dữ liệu), đánh giá rủi ro, độ tin cậy, giải thích bằng tiếng Việt, xử lý ca đặc biệt (HPA, throttle, OOM, mixed rollout, JVM…). Đầu ra bị ràng buộc bởi JSON schema + guardrail trong code. |
| Có nên dùng MCP không? | **Không dùng MCP cho pipeline chính** (chạy theo lịch, cần tái lập, rẻ, dễ test → gọi API trực tiếp). **Có dùng MCP cho lớp tương tác** (giai đoạn 4, tùy chọn): kỹ sư hỏi đáp “vì sao container X bị đề xuất giảm?” qua Claude Code/Claude Desktop với `mcp-grafana` + MCP của chính recommender. |
| Hiển thị trên Grafana như nào? | Con số đề xuất xuất ra **Prometheus metrics** (`/metrics` của recommender) → vẽ cạnh usage/request hiện có, join được với `lab:*`. Phần chữ (giải thích, rủi ro, patch YAML, lịch sử, trạng thái duyệt) lưu **PostgreSQL** → Grafana đọc bằng datasource PostgreSQL có sẵn. Thêm dashboard tầng 5 `k8s-res-ai-recommendation` + cột/link từ tầng 4 Optimization. |
| Cần cài gì? | `kubeopt-recommender` (Deployment + RBAC read-only + Secret API key), PostgreSQL nhỏ (1 Pod + PVC), thêm scrape job cho recommender, datasource PostgreSQL trong Grafana. Tùy chọn: VPA recommender (chế độ `Off`) hoặc KRR để đối chiếu; `mcp-grafana` cho lớp tương tác. |
| Có tự động apply không? | **Không.** Chỉ đề xuất + sinh patch YAML / (giai đoạn sau) mở PR vào repo GitOps. Con người duyệt. |

---

## 1. Hiện trạng dùng lại được

Những gì T01–T09 đã có và recommender sẽ dựa vào (không làm lại):

- **Recording rules** group `lab-k8s-resource` (1m), đặc biệt:
  - `lab:deployment_container_peak_cpu:cores`, `lab:deployment_container_peak_ram:bytes` — usage của **Pod dùng nhiều nhất tại mỗi phút** theo `(cluster,namespace,deployment,container)`. Đây là input đúng cho sizing per-container (không so với tổng Deployment).
  - `lab:deployment_container_{cpu,ram}_{requests,limits}:value` — config per container.
  - `lab:deployment_container:expected_count`, `lab:pod_deployment:info`, `lab:container_id:info` (join cAdvisor docker + cgroup v2).
- **Logic trạng thái** trong `grafana/build/optimization.py` (`status()`): 1 thiếu config, 2 mixed, 3 config đổi trong cửa sổ, 4 độ phủ < 95%, 5 không chạy, 6 đọc được tỷ lệ. → Recommender **chỉ đưa con số đề xuất khi trạng thái = 6**, các trạng thái khác trả `insufficient_data` / `blocked` kèm lý do.
- Tín hiệu phụ: throttle (`container_cpu_cfs_*`), OOM (`kube_pod_container_status_last_terminated_reason`), restarts, HPA (`kube_horizontalpodautoscaler_*` nếu có).
- Hạ tầng: Prometheus v3.15.1 (retention 15d), Grafana 12.4.16 (provisioning qua ConfigMap, JSON sinh từ `grafana/build/*.py`), context `dev`, label `cluster="minikube-dev"`.

**Giới hạn đã biết ảnh hưởng tới AI:**

| Giới hạn | Ảnh hưởng | Cách xử lý |
|---|---|---|
| 7d live chỉ đủ từ **2026-12-09 11:43 +07** | Đề xuất trước mốc này thiếu chu kỳ tuần | Giai đoạn đầu dùng cửa sổ 24h + đánh dấu `confidence=low`; test bằng dữ liệu tổng hợp (`lab/testing/promtool/backfill_7d.py`) |
| `container_oom_events_total` luôn 0 (F1, cAdvisor docker + cgroup v2) | Không đếm được OOM event | Dùng `last_terminated_reason="OOMKilled"` + restarts; ghi rõ trong prompt rằng OOM counter không tin cậy |
| Không có HPA thật (chỉ fixture) | Ít ca HPA để thử | Dùng `lab/manifests/fixture-hpa.yaml` |
| Không có metrics-server | Không ảnh hưởng | — |
| Retention 15d | Cửa sổ dài nhất thực tế ~14d | Đủ cho 7d; nếu muốn 30d cần tăng retention hoặc để recommender tự lưu tổng hợp vào PostgreSQL |

---

## 2. Kiến trúc đề xuất

```
                ┌───────────────────────── namespace monitoring ─────────────────────────┐
                │                                                                         │
 kube-state-    │   Prometheus ──(recording rules lab:*)──┐                               │
 metrics,       │       ▲                                 │ PromQL HTTP API               │
 cAdvisor  ─────┼───────┘                                 ▼                               │
                │                              ┌──────────────────────┐   Claude API      │
 Kubernetes ────┼── K8s API (read-only RBAC) ─▶│  kubeopt-recommender │──(HTTPS, JSON)──▶ LLM
 API            │                              │  1. Collector        │◀─ structured ───  │
                │                              │  2. Rule engine      │   output          │
                │                              │  3. LLM reasoner     │                   │
                │                              │  4. Guardrails       │                   │
                │                              │  5. Writers          │                   │
                │                              └───┬──────────────┬───┘                   │
                │                     /metrics     │              │ INSERT                │
                │        ┌─────────────────────────┘              ▼                       │
                │        ▼                                  PostgreSQL (PVC)              │
                │   Prometheus scrape                             │                       │
                │        │                                        │                       │
                │        ▼                                        ▼                       │
                │   Grafana ── datasource Prometheus (UID prometheus)                     │
                │           └─ datasource PostgreSQL (UID kubeopt-pg)                     │
                │              → dashboard tầng 5 k8s-res-ai-recommendation               │
                └─────────────────────────────────────────────────────────────────────────┘

 (Giai đoạn 4, tùy chọn)  Claude Code / Claude Desktop ──MCP──▶ mcp-grafana, kubeopt MCP (read-only)
```

### 2.1. Các bước trong một lần chạy (mặc định 1 lần/ngày + chạy tay khi cần)

1. **Collector** — với mỗi `(cluster, namespace, deployment, container)` trong `lab:deployment_container:expected_count`:
   - Thống kê usage peak 24h và 7d: P50/P90/P95/P99/max, số mẫu, độ phủ (dùng lại đúng biểu thức của `optimization.py` — nên tách ra module dùng chung để dashboard và recommender không lệch nhau).
   - Config hiện tại min/max request/limit, trạng thái 1–6.
   - Throttle % (P95 theo 5m), restarts, OOMKilled gần nhất, replicas min/max trong cửa sổ, HPA (min/max/target utilization nếu có).
   - Từ K8s API: QoS class, tuổi Deployment, lần rollout gần nhất, annotation “bỏ qua” (vd `kubeopt.ai/ignore: "true"`), image (để LLM nhận biết JVM/Node… — chỉ tên image, không gửi env/secret).
   - Chuỗi thời gian rút gọn (vd 7d × điểm 1h, max mỗi giờ) để LLM thấy hình dạng: phẳng, spike, tăng dần (nghi leak), theo ngày/đêm.
2. **Rule engine (xác định, không AI)** — tính “đề xuất cơ sở” + biên an toàn:
   - CPU request = `P95_7d × (1 + headroom_cpu)` (mặc định 15%), sàn 10m, làm tròn 5m/10m.
   - CPU limit: mặc định đề xuất **bỏ limit hoặc giữ ≥ max(P99 × 1.5, request × 2)**; nếu throttle > 5% thì không được giảm limit.
   - RAM request = `max(P99_7d, P95_7d × 1.1) × (1 + headroom_mem)` (mặc định 15%), làm tròn 8Mi/16Mi.
   - RAM limit ≥ `max_7d × 1.25`, **không bao giờ dưới max quan sát được**; có OOMKilled trong cửa sổ → chỉ được tăng.
   - Guardrail: mỗi lần giảm tối đa 50%; tăng không giới hạn nhưng gắn cờ; trạng thái ≠ 6 → không ra con số.
   - Ước tính tiết kiệm: `(request_hiện_tại − request_đề_xuất) × replicas_trung_bình`.
   - Cách này gần với chiến lược “simple” của Robusta KRR và VPA recommender — dễ giải thích, dễ test bằng `promtool`/pytest.
3. **LLM reasoner** — gửi cho LLM gói bằng chứng (JSON) gồm số liệu bước 1 + đề xuất cơ sở + biên bước 2. LLM trả về theo JSON schema cố định:
   ```json
   {
     "action": "decrease | increase | keep | insufficient_data | investigate",
     "cpu_request_m": 120, "cpu_limit_m": null,
     "mem_request_mi": 256, "mem_limit_mi": 384,
     "risk": "low | medium | high",
     "confidence": 0.0,
     "reasons": ["..."],            // tiếng Việt, ngắn
     "warnings": ["..."],           // vd: HPA target sẽ đổi ý nghĩa khi giảm request
     "evidence_refs": ["p95_7d_cpu", "throttle_p95"]
   }
   ```
   Giá trị LLM đưa ra **phải nằm trong biên** của rule engine (vd chỉ được chọn giữa đề xuất cơ sở và giá trị hiện tại, hoặc nới thêm headroom). Đây là chỗ AI tạo giá trị: nhận ra spike theo batch job nên giữ headroom, nhận ra RAM tăng đều (leak) nên “investigate” thay vì giảm, nhận ra HPA đang scale theo CPU nên giảm request sẽ làm HPA scale nhiều hơn, tổng hợp lý do dễ đọc.
4. **Guardrails** — validate schema; kẹp giá trị vào biên; nếu LLM lỗi/từ chối/timeout → vẫn ghi đề xuất cơ sở với `source=rule_engine`, `confidence` thấp. Dashboard không bao giờ trống vì lỗi LLM.
5. **Writers**
   - `/metrics` (gauge, cardinality thấp — chỉ label định danh, **không** để text vào label):
     - `kubeopt_recommendation_cpu_request_cores{cluster,namespace,deployment,container}`
     - `kubeopt_recommendation_cpu_limit_cores{...}` (vắng = đề xuất bỏ limit)
     - `kubeopt_recommendation_memory_request_bytes{...}`, `kubeopt_recommendation_memory_limit_bytes{...}`
     - `kubeopt_recommendation_action{...,action}` = 1 (5 giá trị cố định), `kubeopt_recommendation_risk{...}` (0/1/2), `kubeopt_recommendation_confidence{...}`
     - `kubeopt_recommendation_savings_cpu_cores{...}`, `kubeopt_recommendation_savings_memory_bytes{...}`
     - `kubeopt_run_timestamp_seconds`, `kubeopt_run_duration_seconds`, `kubeopt_llm_tokens_total{type}`, `kubeopt_llm_errors_total`
   - PostgreSQL: bảng `runs`, `recommendations` (toàn bộ JSON evidence + output LLM + patch YAML), `feedback` (accepted/rejected/applied, người duyệt, ghi chú).
   - (Tùy chọn) Grafana annotation API: đánh dấu thời điểm có đề xuất mới / đã apply lên biểu đồ tầng 3.

### 2.2. Vì sao chọn Prometheus + PostgreSQL cho phần hiển thị

| Phương án | Ưu | Nhược | Kết luận |
|---|---|---|---|
| **Prometheus metrics** (exporter) | Dùng lại datasource UID `prometheus`; vẽ đề xuất chồng lên usage/request trong cùng panel; join PromQL với `lab:*`; có lịch sử đề xuất theo thời gian | Không chứa được text dài | **Dùng cho con số** |
| **PostgreSQL** + datasource PostgreSQL (built-in Grafana) | Text dài, JSON, lịch sử, trạng thái duyệt, audit | Thêm 1 thành phần | **Dùng cho giải thích/lịch sử/feedback** |
| Infinity plugin gọi REST của recommender | Không cần DB | Cài plugin community; không có lịch sử nếu recommender restart; khó join | Phương án dự phòng nếu không muốn Postgres |
| SQLite + plugin SQLite | Nhẹ | Plugin community, file trên PVC, ghi/đọc đồng thời kém | Không chọn |
| Grafana LLM plugin / Grafana Assistant | Có sẵn UI chat trong Grafana | Tương tác theo yêu cầu từng người, không phải batch; phụ thuộc phiên bản/phân phối Grafana và nhà cung cấp LLM được hỗ trợ | Xem lại ở giai đoạn 4 |

---

## 3. Có nên dùng MCP không — phân tích

**MCP (Model Context Protocol)** cho phép một agent LLM tự gọi tool (truy vấn Prometheus, đọc dashboard, đọc K8s) trong lúc suy luận.

| Tiêu chí | Pipeline batch (giai đoạn 1–3) | Hỏi đáp tương tác (giai đoạn 4) |
|---|---|---|
| Dữ liệu cần | Biết trước, cố định cho mọi container | Không biết trước, tùy câu hỏi |
| Tái lập / test | Bắt buộc (cùng input → cùng gói bằng chứng) | Không bắt buộc |
| Chi phí | Mỗi container 1 lượt gọi; agent tự khám phá sẽ tốn gấp nhiều lần | Chấp nhận được vì theo yêu cầu |
| Rủi ro | Agent có thể viết PromQL sai (vd so P95 container với tổng Deployment — lỗi mà T06 đã cẩn thận tránh) | Người hỏi tự đánh giá câu trả lời |
| **Kết luận** | **Không dùng MCP.** Code thu thập dữ liệu bằng PromQL đã kiểm thử, gửi 1 lần | **Dùng MCP** |

Cấu hình đề xuất cho giai đoạn 4:
- `mcp-grafana` (server MCP chính thức của Grafana Labs): tìm dashboard, chạy query Prometheus qua datasource, đọc panel. Dùng service account Grafana **Viewer**.
- **MCP server của chính recommender** (thêm vài endpoint read-only): `list_recommendations(namespace)`, `get_recommendation(id)` (kèm evidence), `get_container_stats(…)`. Như vậy agent hỏi đáp dùng đúng số liệu dashboard đang hiển thị, không tự viết PromQL lại.
- Không cấp tool ghi (patch Deployment) qua MCP.
- Client: Claude Code / Claude Desktop của kỹ sư. Có thể dùng thêm MCP Kubernetes read-only nếu cần xem events/describe.

---

## 4. Chọn LLM và chi phí

- **Nhà cung cấp:** viết lớp `LLMClient` trừu tượng, mặc định Claude API qua SDK chính thức `anthropic` (Python). Giữ khả năng thay bằng model tự host (vd qua Ollama) nếu không muốn gửi metadata cluster ra ngoài.
- **Model mặc định:** `claude-opus-5-5` (bảng giá tham khảo 11/2026: $4 / $20 mỗi 1M token input/output). Lựa chọn rẻ hơn để bạn quyết định sau khi đo chất lượng: `claude-sonnet-5-5` ($2 / $10), `claude-haiku-5-5` ($0.10 / $0.50). Thực tế bài toán này là “đọc gói số liệu + đưa phán đoán có ràng buộc”, nên đáng thử Sonnet/Haiku trên bộ eval (mục 6) trước khi chốt.
- **Kỹ thuật gọi:**
  - Structured outputs (`output_config.format` / `client.messages.parse()`) với JSON schema ở 2.1 — không parse text tự do.
  - Adaptive thinking, `effort` đặt tường minh (bắt đầu `medium`, đo rồi chỉnh).
  - System prompt cố định (chính sách sizing, ý nghĩa trạng thái 1–6, giới hạn OOM counter của lab, quy tắc HPA) + `cache_control` để prompt caching; phần evidence của từng container đặt sau.
  - Chạy theo lô bằng **Message Batches API** (rẻ hơn ~50%, không cần realtime).
  - Xử lý `stop_reason == "refusal"`, lỗi 429/5xx → fallback về đề xuất rule engine.
- **Ước tính chi phí lab** (thô, cần đo lại bằng `count_tokens`): ~30 container × (~3k token input + ~0.8k token output) ≈ 90k input + 24k output mỗi lần chạy → khoảng **< $1/lần với Opus 5.5**, thấp hơn nhiều khi dùng Batch + cache hoặc Sonnet/Haiku. Chạy 1 lần/ngày → vài chục USD/tháng ở mức trần.
- **Dữ liệu gửi ra ngoài:** chỉ tên namespace/deployment/container, image name, số liệu. Không gửi env, secret, configmap, log. Có tùy chọn ẩn danh hóa tên (hash) — map ngược trong recommender trước khi ghi Postgres.

---

## 5. Hiển thị trên Grafana

### 5.1. Dashboard mới tầng 5 — `k8s-res-ai-recommendation`

Sinh bằng `grafana/build/ai_recommendation.py` (dùng `dashlib.py`, cùng quy ước: UID cố định, biến `cluster → namespace → deployment`, timezone `Asia/Ho_Chi_Minh`, `allowUiUpdates: false`).

| Panel | Nguồn | Nội dung |
|---|---|---|
| Stat “Tiềm năng tiết kiệm” | Prometheus | Tổng CPU (cores) / RAM (GiB) có thể giảm, chỉ tính `action=decrease` và `risk=low` |
| Stat “Lần chạy gần nhất / trạng thái” | Prometheus | `kubeopt_run_timestamp_seconds`, lỗi LLM, độ tươi dữ liệu (cảnh báo nếu > 26h) |
| Bảng đề xuất | Prometheus (số) + PostgreSQL (text), merge theo key | Deployment, Container, Req/Lim hiện tại, Req/Lim đề xuất, Δ%, Action (màu), Risk, Confidence, Nguồn (`llm` / `rule_engine`), Lý do ngắn |
| Time series “Usage vs config vs đề xuất” | Prometheus | Peak usage (`lab:deployment_container_peak_*`), request/limit hiện tại, đường request/limit đề xuất (dạng bậc thang) — người duyệt thấy trực quan đề xuất có ôm được đỉnh không |
| Text/Table “Giải thích chi tiết” | PostgreSQL | Lý do, cảnh báo, evidence chính, **patch YAML** (`kubectl patch`/kustomize snippet) cho container đang chọn |
| Bảng lịch sử | PostgreSQL | Các đề xuất trước của container + feedback (accepted/rejected/applied) |
| Annotations | Grafana annotations / PostgreSQL | Mốc có đề xuất mới, mốc đã apply |

### 5.2. Sửa dashboard tầng 4 Optimization

- Thêm cột “AI đề xuất” (action + Req đề xuất) vào bảng CPU/RAM, link sang tầng 5 giữ `cluster/namespace/deployment/container/from/to`.
- Link ngược từ tầng 5 về tầng 3/4 như quy ước hiện có.

### 5.3. Feedback (giai đoạn 3)

Grafana chỉ đọc. Để duyệt đề xuất có 2 lựa chọn, đề xuất chọn (a):
- (a) Link “Duyệt / Từ chối” trên bảng → trang web nhỏ do recommender phục vụ (FastAPI + HTML đơn giản) ghi vào bảng `feedback`.
- (b) Plugin panel có form (Business Forms…) — thêm plugin community, không cần thiết ở lab.

---

## 6. Kiểm chứng chất lượng đề xuất (quan trọng nhất)

AI đưa đề xuất sai về tài nguyên có thể gây OOM/throttle thật, nên cần đo được:

1. **Unit test rule engine** (pytest) với số liệu cố định: biên, làm tròn, guardrail, trạng thái 1–5 không ra số.
2. **promtool test** cho các biểu thức PromQL mới (nếu thêm recording rule cho recommender).
3. **Fixture hành vi có đáp án biết trước** (mở rộng `lab/testing/manifests/probe.py`):
   - `idle-overprovisioned`: req 500m/512Mi, dùng ~20m/40Mi → kỳ vọng `decrease`, risk low.
   - `spiky-batch`: phẳng, spike 5 phút mỗi giờ → kỳ vọng giữ headroom/limit, không giảm theo P95 thuần.
   - `memory-leak`: RAM tăng dần → kỳ vọng `investigate`, không giảm.
   - `oom-tight`: limit sát → bị OOMKilled → kỳ vọng `increase`.
   - `throttled`: limit CPU thấp, throttle cao → kỳ vọng tăng/bỏ limit.
   - `hpa-cpu`: có HPA theo CPU → kỳ vọng có cảnh báo HPA.
   - Dùng lại `fixture-mixed*`, `fixture-pending`, `fixture-scale-zero` → kỳ vọng `insufficient_data` đúng lý do.
4. **Backtest**: tại thời điểm T, sinh đề xuất từ `[T−7d, T]`, so với usage thật `[T, T+7d]`: tỷ lệ phút usage > request đề xuất, max RAM > limit đề xuất (phải = 0), tổng tiết kiệm. Dùng được sau khi đủ ~14d dữ liệu, hoặc ngay với dữ liệu backfill tổng hợp.
5. **Eval LLM**: bộ ~20–30 ca (fixture + ca tổng hợp) có nhãn kỳ vọng; chấm `action` đúng, giá trị trong biên, có cảnh báo cần thiết. Dùng để so model (Opus/Sonnet/Haiku) và mức `effort`, và để kiểm tra khi sửa prompt.
6. **So sánh tham chiếu (tùy chọn):** chạy KRR (CLI, đọc Prometheus) hoặc VPA recommender `updateMode: "Off"` trên cùng cluster, đưa vào bảng làm cột “tham chiếu” — nếu lệch lớn thì gắn cờ để người xem chú ý.

---

## 7. Thành phần cần cài / thêm

| Thành phần | Bắt buộc? | Ghi chú |
|---|---|---|
| `kubeopt-recommender` (Python 3.11, `httpx`, `kubernetes`, `prometheus_client`, `pydantic`, `anthropic`, `psycopg`, `fastapi`/`uvicorn`) | Có | Deployment 1 replica trong `monitoring`; vòng lặp lịch chạy nội bộ (hoặc CronJob + Deployment exporter riêng — không chọn vì phức tạp hơn) |
| ServiceAccount + ClusterRole read-only | Có | `get/list/watch` pods, deployments, replicasets, hpa, events, namespaces. Không quyền ghi |
| Secret `kubeopt-llm` | Có | API key LLM; không commit vào repo (thêm mẫu `*.example`) |
| PostgreSQL 16 (1 Pod + PVC 1Gi) | Có (giai đoạn 2) | Manifest thuần như stack hiện có; secret riêng; user read-only cho Grafana |
| Scrape job `kubeopt-recommender` trong `prometheus-config` | Có | Giữ relabel `cluster="minikube-dev"` |
| Grafana datasource PostgreSQL UID `kubeopt-pg` | Có (giai đoạn 2) | Provision qua ConfigMap như datasource Prometheus |
| Dockerfile + build image vào Minikube (`minikube -p dev image build`) | Có | Không cần registry ngoài |
| VPA (chỉ recommender) hoặc KRR | Tùy chọn | Đối chiếu |
| `mcp-grafana`, MCP server của recommender | Tùy chọn (giai đoạn 4) | Read-only |
| Backup/uninstall | Có | Mở rộng `lab/uninstall.sh`, `lab/backup/` như T07 |

Cấu trúc thư mục đề xuất:

```
recommender/
  app/
    collector.py        # PromQL + K8s API → evidence
    queries.py          # biểu thức PromQL dùng chung (tách từ grafana/build/optimization.py)
    rules.py            # rule engine + guardrail
    llm.py              # LLMClient, prompt, schema, batch
    writers.py          # /metrics, Postgres, annotations
    api.py              # FastAPI: /metrics, /api/recommendations, /feedback, (sau) MCP
    prompts/system.md
  tests/                # pytest + eval cases
  k8s/                  # deployment, rbac, secret.example, postgres, scrape config patch
  Dockerfile
grafana/build/ai_recommendation.py
grafana/dashboards/ai_recommendation.json
tasks/10-…md … tasks/15-…md
evidence/T10.md …
```

---

## 8. Kế hoạch theo task (nối tiếp T09)

| ID | Task | Phụ thuộc | Đầu ra | Nghiệm thu |
|---|---|---|---|---|
| T10 | Thiết kế chi tiết: schema evidence, schema output LLM, chính sách sizing (headroom, sàn, làm tròn, guardrail), bảng Postgres, tên metric | T09 | `recommender/DESIGN.md`, `evidence/T10.md` | Review được duyệt; mỗi trạng thái 1–6 có hành vi rõ |
| T11 | Collector + rule engine (chưa có LLM), tách PromQL dùng chung với `optimization.py` | T10 | `recommender/app/{collector,queries,rules}.py`, `tests/` | pytest PASS; số liệu collector = giá trị bảng tầng 4 cho mọi container (so như `grafana-vs-prom.txt`) |
| T12 | Exporter `/metrics` + deploy (Dockerfile, RBAC, scrape job) + dashboard tầng 5 bản số liệu | T11 | `recommender/k8s/`, `grafana/build/ai_recommendation.py`, `evidence/T12.md` | Metric có trong Prometheus; panel “usage vs đề xuất” hiển thị; link 4↔5 đúng scope |
| T13 | Fixture hành vi + backtest framework | T11 | `lab/testing/manifests/3x-*.yaml`, `recommender/tests/backtest.py`, `evidence/T13.md` | Rule engine đúng kỳ vọng ở các fixture không cần “phán đoán” (idle, oom-tight, throttled, mixed…) |
| T14 | LLM reasoner: prompt, structured output, batch, cache, fallback; PostgreSQL + datasource; panel giải thích/patch YAML | T12, T13 | `recommender/app/llm.py`, `prompts/`, `k8s/postgres*.yaml`, `evidence/T14.md` | Eval ≥ 90% action đúng; 100% giá trị trong biên; LLM lỗi → vẫn có đề xuất rule engine; chi phí/lần chạy được ghi |
| T15 | Feedback + lịch sử + annotation; cập nhật RUNBOOK/ACCEPTANCE/uninstall | T14 | `recommender/app/api.py`, `lab/RUNBOOK.md`, `lab/ACCEPTANCE.md`, `evidence/T15.md` | Duyệt/từ chối ghi được; uninstall sạch; `acceptance_check` mở rộng PASS |
| T16 (tùy chọn) | MCP tương tác: `mcp-grafana` + MCP của recommender, hướng dẫn dùng với Claude Code | T15 | `recommender/app/mcp.py`, `docs/MCP.md` | Hỏi “vì sao container X…” trả lời khớp dữ liệu bảng tầng 5 |
| T17 (tùy chọn) | Sinh PR vào repo GitOps / so sánh KRR-VPA | T15 | — | Không auto-merge |

Mốc thời gian gợi ý: T10–T12 làm ngay (chưa cần 7d); T13–T14 làm song song khi chờ 7d live (đủ 2026-12-09); backtest thật sau khoảng 2026-12-16 (đủ ~14d).

---

## 9. Rủi ro và cách giảm

| Rủi ro | Giảm thiểu |
|---|---|
| LLM “bịa” số / tính sai | LLM không tự tính; chỉ chọn trong biên rule engine; validate schema + kẹp giá trị |
| Đề xuất giảm gây OOM/throttle | RAM limit không dưới max quan sát; có OOM → chỉ tăng; giảm tối đa 50%/lần; không auto-apply; backtest |
| Dữ liệu chưa đủ (lab mới, 7d pending) | Dùng trạng thái 1–6 làm cổng; `confidence` phụ thuộc độ phủ và độ dài cửa sổ |
| Lệch giữa dashboard và recommender | Dùng chung module PromQL; test so khớp như T09 |
| Cardinality Prometheus | Không đưa text vào label; label `action` 5 giá trị cố định |
| Lộ thông tin cluster ra LLM bên ngoài | Chỉ gửi metadata tối thiểu; tùy chọn ẩn danh hóa; tùy chọn model tự host |
| Chi phí LLM tăng khi cluster lớn | Batch API, prompt caching, chỉ gọi LLM cho container có trạng thái 6 và đề xuất cơ sở khác hiện tại > 10%; còn lại dùng rule engine |
| HPA bị ảnh hưởng khi đổi request | Rule engine và prompt bắt buộc cảnh báo khi có HPA theo CPU/RAM utilization |

---

## 10. Các quyết định cần bạn chốt khi review

1. Đồng ý **không auto-apply** (chỉ đề xuất + patch YAML)?
2. Gửi metadata lên **Claude API** hay cần phương án **model tự host**? Có cần ẩn danh hóa tên?
3. Model mặc định: giữ `claude-opus-5-5` hay thử Sonnet/Haiku sau khi có eval?
4. Chấp nhận thêm **PostgreSQL** (khuyến nghị) hay chỉ Prometheus + Infinity plugin?
5. Chính sách sizing: headroom CPU/RAM 15%, cửa sổ 7d, CPU limit mặc định “bỏ limit” — có phù hợp chuẩn nội bộ không?
6. Tần suất chạy: 1 lần/ngày có đủ không?
7. Có làm giai đoạn MCP tương tác (T16) không?

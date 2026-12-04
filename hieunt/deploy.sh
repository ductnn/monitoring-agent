#!/usr/bin/env bash
# Deploy recording rules kubeopt:* + 4 dashboard kubeopt lên một cụm đã có Prometheus và Grafana.
# Mặc định KHÔNG thay đổi gì: apply/uninstall chỉ chạy server-side dry-run, cần --yes mới ghi thật.
# Xem README.md.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
RULES_FILE="$HERE/kubeopt-rules.yaml"
DASHBOARDS="cluster namespace workload optimization"
PART_OF="kubeopt"

CMD="${1:-}"; [ $# -gt 0 ] && shift || true
CONTEXT=""; NS="monitoring"; PROM_SVC=""; PROM_URL=""
RULES_MODE="operator"; GRAFANA_MODE="sidecar"
RULE_LABELS=""; DASH_LABEL="grafana_dashboard=1"; FOLDER="kubeopt"; FOLDER_ANNOTATION="grafana_folder"
NO_QUERY_OFFSET=0; YES=0; OUT=""

usage() {
  cat <<'EOF'
Usage: deploy.sh <preflight|render|apply|verify|uninstall> --context <kube-context> [options]

Bắt buộc:
  --context CTX            kube context của cụm đích (không có giá trị mặc định)
Prometheus:
  --namespace NS           namespace đặt PrometheusRule/ConfigMap (mặc định: monitoring)
  --prom-svc NS/SVC:PORT   Service Prometheus, truy vấn qua API server proxy (vd monitoring/kube-prometheus-stack-prometheus:9090)
  --prom-url URL           hoặc URL Prometheus truy cập trực tiếp (vd http://localhost:9090 khi port-forward)
  --rules-mode MODE        operator (PrometheusRule CR, mặc định) | configmap (Prometheus thuần) | skip
  --rule-label K=V         nhãn gắn vào PrometheusRule để khớp ruleSelector (lặp lại được, vd release=kube-prometheus-stack)
  --no-query-offset        bỏ query_offset (Prometheus < 2.53 hoặc CRD Operator cũ)
Grafana:
  --grafana-mode MODE      sidecar (ConfigMap cho grafana sidecar, mặc định) | api | skip
  --dashboard-label K=V    nhãn sidecar theo dõi (mặc định grafana_dashboard=1)
  --folder NAME            thư mục Grafana (mặc định kubeopt)
  --folder-annotation KEY  annotation thư mục của sidecar (mặc định grafana_folder)
  (mode api dùng biến môi trường GRAFANA_URL và GRAFANA_TOKEN — token service account quyền Editor)
Khác:
  --out DIR                thư mục xuất file render (mặc định ./out/<context>)
  --yes                    ghi thật (apply/uninstall). Không có cờ này chỉ dry-run.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --context) CONTEXT="$2"; shift 2;;
    --namespace) NS="$2"; shift 2;;
    --prom-svc) PROM_SVC="$2"; shift 2;;
    --prom-url) PROM_URL="$2"; shift 2;;
    --rules-mode) RULES_MODE="$2"; shift 2;;
    --rule-label) RULE_LABELS="$RULE_LABELS $2"; shift 2;;
    --no-query-offset) NO_QUERY_OFFSET=1; shift;;
    --grafana-mode) GRAFANA_MODE="$2"; shift 2;;
    --dashboard-label) DASH_LABEL="$2"; shift 2;;
    --folder) FOLDER="$2"; shift 2;;
    --folder-annotation) FOLDER_ANNOTATION="$2"; shift 2;;
    --out) OUT="$2"; shift 2;;
    --yes) YES=1; shift;;
    -h|--help) usage; exit 0;;
    *) echo "Tham số không hợp lệ: $1" >&2; usage; exit 2;;
  esac
done

case "$CMD" in preflight|render|apply|verify|uninstall) ;; *) usage; exit 2;; esac
[ -n "$CONTEXT" ] || { echo "Thiếu --context" >&2; exit 2; }
case "$RULES_MODE" in operator|configmap|skip) ;; *) echo "--rules-mode sai" >&2; exit 2;; esac
case "$GRAFANA_MODE" in sidecar|api|skip) ;; *) echo "--grafana-mode sai" >&2; exit 2;; esac
for b in kubectl jq; do command -v "$b" >/dev/null || { echo "Thiếu $b" >&2; exit 2; }; done
OUT="${OUT:-$HERE/out/$CONTEXT}"
K="kubectl --context $CONTEXT"

log()  { printf '%s\n' "$*"; }
ok()   { printf '  [OK]   %s\n' "$*"; }
warn() { printf '  [WARN] %s\n' "$*"; }
fail() { printf '  [FAIL] %s\n' "$*"; FAILED=1; }
FAILED=0

# ---------- Prometheus query ----------
prom_get() {  # $1 = path + query string, vd /api/v1/query?query=...
  if [ -n "$PROM_URL" ]; then
    curl -fsS "${PROM_URL%/}$1"
  elif [ -n "$PROM_SVC" ]; then
    local ns="${PROM_SVC%%/*}" rest="${PROM_SVC#*/}"
    $K get --raw "/api/v1/namespaces/$ns/services/$rest/proxy$1"
  else
    return 3
  fi
}
have_prom() { [ -n "$PROM_URL$PROM_SVC" ]; }
q() {  # scalar result of an instant query, "" if empty
  local enc; enc=$(printf '%s' "$1" | jq -sRr @uri)
  prom_get "/api/v1/query?query=$enc" | jq -r '.data.result[0].value[1] // empty'
}

# ---------- render ----------
render() {
  mkdir -p "$OUT"
  local rules="$OUT/kubeopt-rules.yaml"
  if [ "$NO_QUERY_OFFSET" = 1 ]; then
    grep -v '^    query_offset:' "$RULES_FILE" > "$rules"
  else
    cp "$RULES_FILE" "$rules"
  fi

  if [ "$RULES_MODE" = operator ]; then
    {
      echo "apiVersion: monitoring.coreos.com/v1"
      echo "kind: PrometheusRule"
      echo "metadata:"
      echo "  name: kubeopt-rules"
      echo "  namespace: $NS"
      echo "  labels:"
      echo "    app.kubernetes.io/part-of: $PART_OF"
      for kv in $RULE_LABELS; do echo "    ${kv%%=*}: \"${kv#*=}\""; done
      echo "spec:"
      grep -v '^ *#' "$rules" | sed 's/^/  /'
    } > "$OUT/prometheusrule.yaml"
    log "render: $OUT/prometheusrule.yaml"
  elif [ "$RULES_MODE" = configmap ]; then
    $K -n "$NS" create configmap kubeopt-rules --from-file=kubeopt-rules.yaml="$rules" \
      --dry-run=client -o json \
      | jq --arg p "$PART_OF" '.metadata.labels = {"app.kubernetes.io/part-of": $p}' > "$OUT/kubeopt-rules.cm.json"
    log "render: $OUT/kubeopt-rules.cm.json"
  fi

  if [ "$GRAFANA_MODE" = sidecar ]; then
    for d in $DASHBOARDS; do
      $K -n "$NS" create configmap "kubeopt-dashboard-$d" --from-file="kubeopt-$d.json=$HERE/$d.json" \
        --dry-run=client -o json \
        | jq --arg lk "${DASH_LABEL%%=*}" --arg lv "${DASH_LABEL#*=}" --arg fa "$FOLDER_ANNOTATION" --arg f "$FOLDER" --arg p "$PART_OF" '
            .metadata.labels = {($lk): $lv, "app.kubernetes.io/part-of": $p}
            | .metadata.annotations = {($fa): $f}' > "$OUT/grafana-dashboard-$d.json"
    done
    log "render: $OUT/grafana-dashboard-*.json (4 ConfigMap)"
  fi
}

# ---------- preflight ----------
preflight() {
  log "== Kết nối"
  $K version -o json >/dev/null 2>&1 && ok "context $CONTEXT truy cập được" || { fail "không truy cập được context $CONTEXT"; return; }
  $K get ns "$NS" >/dev/null 2>&1 && ok "namespace $NS tồn tại" || fail "namespace $NS không tồn tại"

  log "== Prometheus Operator"
  if $K get crd prometheusrules.monitoring.coreos.com >/dev/null 2>&1; then
    ok "có CRD PrometheusRule"
    if $K explain prometheusrule.spec.groups 2>/dev/null | grep -q query_offset; then
      ok "CRD hỗ trợ query_offset"
    else
      warn "CRD không có query_offset -> dùng --no-query-offset"
    fi
    log "  Prometheus CR và ruleSelector (nhãn cần truyền bằng --rule-label):"
    $K get prometheus -A -o json | jq -r '.items[] | "    \(.metadata.namespace)/\(.metadata.name): ruleSelector=\(.spec.ruleSelector // {} | tostring) ruleNamespaceSelector=\(.spec.ruleNamespaceSelector // "null" | tostring)"'
  else
    [ "$RULES_MODE" = operator ] && fail "không có CRD PrometheusRule -> dùng --rules-mode configmap" || warn "không có Prometheus Operator"
  fi

  log "== Grafana sidecar"
  if [ "$GRAFANA_MODE" = sidecar ]; then
    local n; n=$($K get pods -A -o json | jq '[.items[] | select(any(.spec.containers[]; .name|test("dashboard")) and (.metadata.name|test("grafana")))] | length')
    [ "$n" -gt 0 ] && ok "thấy $n Pod Grafana có sidecar dashboard" || warn "không thấy sidecar dashboard -> kiểm tra hoặc dùng --grafana-mode api"
    $K get pods -A -o json | jq -r '.items[] | select(.metadata.name|test("grafana")) | .spec.containers[] | select(.name|test("dashboard")) | .env[]? | select(.name=="LABEL" or .name=="LABEL_VALUE" or .name=="FOLDER_ANNOTATION" or .name=="NAMESPACE") | "    sidecar env \(.name)=\(.value)"' | sort -u
  fi

  log "== Dữ liệu nguồn (Prometheus)"
  if ! have_prom; then warn "bỏ qua: cần --prom-svc hoặc --prom-url"; return; fi
  local ver; ver=$(prom_get /api/v1/status/buildinfo | jq -r '.data.version' 2>/dev/null || true)
  [ -n "$ver" ] && ok "Prometheus $ver (query_offset cần >= 2.53)" || { fail "không gọi được Prometheus API"; return; }
  local chk
  for chk in \
    "kube_pod_owner|kube-state-metrics: owner Pod" \
    "kube_replicaset_owner|kube-state-metrics: owner ReplicaSet" \
    "kube_deployment_spec_replicas|kube-state-metrics: Deployment" \
    "kube_pod_container_resource_requests|kube-state-metrics: request/limit" \
    "kube_pod_container_status_running|kube-state-metrics: container running" \
    "kube_node_status_allocatable|kube-state-metrics: allocatable node" \
    'container_memory_working_set_bytes{namespace!="",pod!="",container!="",container!="POD"}|cAdvisor RAM có nhãn namespace/pod/container' \
    'container_cpu_usage_seconds_total{namespace!="",pod!="",container!="",container!="POD"}|cAdvisor CPU có nhãn namespace/pod/container'
  do
    local v; v=$(q "count(${chk%%|*})" || true)
    [ -n "$v" ] && ok "${chk#*|}: $v series" || fail "${chk#*|}: KHÔNG có (${chk%%|*})"
  done
  for chk in \
    "kube_statefulset_replicas|StatefulSet (tùy chọn)" \
    "container_cpu_cfs_throttled_periods_total|cAdvisor throttle (panel throttle)" \
    "kube_pod_container_status_last_terminated_reason|OOMKilled (panel OOM)" \
    "kube_horizontalpodautoscaler_info|HPA (panel HPA)" \
    "kube_deployment_annotations|annotation Deployment (cần --metric-annotations-allowlist của KSM)" \
    "kube_namespace_labels|label namespace (cần --metric-labels-allowlist của KSM)"
  do
    local v; v=$(q "count(${chk%%|*})" || true)
    [ -n "$v" ] && ok "${chk#*|}: $v series" || warn "${chk#*|}: không có -> panel tương ứng trống"
  done
  local nc; nc=$(q 'count(count by (cluster) (kube_pod_owner{cluster!=""}))' || true)
  if [ -n "$nc" ]; then ok "có nhãn cluster ($nc giá trị)"; else warn "series không có nhãn cluster -> dashboard dùng Cluster=All (vẫn chạy)"; fi
  local dup; dup=$(q 'count(kubeopt:workload:inventory)' || true)
  [ -n "$dup" ] && warn "đã có kubeopt:workload:inventory ($dup series) -> rules đã nạp ở đâu đó, tránh nạp trùng"
  return 0
}

# ---------- apply / uninstall ----------
dry() { [ "$YES" = 1 ] && echo "" || echo "--dry-run=server"; }

apply() {
  render
  local d; d=$(dry)
  [ -z "$d" ] && log "== APPLY THẬT lên $CONTEXT" || log "== DRY-RUN (thêm --yes để apply thật)"
  case "$RULES_MODE" in
    operator)  $K apply --server-side --field-manager=kubeopt $d -f "$OUT/prometheusrule.yaml";;
    configmap) $K apply --server-side --field-manager=kubeopt $d -f "$OUT/kubeopt-rules.cm.json"
               log "  Prometheus thuần: mount ConfigMap kubeopt-rules và thêm rule_files (README §3.2), rồi reload.";;
  esac
  case "$GRAFANA_MODE" in
    sidecar)
      for f in "$OUT"/grafana-dashboard-*.json; do $K apply --server-side --field-manager=kubeopt $d -f "$f"; done;;
    api)
      : "${GRAFANA_URL:?cần GRAFANA_URL}" "${GRAFANA_TOKEN:?cần GRAFANA_TOKEN}"
      command -v curl >/dev/null || { echo "Thiếu curl" >&2; exit 2; }
      local H=(-H "Authorization: Bearer $GRAFANA_TOKEN" -H "Content-Type: application/json")
      local fuid; fuid=$(curl -fsS "${H[@]}" "$GRAFANA_URL/api/folders" | jq -r --arg t "$FOLDER" '.[] | select(.title==$t) | .uid' | head -1)
      if [ "$YES" != 1 ]; then
        log "  [dry-run] folder '$FOLDER' ${fuid:+(uid $fuid) }-> import: $DASHBOARDS"; return 0
      fi
      if [ -z "$fuid" ]; then
        fuid=$(curl -fsS "${H[@]}" -X POST "$GRAFANA_URL/api/folders" -d "$(jq -n --arg t "$FOLDER" '{title:$t}')" | jq -r .uid)
      fi
      for x in $DASHBOARDS; do
        jq --arg f "$fuid" '{dashboard: (. + {id: null}), folderUid: $f, overwrite: true, message: "kubeopt deploy.sh"}' "$HERE/$x.json" \
          | curl -fsS "${H[@]}" -X POST "$GRAFANA_URL/api/dashboards/db" -d @- | jq -c '{status, uid, url}'
      done;;
  esac
}

uninstall() {
  local d; d=$(dry)
  [ -z "$d" ] && log "== XÓA THẬT trên $CONTEXT" || log "== DRY-RUN (thêm --yes để xóa thật)"
  case "$RULES_MODE" in
    operator)  $K -n "$NS" delete prometheusrule kubeopt-rules --ignore-not-found $d;;
    configmap) $K -n "$NS" delete configmap kubeopt-rules --ignore-not-found $d
               log "  Nhớ gỡ rule_files/volume khỏi cấu hình Prometheus trước khi xóa ConfigMap.";;
  esac
  case "$GRAFANA_MODE" in
    sidecar) $K -n "$NS" delete configmap -l "app.kubernetes.io/part-of=$PART_OF,${DASH_LABEL%%=*}" --ignore-not-found $d;;
    api)
      : "${GRAFANA_URL:?cần GRAFANA_URL}" "${GRAFANA_TOKEN:?cần GRAFANA_TOKEN}"
      for x in $DASHBOARDS; do
        local uid; uid=$(jq -r .uid "$HERE/$x.json")
        if [ "$YES" = 1 ]; then
          curl -fsS -H "Authorization: Bearer $GRAFANA_TOKEN" -X DELETE "$GRAFANA_URL/api/dashboards/uid/$uid" | jq -c . || true
        else log "  [dry-run] DELETE /api/dashboards/uid/$uid"; fi
      done;;
  esac
}

# ---------- verify ----------
verify() {
  have_prom || { echo "verify cần --prom-svc hoặc --prom-url" >&2; exit 2; }
  log "== Rule group kubeopt-k8s-resource"
  prom_get /api/v1/rules?type=record | jq -r '
    [.data.groups[] | select(.name=="kubeopt-k8s-resource")] as $g
    | if ($g|length)==0 then "  [FAIL] chưa thấy group (Operator/Prometheus chưa nạp, kiểm tra ruleSelector hoặc rule_files)"
      else $g[] | "  file=\(.file) rules=\(.rules|length) lastEval=\(.lastEvaluation) evalTime=\(.evaluationTime)s",
           (.rules[] | select(.health!="ok") | "  [FAIL] \(.name): \(.health) \(.lastError)"),
           (if all(.rules[]; .health=="ok") then "  [OK]   23/23 rule health=ok" else empty end)
      end'
  log "== Kết quả"
  local v
  v=$(q 'count(kubeopt:workload:inventory)'); [ -n "$v" ] && ok "workload trong inventory: $v" || fail "chưa có kubeopt:workload:inventory (đợi 1–2 phút sau khi nạp)"
  v=$(q 'count(kubeopt:workload_container_peak_cpu:cores)'); [ -n "$v" ] && ok "container có peak CPU: $v" || warn "chưa có peak CPU"
  v=$(q 'count(kubeopt:workload_container_peak_ram:bytes)'); [ -n "$v" ] && ok "container có peak RAM: $v" || warn "chưa có peak RAM"
  v=$(q 'count(kubeopt:workload_container:expected_count) - count(kubeopt:workload_container_peak_ram:bytes)')
  [ -n "$v" ] && log "  container kỳ vọng chưa có peak RAM (thiếu mẫu cAdvisor/đang rollout): $v"
  log "  Số liệu tích lũy từ lúc nạp rules: cửa sổ 24h/7d trên dashboard chỉ đầy sau 24h/7d."
}

case "$CMD" in
  preflight) preflight; [ "$FAILED" = 0 ] || exit 1;;
  render) render;;
  apply) apply;;
  verify) verify; [ "$FAILED" = 0 ] || exit 1;;
  uninstall) uninstall;;
esac

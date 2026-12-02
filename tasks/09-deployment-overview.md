# T09 — Overview toàn bộ Deployment (biến deployment chọn nhiều / All)

Bạn đang thực thi lab Grafana trên Minikube. Chỉ làm task T09. Đọc `STATUS.md`, `QUY_TAC_CHAY.md`, phần ma trận panel và T05–T06 trong `PLAN.md`, `PROMQL.md` §1, §4–6, `evidence/T05.md`, `evidence/T06.md`, `evidence/T08.md` (F1). Xác nhận T05–T08 DONE và 4 dashboard đang provisioned. Nếu STATUS chưa có T09, thêm dòng mới. Nếu còn thiếu phụ thuộc, xử lý phần độc lập, ghi mục bị chặn và dừng đúng task.

## Bối cảnh

Hiện tầng Deployment (`k8s-res-deployment`) và Optimization (`k8s-res-optimization`) dùng biến `deployment` single-select, nên chỉ xem được một Deployment mỗi lần. Cần thêm chế độ **overview**: trong một namespace đã chọn, biến `deployment` cho chọn nhiều hoặc **All** để xem hiện trạng mọi Deployment cùng lúc. Chế độ chi tiết một Deployment phải giữ nguyên số liệu như T05/T06.

## Thực hiện

### 09.1 — Biến và truy vấn
- Giữ `cluster`, `namespace` single-select như cũ. Đổi `deployment` trên hai dashboard thành `multi: true`, `includeAll: true`. Giá trị lấy từ `lab:deployment:inventory` của namespace đang chọn, gồm scale 0. Không đặt `allValue` là `.*`, để All chỉ gồm Deployment trong inventory. Biến `container` ở tầng Deployment lấy theo các Deployment đã chọn.
- Đổi mọi selector `deployment="${deployment}"` sang `deployment=~"${deployment:regex}"`. Kiểm tra cách Grafana escape tên và khớp toàn chuỗi, để không khớp nhầm tiền tố, ví dụ `resource-probe` với `resource-probe-x`. Mọi aggregation và join vẫn giữ nhãn `deployment`, để mỗi Deployment là một dòng/chuỗi riêng.
- Không cộng hay lấy trung bình percentile giữa các Deployment. Nếu thêm số tổng namespace, phải tính từ chuỗi tổng tại cùng timestamp (như `lab:container_*` theo namespace), không từ percentile từng Deployment.
- Sửa ở `grafana/build/*.py` (chung trong `dashlib.py` nếu hợp lý) rồi sinh lại JSON. Không sửa JSON tay. Giữ UID dashboard, datasource UID `prometheus`, đơn vị mCPU/MiB, `spanNulls=false`.

### 09.2 — Tầng Deployment: overview
- Thêm row **Overview** ở đầu, mỗi dòng là một Deployment đã chọn: desired/available, containers chạy, CPU/RAM hiện tại, min/max/avg/P95/P99 CPU và RAM theo `window` (24h|7d, đưa `window` lên thành biến hiển thị), độ phủ CPU/RAM, lịch sử % và trạng thái monitoring (0–3, như tầng Namespace). Tên Deployment là link tới chế độ chi tiết (`var-deployment=<tên>`), giữ cluster, namespace, window và from/to.
- Các time series hiện có hiển thị một chuỗi cho mỗi Deployment, legend `{{deployment}}`. Breakdown Pod/container dùng legend `{{deployment}}/{{pod}}`. Cân nhắc giới hạn top-N hoặc ghi chú khi số chuỗi lớn. Stat "hiện tại" một giá trị phải đổi sang dạng hợp lệ khi chọn nhiều, ví dụ bảng hoặc stat theo từng Deployment. Không được âm thầm lấy giá trị đầu tiên.
- Bảng 20 giá trị (stat × CPU/RAM × 24h/7d) chỉ có nghĩa cho một Deployment. Hãy chuyển nó vào row chi tiết, hoặc hiện mỗi Deployment một khối, và ghi rõ trong mô tả panel.

### 09.3 — Tầng Optimization: overview
- Bảng CPU/RAM hiện tại theo container chuyển thành theo **Deployment × container**: thêm cột Deployment, giữ đủ cột P95/P99/max, số mẫu, độ phủ, request/limit min–max, số Pod có config, tỷ lệ, Trạng thái req/lim (1–6), và Max/lim cho RAM. Tỷ lệ vẫn so peak **một container** với config **một container** (PROMQL §6), tuyệt đối không dùng tổng Deployment.
- Thêm bảng/row tóm tắt cho rà soát nhanh, ví dụ đếm số container theo trạng thái, hoặc liệt kê container có P95/req dưới ngưỡng rà soát, Max/lim ≥ 85%, throttle > 10%. Bảng này sắp theo mức cần xem xét. Ngưỡng vẫn chỉ hỗ trợ đánh giá thủ công.
- Throttling (legend `{{deployment}}/{{container}}`), Restarts/OOM và HPA hiển thị cho mọi Deployment đã chọn. Với cột "OOM events" (hạn chế F1 ở T08): ghi rõ là nguồn không hỗ trợ, hoặc ẩn cột khi cluster không có dữ liệu OOM từ cAdvisor. Last reason OOMKilled vẫn là bằng chứng chính.
- Đo runtime của subquery `[${window}:1m]` (Trạng thái "Config đổi trong cửa sổ") khi chọn All với window 7d. Nếu chậm hoặc vượt giới hạn mẫu, đề xuất và thử recording rule bổ sung cho config min/max theo container (thêm vào `prometheus/rules.yaml`, kèm promtool test và LOAD_RULES), ghi trước/sau.

### 09.4 — Liên kết và tương thích
- Tầng Namespace: thêm link "Overview tất cả Deployment" tới Deployment và Optimization với `var-deployment=$__all` (hoặc định dạng URL đúng của Grafana cho All), giữ cluster/namespace/window/from/to. Link từng dòng Deployment vẫn mở chế độ chi tiết một Deployment.
- Dashboard links giữa tầng 3 ↔ 4 phải truyền đúng nhiều giá trị `deployment`, kiểm cả `includeVars` lẫn data link. Link từ bảng Optimization quay về biểu đồ Deployment cùng container và thời gian.
- Link cũ đang truyền một `var-deployment` (từ T04–T06 và evidence T08) vẫn mở đúng một Deployment với số liệu không đổi.

### 09.5 — Kiểm thử
- Fixture promtool: sinh từ biểu thức trong JSON mới (cập nhật `lab/testing/promtool/gen_tests.py` và/hoặc file test mới) với ít nhất 3 Deployment trong một namespace và 1 Deployment trùng tên ở namespace khác. Kỳ vọng: số dòng = số Deployment đã chọn; mỗi dòng có giá trị riêng đúng (không trộn); Deployment scale 0 vẫn có dòng với ô N/A; regex không khớp nhầm tiền tố; tổng namespace (nếu có) ≠ tổng percentile. Chạy lại toàn bộ fixture cũ (T02, T04–T06, T08) để chắc chế độ một Deployment không đổi.
- Live: dùng `lab-fixture` (scale-zero, pending, warmup, mixed, multi) và `opt-test-a`/`opt-test-b` của T08. Chọn All trong mỗi namespace: số dòng = inventory (`kubectl` và `lab:deployment:inventory`), trạng thái đúng như evidence T04/T06/T08 (Scale 0, Mixed, Thiếu config, Không chạy...). Chọn 1 Deployment: giá trị trùng với chế độ chi tiết trước khi sửa, so tại cùng timestamp (lấy mẫu trước khi deploy JSON mới). Grafana `/api/ds/query` = Prometheus API.
- Cập nhật `lab/acceptance_check.py` để thay biến cho multi-value (`${deployment:regex}`, All) và chạy thêm chế độ All theo namespace. `bash lab/acceptance_check.sh` phải ALL PASS.
- Ghi runtime/warnings của các truy vấn overview nặng nhất (7d, All) và số series trả về.

## Đầu ra bắt buộc

`grafana/build/*.py` và `grafana/dashboards/{deployment,optimization,namespace}.json` sinh lại (apply bằng `bash grafana/k8s/apply.sh`); fixture/test cập nhật; `lab/acceptance_check.py` cập nhật; rules bổ sung (nếu có) kèm test; `evidence/T09.md` gồm bảng Case / Fixture hoặc Live / Expected / Actual / PASS-PENDING-BLOCKED-FAIL / bằng chứng, ảnh hưởng hiệu năng, và link Grafana mẫu cho All và cho một Deployment (giữ time range và scope).

## Nghiệm thu

Chọn All (hoặc nhiều Deployment) trong một namespace thì thấy đủ hiện trạng mọi Deployment ở cả tầng Deployment và Optimization. Không trộn namespace/cluster/Deployment trùng tên hay tiền tố. Không cộng percentile. Không chia 0, ô thiếu dữ liệu là N/A. Chế độ một Deployment và mọi link cũ không đổi số liệu. Unit rõ, gaps giữ nguyên. Fixture và acceptance check pass. Ghi rõ phần pending (24h/7d live, xem trực quan).

Trước khi trả lời, cập nhật dòng T09 và checkpoint trong `STATUS.md`. Nêu file, kết quả kiểm chứng, phần pending và prompt kế tiếp. Dừng sau task này.

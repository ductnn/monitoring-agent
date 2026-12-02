# T08 — Kiểm thử Resource Optimization bằng workload và dữ liệu mẫu

Bạn đang thực thi lab Grafana trên Minikube. Chỉ làm T08. Đọc `QUY_TAC_CHAY.md`, `STATUS.md`, `PROMQL.md` §2, §4–6 và phần T06/T07 của `PLAN.md`. Xác nhận datasource, recording rules và dashboard Optimization đã load để chạy kiểm thử đầu-cuối. Nếu phần live bị chặn, tiếp tục fixture và ghi rõ lý do. Nếu STATUS chưa có T08, thêm dòng mới. Giữ phạm vi kiểm thử dashboard.

## 08.1 — Chuẩn bị workload lab

- Xác nhận context Minikube, node Ready, CPU/RAM allocatable và mức sử dụng hiện tại. Tạo riêng `opt-test-a`, `opt-test-b`, `opt-test-ds`, gắn nhãn `lab=resource-optimization` cho tài nguyên tạo mới. Nếu tên trùng tài nguyên khác, chọn tên khác và ghi mapping.
- Tạo manifests tái lập trong `lab/testing/manifests/`. Dùng image đã pin và một script sinh tải có giới hạn, có log thời điểm chuyển pha. Chạy non-privileged, không mount host, không cần lưu lượng từ ngoài. Dùng requests/limits cụ thể, ResourceQuota phù hợp và server-side dry run. Tính ngân sách cả replica tăng khi rollout và toàn bộ Pod của DaemonSet trên node đủ điều kiện. Bắt đầu nhẹ, chạy từng nhóm và dừng tải nếu node có MemoryPressure hoặc monitoring mất ổn định.
- Tách manifest tạo workload, kích hoạt load và cleanup để có thể chạy lại từng case. Khuyến nghị mỗi pha live giữ 10–15 phút để thấy cả đoạn ổn định sau CPU rate 5 phút; ghi UTC bắt đầu/kết thúc riêng cho warm-up, baseline, burst và cooldown. RAM phải được ghi vào từng trang và giữ tham chiếu để mức sử dụng hiện lên thực tế. Ghi rõ memory target là lượng cấp phát của script, còn Grafana đọc working set gồm cả overhead.

## 08.2 — Ma trận live

| Case | Namespace và workload | Tải hoặc lỗi cần tạo | Kỳ vọng và bằng chứng |
|---|---|---|---|
| L01 — CPU cấp dư | `opt-test-a` Deployment `resource-probe`, 2 Pod, container `app` | CPU request 150m, limit 250m; baseline mục tiêu khoảng 20–40m/Pod | P95/request dưới ngưỡng rà soát nếu đo được. Kiểm tra tổng Deployment bằng tổng hai Pod cùng timestamp, còn Optimization dùng Pod cao nhất tại mỗi timestamp. Lịch sử ngắn hiển thị trạng thái phù hợp. |
| L02 — CPU burst/throttle | `opt-test-b` Deployment cũng tên `resource-probe`, container cũng tên `app`, 1 Pod | CPU request 50m, limit 100m. Chuyển từ tải nhẹ sang vòng lặp CPU có thời hạn, demand vượt limit | Có plateau/peak CPU và tăng CFS throttled periods nếu counter khả dụng. Dùng hai namespace để kiểm tra bảng và link không trộn workload trùng tên. |
| L03 — RAM peak hồi phục | `opt-test-a` Deployment `ram-peak` | RAM request 64Mi, limit 128Mi. Ramp từ baseline lên working set khoảng 105–115Mi, sau đó giải phóng bằng tiến trình con kết thúc trong khi container chính tiếp tục chạy | Max tăng, tỷ lệ max/limit lên vùng cần xem xét nếu đạt ngưỡng, rồi working set giảm. Không có OOMKilled. Điều chỉnh mức cấp phát theo overhead quan sát được. |
| L04 — OOMKilled | `opt-test-b` Deployment `ram-oom`, 1 Pod | RAM request 32Mi, limit 64Mi. Dùng trigger một lần để cấp phát và chạm trang vượt limit. Ghi marker vào emptyDir trước trigger để lần restart trở về idle và không lặp OOM | `lastState.terminated.reason=OOMKilled` và restart tăng. Đối chiếu KSM rồi kiểm tra panel OOM khi container đã chạy lại. Có thể bỏ lỡ max RAM trước khi kill do cadence, vì vậy dùng lastState làm bằng chứng chính. |
| L05 — DaemonSet | `opt-test-ds` DaemonSet `node-probe`, tải thấp theo node | Requests CPU 10m/RAM 16Mi, limits CPU 50m/RAM 48Mi. Ghi số node đủ điều kiện, desired/ready và Pod metrics | Usage hiện ở tổng cluster/namespace khi có metrics. Không có dòng Deployment cho DaemonSet và không bị gán nhầm vào Deployment Optimization. Dashboard hiện tại dùng mapping Pod → ReplicaSet → Deployment. |
| L06 — Mixed rollout/scale 0 | Dùng Deployment ở L01 sau khi hoàn thành baseline | Tạo rollout với request CPU mới. Dùng readiness delay có thời hạn để có thời gian scrape cả hai ReplicaSet, sau đó hoàn tất rollout. Cuối cùng scale về 0 | Khi hai nhóm Pod cùng running, config min/max khác nhau và phải thấy trạng thái mixed. Lịch sử usage vẫn cùng Deployment. Sau scale 0, inventory còn dòng, usage hiện tại N/A và biểu đồ giữ gap. |
| L07 — Thiếu limit | `opt-test-b` Deployment `no-cpu-limit`, idle, RAM có limit | Bỏ CPU limit của container mục tiêu khi lab cho phép. Kiểm tra manifest hiệu lực vì LimitRange/quota có thể tự điền hoặc yêu cầu limit | Nếu thật sự thiếu CPU limit, tỷ lệ usage/limit hiện N/A, không chia 0. Nếu policy ngăn case live, xác minh bằng fixture và ghi nguyên nhân. |

Sau mỗi case lưu evidence rút gọn từ Kubernetes API, Prometheus và Grafana. Với L04, lấy terminated reason, restart count, timestamp và Pod UID, tránh dùng status chung `CrashLoopBackOff` làm bằng chứng OOM. Nếu Kubernetes đã xác nhận OOM nhưng panel không hiện, kiểm tra KSM scrape, owner mapping và điều kiện running; ghi lỗi cùng timestamp. Với DaemonSet, khác biệt phạm vi phải được ghi trong kết quả kiểm thử.

## 08.3 — Fixture kiểm tra min/max/avg/P95/P99 và điều kiện hiển thị

Tạo fixture `lab/testing/promtool/` với cadence 1m. Dùng đúng recording metric và labels từ PROMQL.md. Dùng `promql_expr_test` để đối chiếu hàm trên chuỗi đầu vào đã biết. Tách fixture tính percentile trên recording series khỏi fixture kiểm tra quy tắc mapping/coverage và gap. Gọi `promtool test rules` và ghi lệnh, phiên bản cùng kết quả.

### Fixture percentile theo cửa sổ

Tạo chuỗi theo thứ tự các mức trong bảng, lấy đúng số mẫu nằm trong từng range selector. Dùng các timestamp tách biệt hoặc nhóm fixture riêng. Tại mốc kết thúc T, cửa sổ loại mẫu đúng tại T trừ độ dài cửa sổ và lấy mẫu tại T. Thêm một mẫu ngoài biên có giá trị khác để phát hiện lỗi lệch cửa sổ.

| Cửa sổ | Phân phối mẫu trong cửa sổ | Min / Max | Avg | P95 / P99 |
|---|---|---|---|---|
| 24h | 1.390 mẫu ở mức 100, 20 ở mức 250, 30 ở mức 400 | 100 / 400 | 108⅓ | 100 / 400 |
| 7d | 9.400 mẫu ở mức 100, 480 ở mức 250, 200 ở mức 400 | 100 / 400 | 113.095238… | 250 / 400 |

Chạy cả CPU và RAM. Nạp CPU dưới dạng cores (100m = 0.1 cores) và RAM dạng bytes (100MiB = 104857600 bytes) rồi đối chiếu kết quả đã chuyển đơn vị theo dashboard. Bật `fuzzy_compare` nếu cần cho sai khác làm tròn floating-point của test và dùng sai số phù hợp khi đối chiếu số hiển thị. Kiểm tra hai loại chuỗi: tổng Deployment dùng ở tầng Usage và peak từng container dùng ở tầng Optimization. Thêm case hai Pod lệch pha để kiểm tra phải tổng hợp tại cùng timestamp trước khi tính percentile. Không cộng percentile riêng của từng Pod để thay cho percentile của tổng.

### Fixture chất lượng dữ liệu

- Tạo 1440 phút có expected container nhưng chỉ 1380 phút có đủ mẫu CPU, kỳ vọng độ phủ CPU xấp xỉ **95.83%**. Tạo case thứ hai dưới 95% để kiểm tra trạng thái thiếu dữ liệu theo ngưỡng lab. Không cộng phút thiếu vào avg hay diễn giải thành 0 usage.
- Tạo case history mới và scale 0 không có expected samples. Xác minh mẫu số trống hiển thị N/A. Tạo case thiếu request/limit và rollout có hai giá trị config để kiểm tra trạng thái và cột so sánh.
- Đối chiếu live bằng Prometheus API tại cùng timestamp với Grafana Query Inspector. Ghi observed sample count. Burst live chỉ tạo tín hiệu peak và kiểm tra pipeline. Fixture xác minh giá trị percentile và cửa sổ đầy đủ; đánh dấu 24h/7d live là pending nếu lịch sử chưa đủ.

## 08.4 — Đầu ra, nghiệm thu và checkpoint

| Đầu ra | Nội dung bắt buộc |
|---|---|
| `lab/testing/manifests/` | Namespace, manifest workload, script/config sinh tải có thời hạn và quy trình cleanup |
| `lab/testing/promtool/` | Fixtures percentile, biên 24h/7d, coverage, missing config; lệnh chạy |
| `lab/testing/RUNBOOK.md` | Cách chạy riêng từng case, thông số, điều kiện dừng tải, cách tiếp tục pending và gỡ đúng tài nguyên lab |
| `evidence/T08.md` | Bảng Case / Fixture hoặc Live / Expected / Actual / PASS-PENDING-BLOCKED-FAIL / link hoặc đường dẫn bằng chứng; link Grafana giữ đúng time range và scope |

Hoàn thành khi đã kiểm tra phân tách namespace, phạm vi DaemonSet, xung tải CPU/RAM, OOM, percentile và cách dashboard hiển thị thiếu dữ liệu/cấu hình. Nếu có lỗi dashboard, ghi giá trị mong đợi và thực tế, query tái lập tối thiểu và file panel liên quan. Giữ các workload idle hoặc tháo tải sau test. Chỉ xóa tài nguyên do T08 tạo khi cleanup được yêu cầu; ghi rõ tài nguyên còn lại và cách dọn.

Tiết kiệm token theo `QUY_TAC_CHAY.md`. Chạy lần lượt 08.1–08.4, chỉ xem 2–3 series đại diện mỗi case, lưu log dài vào evidence. Nếu đã có checkpoint thì chạy tiếp case chưa hoàn thành. Trước khi dừng, cập nhật dòng T08 và checkpoint trong `STATUS.md` với file đầu ra, kết quả từng nhóm, mốc kiểm tra lại lịch sử live và prompt resume nếu cần.

## Tham khảo

- [Prometheus unit testing for rules](https://prometheus.io/docs/prometheus/latest/configuration/unit_testing_rules/)
- [Prometheus query functions](https://prometheus.io/docs/prometheus/latest/querying/functions/)
- [Kubernetes memory requests and limits](https://kubernetes.io/docs/tasks/configure-pod-container/assign-memory-resource/)

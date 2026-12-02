# Quy tắc chạy prompt và dùng token

## Trước và trong khi chạy

1. Mỗi phiên chỉ thực hiện task được chỉ định. Đọc STATUS, phần kế hoạch liên quan và đúng heading PromQL mà task trỏ tới. Dùng `rg -n` để định vị, đọc đoạn ngắn. Tái sử dụng UID, cluster label, selector, lệnh và quyết định đã ghi.
2. Ngân sách tham khảo cho lời đáp của agent: tối đa 300 từ/task. Nếu có thể xem số liệu token thì lấy **8.000 token/task** làm mốc rà lại phạm vi; dành khoảng 1.000 token cuối cho kiểm chứng và checkpoint. Đây là ngân sách vận hành, mức thực tế tùy engine. Với task vượt ngân sách, chia thành checkpoint nhỏ trong cùng task, lưu tiến độ và câu lệnh resume.
3. Giới hạn đầu ra mỗi probe khoảng 30 dòng hoặc 2–3 series đại diện. Dùng jq, `rg`, `kubectl -o custom-columns` hoặc chọn trường liên quan. Lưu kết quả thô cục bộ nếu cần và dẫn đường dẫn. Dùng instant query cho thống kê, lọc theo workload khi test, tái sử dụng recording rules. Không dán manifest, dashboard JSON, query_range dump, log lớn hoặc secret vào chat.
4. Khi lỗi, lưu lệnh rút gọn, mã thoát, lỗi chính và giả thuyết. Sau hai lần lặp cùng lỗi, đổi cách kiểm chứng hoặc đánh dấu case bị chặn; tiếp tục phần độc lập trong task. Giữ chứng cứ phân biệt static/fixture/live.
5. Giữ phạm vi dashboard, PromQL, provisioning và fixture lab. Xác nhận context trước khi ghi vào cluster. Dùng cấu hình hiện có nếu tương thích; giữ bản sao manifest riêng của lab để có thể gỡ đúng phần đã thêm.

## Sau khi chạy

1. Kiểm tra tất cả mục nghiệm thu task. Cập nhật bảng STATUS đúng một dòng cho task đang làm và tối đa 6 dòng trong checkpoint gần nhất. Dùng `DONE`, `PARTIAL` hoặc `BLOCKED` theo bằng chứng. Không biến thiếu dữ liệu thành kết quả pass.
2. Đưa bằng chứng chi tiết vào `evidence/Txx.md`: thời điểm, scope, lệnh hoặc truy vấn, kết quả mong đợi/thực tế, link hoặc đường dẫn bằng chứng, lý do case pending.
3. Trả lời theo mẫu ngắn: **Trạng thái | File đầu ra | Kiểm tra PASS/PENDING/BLOCKED | Việc còn lại | ID và prompt kế tiếp**. Sau đó dừng. Chỉ mở phiên mới cho task sau và dùng STATUS để resume thay cho chép lịch sử hội thoại.

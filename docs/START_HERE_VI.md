# Bắt đầu từ đây | Ghost Revenue

Bạn có thể chạy toàn bộ ví dụ ngay khi chưa có tài khoản Kaggle. Repo này là mã tham khảo để thực hành. Phần bạn cần tự làm là tải Olist, diễn giải kết quả, xây dashboard, kiểm chứng các kết luận và công bố bài làm. Hãy tự viết lại truy vấn đối soát trước khi so với lời giải.

## Buổi đầu tiên trên Windows

1. Cài [Python 3.12](https://www.python.org/downloads/), [Git](https://git-scm.com/downloads) và [VS Code](https://code.visualstudio.com/). Cài [Power BI Desktop](https://www.microsoft.com/en-us/power-platform/products/power-bi/desktop) trước buổi 10. Có thể dùng [DB Browser for SQLite](https://sqlitebrowser.org/) để xem dữ liệu.
2. Giải nén. Mở thư mục chứa run.py trong VS Code bằng File → Open Folder. Chọn Terminal → New Terminal.
3. Nếu máy nhận lệnh python thay vì py, thay toàn bộ cụm py -3.12 bằng python, sau khi xác nhận phiên bản.

```powershell
py -3.12 --version
git --version
py -3.12 -m unittest discover -s tests -v
py -3.12 run.py --source demo
```

Bạn cần thấy 10 test OK, 7 kiểm tra đối soát đạt, 5 đơn đủ điều kiện, paid_cents = 46000 và naive_cents = 58000. Mở outputs/demo/ghost.sqlite trong DB Browser → Execute SQL. Chạy từng lệnh trong sql/investigate.sql. Thử giải thích vì sao D001 có 4 dòng JOIN nhưng chỉ có 2 khoản thanh toán. Tất cả số liệu demo đều giả lập.

## Dữ liệu Olist

Tải [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) từ Kaggle. Đăng nhập nếu được yêu cầu. Giải nén bên ngoài repo, chỉ chép ba tệp trong README vào data/raw. Giữ nguyên tên, dấu thập phân và định dạng ngày. Tránh mở rồi lưu CSV bằng Excel trước khi nạp.

```powershell
Get-ChildItem data/raw
py -3.12 run.py --source olist
Get-Content outputs/olist/summary.json
```

Ghi vào docs/findings.md ngày tải, phiên bản của bộ dữ liệu, số dòng, dấu vân tay SHA-256, ngày mua sớm nhất và muộn nhất, số đơn đủ điều kiện và lý do loại. Số tiền trong tệp đầu ra là centavo, 100 centavos = 1 BRL. Chỉ số inflation_pct đã tính theo phần trăm. Nếu đọc lại CSV, hãy kiểm tra trường source trong summary.json đi kèm trước khi diễn giải.

## Lịch 15 buổi | Mỗi buổi khoảng 2 giờ

| Buổi | Việc cần làm | Điều kiện hoàn thành |
| --- | --- | --- |
| 01 | Chuẩn bị môi trường, chạy demo, khởi tạo Git | 10 test đạt và giải thích được D001 |
| 02 | Tải 3 CSV và ghi nguồn | Kiểm tra được tên tệp, phiên bản và số dòng |
| 03 | Mô tả khóa và phạm vi | Phân biệt dòng hàng, khoản thanh toán, đơn hàng |
| 04 | Nạp dữ liệu, kiểm tra trường rỗng và quan hệ | Lưu hồ sơ chạy, xử lý có giải thích mọi lỗi đầu vào |
| 05 | Tự viết JOIN sai có chủ đích | Đối chiếu số dòng với n_items × n_payments |
| 06 | Gom từng phía, LEFT JOIN đơn hàng, phân loại | Một dòng mỗi đơn, giữ được đơn thiếu dữ liệu |
| 07 | Đối chiếu tổng độc lập, tính KPI | Số tiền khớp từng centavo trên cùng quần thể |
| 08 | Chạy lại, tạo tình huống lỗi bằng dữ liệu mẫu | Kết quả lặp lại và phát hiện lỗi chủ động |
| 09 | Viết kết luận từ Olist | Ba phát hiện hoặc kết quả bằng 0, kèm truy vấn |
| 10 | Nạp Power BI, tạo 12 measure | Đối chiếu tháng 1 và 2 của demo |
| 11 | Làm trang Overview và Causes | Bộ lọc đúng và đơn loại vẫn xem được |
| 12 | Làm trang Order detail, đổi sang Olist | So khớp SQL, kiểm tra drillthrough và ghi ảnh |
| 13 | Viết README tiếng Anh và quay demo | Có kết quả thực, nguồn và giới hạn rõ |
| 14 | Đưa mã lên GitHub và kiểm tra Actions | Đúng file, không có dữ liệu gốc hoặc thông tin bí mật |
| 15 | Clone sạch, chạy lại và phát hành | Tag v1.0.0, link công khai hoạt động, CV đúng kết quả |

## Đưa lên GitHub

Khởi tạo ở buổi 1, ngay trong thư mục có run.py. Nếu bạn đã clone một repo thì bỏ qua git init và không thêm lại origin. Khi Git yêu cầu tên hoặc email, cài thông tin đại diện của bạn cho repo này.

```powershell
git init -b main
git add .gitignore .github README.md run.py tests sql data/demo data/raw/.gitkeep docs powerbi
git status --short
git diff --cached --stat
git commit -m "chore: start payment reconciliation with synthetic controls"
```

Mỗi mốc chỉ commit phần đã làm hoặc sửa thực tế. Ví dụ, sau khi phân tích đơn hàng và thêm bằng chứng, dùng git add docs/findings.md rồi git commit -m "docs: explain verified order-level differences". Thêm ảnh đã ẩn mã đơn thực vào docs/images rồi liên kết tương đối từ README. Giữ PBIX cục bộ.

Buổi 14, tạo [repository trống](https://github.com/new) tên ghost-revenue, bỏ chọn tạo sẵn README, .gitignore và license. Đăng nhập GitHub qua Git Credential Manager nếu máy yêu cầu. Thay YOUR_USERNAME bằng tài khoản của bạn. Trước khi push, xem cả lịch sử và danh sách file. Nếu đã lỡ commit bí mật hoặc dữ liệu gốc, dừng lại, xử lý lịch sử cục bộ trước khi công khai.

```powershell
git status
git log --oneline --stat
git ls-files
git remote add origin https://github.com/YOUR_USERNAME/ghost-revenue.git
git remote -v
git push -u origin main
```

Mở tab Actions và kiểm tra workflow Reconciliation checks. Hãy phân biệt test chạy trên máy với trạng thái Actions trên GitHub. Khi kiểm tra xong, mở terminal ở một thư mục khác, clone sạch rồi chạy lại.

```powershell
git clone https://github.com/YOUR_USERNAME/ghost-revenue.git ghost-review
Set-Location ghost-review
py -3.12 -m unittest discover -s tests -v
py -3.12 run.py --source demo
```

Muốn kiểm tra cả Olist, chép lại ba CSV vào data/raw của bản clone và chạy với --source olist. So sánh mã băm đầu vào và KPI với lần trước. Nếu đã đạt, tại bản mã đã xác nhận chạy lệnh sau. Thêm mô tả dự án, chủ đề và ghim repo trên hồ sơ. Nếu repo đang riêng tư, chọn thời điểm công khai sau khi rà soát xong.

```powershell
git tag -a v1.0.0 -m "Verified reconciliation and portfolio report"
git push origin v1.0.0
```

[Tài liệu chính thức của GitHub](https://docs.github.com/en/migrations/importing-source-code/using-the-command-line-to-import-source-code/adding-locally-hosted-code-to-github)

## Khi gặp lỗi

- Không thấy run.py — dùng Get-ChildItem, chuyển vào đúng thư mục bằng Set-Location.
- Thiếu CSV — kiểm tra tên gốc, phần mở rộng .csv và tránh lồng thêm thư mục archive trong data/raw.
- Sai khóa hoặc sai định dạng — xem tên tệp và số dòng trong lỗi. Giữ nguyên bản gốc, phân tích nguyên nhân, ghi quy tắc và bổ sung test trước khi sửa.
- File đang mở — đóng DB Browser hoặc ứng dụng đang khóa đầu ra trên Windows. Chỉ sử dụng kết quả mới sau khi lệnh báo thành công.
- Power BI lệch 100 lần — kiểm tra kiểu dữ liệu, đơn vị centavo, định dạng phần trăm và điều kiện in_scope = 1.
- Đã có origin — dùng git remote -v để kiểm tra đúng nơi nhận. Nếu remote có lịch sử riêng, hợp nhất có kiểm soát. Tránh force push.
- Lần chạy Olist không có chênh lệch — báo cáo đúng số 0. Tách ví dụ giả lập riêng để minh họa rủi ro.

## Hướng nâng cấp sau v1.0

**DE, 3–4 buổi.** Dùng Docker Compose tạo PostgreSQL cục bộ. Giữ ba bảng raw với batch_id, nạp qua COPY, chuyển tiền thành NUMERIC hoặc BIGINT centavo. Giữ khóa, ràng buộc và transaction. Thử nạp lại cùng file, thêm dòng lỗi, mô phỏng dừng giữa chừng. So số đơn, tổng tiền và kết quả từng order_id với SQLite. Chỉ ghi vào CV sau khi chạy được từ máy sạch và có bằng chứng.

**Analytics Engineer, 2–3 buổi.** Chuyển hai phép gom nhóm thành mô hình dbt, dùng ref để ghép vào fct_order_audit, thêm mart_monthly. Kiểm tra unique, not_null, relationships, accepted_values và phép đối chiếu tổng độc lập. Chạy dbt build, lưu tài liệu và sơ đồ phụ thuộc. Có thể dùng lại PostgreSQL ở bước DE.

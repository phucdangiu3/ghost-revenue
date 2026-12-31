# Ghost Revenue · Hướng dẫn chạy trên Windows

Mở thư mục gốc của dự án trong VS Code. Dùng PowerShell và Python 3.12. Chọn cách chạy theo phần bạn muốn xem.

## 1. Xem nhanh ví dụ

```powershell
python -m unittest discover -s tests -v
python run.py --source demo
```

Ví dụ có 8 đơn giả lập, trong đó 5 đơn đủ điều kiện. Tổng thanh toán ghi nhận là 460 BRL. Nối trực tiếp từng dòng hàng với các lần thanh toán làm tổng tăng lên 580 BRL. Xem đơn D001 trong `outputs/demo/audit.csv` để kiểm tra cách tính.

## 2. Phân tích Olist bằng SQLite và pandas

Tải [9 tệp CSV của Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) và giải nén trực tiếp vào `data/raw/`. Giữ nguyên tên tệp. Chạy từ thư mục gốc dự án.

```powershell
python run.py --source olist
```

SQLite dùng ba tệp đơn hàng, dòng hàng và thanh toán. Mở `outputs/olist/kpis.csv` để xem kết quả. Nếu muốn chạy hai notebook, cài `python -m pip install -r requirements.txt` trong môi trường ảo, chọn đúng kernel rồi chạy notebook 01 trước 02.

## 3. Chạy PostgreSQL và mở Power BI

Với máy mới, làm theo [hướng dẫn tạo database và cấu hình môi trường](../README.md#reproduce-the-olist-results). Nếu đã có database và tệp `.env`, kích hoạt môi trường ảo rồi chạy lệnh sau.

```powershell
python scripts/run_pipeline.py
```

Khi thấy `STEP 18 PASS`, mở `powerbi/GhostRevenue.pbip` trong Power BI Desktop và bấm **Home → Refresh**. [Hướng dẫn xem từng trang](../powerbi/README.md).

Khi bỏ hết bộ lọc, báo cáo có 96.477 đơn đủ điều kiện. Phép JOIN mô phỏng làm tổng thanh toán tăng 28,23%. Bộ dữ liệu chưa đủ để kết luận Olist đã thu thừa tiền hay chịu thiệt hại tài chính.

## Khi cần kiểm tra

- Nếu thấy `UNCHANGED`, dữ liệu nguồn trùng với bảng đã nạp. Bạn có thể tiếp tục.
- Nếu chương trình dừng ở một bước, đọc dòng `[FAILED]`, sửa nguyên nhân và chạy lại. Các bước SQL đã commit vẫn còn hiệu lực.
- Không đưa `.env`, dữ liệu Olist gốc, thư mục `outputs/` hay bộ nhớ đệm của Power BI lên GitHub.

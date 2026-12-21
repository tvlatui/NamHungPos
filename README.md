# CH Nam Hùng — iOS Native App (SwiftUI V1)

Ứng dụng iOS Native (SwiftUI, iOS 16+) kết nối trực tiếp hệ thống **Nam Hùng POS** (`https://pos.namhung.site` hoặc mạng LAN `192.168.1.21:3000`).

## Tính năng bản V1
- **Bán hàng POS:** Nhiều tab hóa đơn treo, tìm hàng không dấu cực nhanh (7.500+ SKU), quét mã vạch camera gốc `AVFoundation`, chọn khách hàng & bảng giá, điều chỉnh giá/giảm giá, thanh toán tiền mặt / chuyển khoản / ghi nợ + mã VietQR Napas 247.
- **Hàng hóa:** Danh sách rút gọn (Tên + Giá bán), chạm xem chi tiết/tồn/vốn (chỉ Chủ CH thấy giá vốn), thêm/sửa/xóa hàng, **in tem mã vạch 74×22mm thẳng ra máy in LAN TCP 9100**.
- **Khách hàng & Công nợ:** Danh sách rút gọn + nút **Thu nợ** nhanh + Chi tiết lịch sử giao dịch + Điều chỉnh nợ + Sửa/Xóa khách hàng.
- **Hóa đơn đã bán:** Lọc theo trạng thái, xem chi tiết, **in AirPrint**, hiện VietQR, hủy hóa đơn & hoàn kho.
- **Menu & Cài đặt:** Mở nhanh Nhập hàng AI, Trợ lý Báo Giá AI, Kiểm kho, Sổ quỹ, Báo cáo, Mẫu in... ngay trong app; đổi 5 giao diện (Ấm áp / Sáng / Nhanh gọn / Nền tối / Mặc định), đổi server LAN/Từ xa, đổi ca Chủ CH / Nhân viên bằng PIN.

## Cách build file `.ipa` miễn phí trên GitHub & cài vào SideStore + LocalDevVPN
1. Tạo 1 repository mới trên GitHub (ví dụ `namhung-pos-ios`, để **Public** để được miễn phí không giới hạn phút build macOS — mã nguồn **không chứa bất kỳ mật khẩu hay API key nào**).
2. Đẩy thư mục `ios-app` lên repo GitHub đó.
3. Vào tab **Actions** trên GitHub → đợi ~2 phút cho workflow `Build NamHungPOS iOS IPA (SideStore)` chạy xanh.
4. Vào mục **Releases → latest**:
   - **Cách A (cài trực tiếp):** Tải file `NamHungPOS.ipa` về iPhone → Mở bằng **SideStore** (bật **LocalDevVPN** trước) để ký và cài đặt.
   - **Cách B (tự động cập nhật như App Store):** Copy link `https://github.com/<TEN_GITHUB>/namhung-pos-ios/releases/download/latest/source.json` → Mở **SideStore → Sources → `+`** → dán link đó vào → bấm **Cài đặt CH Nam Hùng**.

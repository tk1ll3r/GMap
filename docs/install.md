# Cài lên iPhone

`scripts/install.sh` ký IPA bằng Apple ID miễn phí và cài qua cáp từ máy Ubuntu.

## Lần đầu

1. Đăng nhập Apple ID, rồi gõ mật khẩu và mã 6 số trong terminal:

   ```sh
   scripts/install.sh login <Apple ID>
   ```

2. Cắm cáp, mở khoá iPhone và chọn Tin cậy máy tính này.
3. Lấy gói và cài:

   ```sh
   scripts/ipa.sh
   scripts/install.sh
   ```

4. Nếu iPhone báo nhà phát triển chưa tin cậy: Cài đặt, Cài đặt chung, Quản lý VPN & Thiết bị, chọn Apple ID của bạn rồi bấm Tin cậy.

Script dùng bản Impactor đã sửa ở `~/Applications/Impactor-patched`. Bản gốc xin mã xác nhận từ một máy chủ hay báo lỗi 503, bản sửa hỏi `new.ani.sidestore.io`.

Script không thu hồi chứng chỉ, vì các app khác trên iPhone có thể đang dùng chứng chỉ cũ.

## Các gói trong `out/`

| Tệp | Nội dung |
|---|---|
| `GNavi.ipa` | App đầy đủ. Có số nhà TP.HCM nếu máy bạn có `App/Resources/numbers.bin` ([cách tạo](data.md#số-nhà-và-hẻm-ở-tphcm)) |
| `GNavi-gon.ipa` | Không có thẻ trên màn hình khoá và nút Chia sẻ. Dùng khi cài bị lỗi ở một tệp `.appex`: `scripts/install.sh out/GNavi-gon.ipa` |

`scripts/ipa.sh <nhánh>` lấy bản build của một nhánh khác `main`.

## App trên vòng

Sau khi cập nhật GNavi trên iPhone, mở tab Đồng hồ. Nếu vòng còn bản cũ, app mời cập nhật.

Vòng chỉ nhận bản cập nhật ký bằng đúng chứng chỉ của bản đang cài. Nếu vòng từ chối, vào mục Ứng dụng trong tab Đồng hồ, xoá GNavi khỏi vòng rồi cài lại.

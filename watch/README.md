# App trên vòng

Vela quick app cho Xiaomi Smart Band 10. `scripts/watch.sh` chạy test, đóng gói và chép kết quả vào `App/Resources/DuongDi.rpk`; app iPhone cài tệp đó lên vòng qua Bluetooth. Cần Docker.

| Đường dẫn | Nội dung |
|---|---|
| `src/pages/index/index.ux` | trang duy nhất: mặt chữ, bản đồ, HUD |
| `src/common/ride.js` | đọc tin từ điện thoại |
| `src/common/map.js` | treo và dịch ảnh bản đồ |
| `src/common/shake.js` | nhận ra cú lắc |
| `test/` | test chạy bằng `node --test`, kịch bản cho vòng ảo |

Đổi app thì tăng `versionCode` trong `src/manifest.json`, `VERSION` trong `src/common/ride.js` và `watchVersion` trong `App/Model/BandManager.swift`.

## Chứng chỉ

Vòng chỉ nhận bản cập nhật ký bằng đúng chứng chỉ của bản đang cài. Chứng chỉ và khoá riêng nằm trong `watch/sign/`, không có trong git, nên hãy sao lưu thư mục này. `certificate.sha256` ghi dấu vân tay của chứng chỉ đúng: `scripts/watch.sh` không đóng gói bằng chứng chỉ khác, còn `scripts/check-rpk.py` kiểm lại gói đã commit.

Bạn dựng bản riêng thì tạo chứng chỉ của mình, rồi xoá GNavi khỏi vòng trước khi cài:

```sh
mkdir -p watch/sign/release
openssl req -x509 -newkey rsa:2048 -nodes -days 36500 -sha256 -subj "/CN=GNavi" \
  -keyout watch/sign/release/private.pem -out watch/sign/release/certificate.pem
cp -r watch/sign/release watch/sign/debug
sha256sum < watch/sign/release/certificate.pem | cut -d' ' -f1 > watch/certificate.sha256
```

## Hình và chữ

`scripts/art/make_band_icons.py` vẽ mũi tên và biển báo. `scripts/art/make_fonts.py` cắt phông Roboto còn chữ Latin và chữ Việt (giấy phép OFL, `src/common/OFL.txt`).

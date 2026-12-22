# App trên Band 10

`scripts/watch.sh` chạy test, đóng gói và chép kết quả vào `App/Resources/DuongDi.rpk`. Cần Docker.

`watch/sign` chứa chứng chỉ ký, không nằm trong git. Band chỉ nhận bản cập nhật ký bằng đúng chứng chỉ cũ, nên hãy sao lưu thư mục này.

`scripts/make_band_icons.py` vẽ lại mũi tên. Phông Barlow Semi Condensed theo giấy phép OFL (`src/common/OFL.txt`), đã cắt còn chữ Latin và chữ Việt.

`scripts/band-demo.sh` mở app trên Band ảo của Xiaomi và chụp màn hình. Máy ảo không có kênh nói chuyện với điện thoại, nên bản thử thay kênh đó bằng `test/fake-phone.js` phát lại các tin đã ghi.

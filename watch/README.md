# App trên Band 10

`scripts/watch.sh` chạy test, đóng gói và chép kết quả vào `App/Resources/DuongDi.rpk`. Cần Docker.

`watch/sign` chứa chứng chỉ ký, không nằm trong git. Band chỉ nhận bản cập nhật ký bằng đúng chứng chỉ cũ, nên hãy sao lưu thư mục này.

`scripts/make_band_icons.py` vẽ lại mũi tên. Phông Roboto theo giấy phép OFL (`src/common/OFL.txt`); `scripts/make_fonts.py` cắt còn chữ Latin và chữ Việt.

`scripts/band-emu.sh` tải Band ảo của Xiaomi (khoảng 420 MB) và chạy nó trong container `band10`. File nằm ở `~/.cache/duongdi-emu`, chiếm khoảng 2,5 GB; xoá thư mục đó và container là sạch.

`scripts/band-demo.sh` mở app trên Band ảo, bấm hoặc kéo trên mặt kính nếu cần, và chụp màn hình. Máy ảo không có kênh nói chuyện với điện thoại, nên bản thử thay kênh đó bằng `test/fake-phone.js` phát lại các tin đã ghi. `swift run MapPreview` trong `Core` ghi ra một chuyến đi như vậy từ tuyến đường thật.

# GNavi

App chỉ đường cho iPhone (iOS 16.4 trở lên), hiện chỗ rẽ và bản đồ trên Xiaomi Smart Band 10.

## Thư mục

- `App/`: app iPhone. `LiveActivity/` là màn hình khoá và Dynamic Island, `ShareExtension/` là nút Chia sẻ.
- `Core/`: phần không cần iPhone nên test được trên Linux. `NavCore` lo luật dẫn đường, `BandLink` nói chuyện với vòng, `BandMap` vẽ bản đồ cho vòng và quản lý vùng bản đồ tải về.
- `watch/`: app chạy trên vòng (Vela quick app).
- `UITests/`: chuyến đi thử trong simulator.

## Dựng app

Máy macOS của GitHub biên dịch mỗi khi đẩy lên `main`. `scripts/ipa.sh` lấy bản mới nhất về `out/GNavi.ipa`.

Chạy thử trong simulator và chụp từng màn hình: `gh workflow run simulator.yml`. Mỗi lần khoảng 8 phút macOS; gói miễn phí có chừng 190 phút một tháng.

Test phần lõi trên máy này: `scripts/test.sh`. Đóng gói lại app trên vòng: `scripts/watch.sh`.

## Cài lên iPhone

IPA chưa ký. Cắm cáp, mở khoá iPhone rồi chạy `scripts/install.sh`: script ký bằng Apple ID miễn phí và cài qua cáp. Bản ký miễn phí dùng được 7 ngày, chạy lại lệnh này để ký thêm 7 ngày, dữ liệu trong app vẫn còn.

- Lần đầu, hoặc khi phiên đăng nhập hết hạn: `scripts/install.sh login <Apple ID>`, rồi gõ mật khẩu và mã 6 số trong terminal.
- Script dùng bản Impactor đã sửa ở `~/Applications/Impactor-patched`. Bản gốc xin mã xác nhận từ một máy chủ hay báo lỗi 503, bản sửa hỏi `new.ani.sidestore.io`.
- Script không bao giờ thu hồi chứng chỉ, vì các app khác trên iPhone đang dùng chứng chỉ cũ.
- Lỗi ở một tệp `.appex`: `scripts/install.sh out/GNavi-gon.ipa`. Bản này không có thẻ trên màn hình khoá và nút Chia sẻ, còn lại giống hệt.

## Thử app trên vòng mà không cần vòng

`scripts/band-emu.sh` dựng một vòng ảo trong Docker (container `band10`). `scripts/band-demo.sh kịch-bản.js ảnh.png "1 3"` cài app lên vòng ảo, phát lại các tin trong kịch bản và chụp mặt kính sau mỗi khoảng chờ. `MapPreview` trong `Core/` viết ra kịch bản như thế từ một tuyến thật.

## Dữ liệu đường để tìm đường khi mất mạng

`scripts/build_roads.sh` tải bản OpenStreetMap mới nhất của Việt Nam và tạo bốn tệp trong `out/roads/`: cả nước, miền Nam, miền Trung, miền Bắc. Cần Docker, 6 GB trống và khoảng 6 phút. iPhone chỉ cần một tệp.

Chép vào iPhone: cắm cáp, mở ứng dụng Tệp của Ubuntu, chọn “Documents on” kèm tên iPhone, mở thư mục GNavi rồi thả tệp vào.

Phiên bản Valhalla trong script phải trùng với phiên bản bên trong app (`Valhalla` trong `project.yml`).

## Trạm xăng, trạm sạc và camera

`python3 scripts/update_places.py` tạo lại `App/Resources/places.json`. Trạm xăng, trạm sạc và camera tốc độ lấy từ OpenStreetMap. Camera do công an công bố nằm trong `scripts/cameras.csv`: mỗi dòng một vị trí, dòng chưa có toạ độ thì không vào app và cột `note` ghi lý do. Thêm nguồn mới thì khai báo tên, ngày và link ở `SOURCES` trong script.

Không đưa vào đây dữ liệu lấy từ VietMap, Waze hay Mapillary: điều khoản của họ không cho dùng trong app dẫn đường khác.

## Cần sao lưu

`watch/sign/` giữ chứng chỉ ký app trên vòng và không nằm trong git. Mất nó thì bản sau không cài đè lên bản cũ trên vòng được.

## Giấy phép

Mã nguồn của GNavi dùng giấy phép MIT, xem `LICENSE`. Những phần lấy từ nơi khác giữ giấy phép gốc:

- Dữ liệu OpenStreetMap (`places.json`, các ô bản đồ và dữ liệu đường mẫu): © OpenStreetMap contributors, [ODbL](https://www.openstreetmap.org/copyright).
- Các kiểu bản đồ và thư viện vẽ bản đồ: xem `App/Resources/licenses.txt`.
- Phông Roboto trên vòng: SIL Open Font License 1.1, xem `watch/src/common/OFL.txt`.

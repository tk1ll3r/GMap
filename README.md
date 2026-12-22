# Đường Đi

App chỉ đường cho iPhone (iOS 16.4 trở lên), hiện chỗ rẽ và bản đồ trên Xiaomi Smart Band 10.

## Thư mục

- `App/`: app iPhone. `LiveActivity/` là màn hình khoá và Dynamic Island, `ShareExtension/` là nút Chia sẻ.
- `Core/`: phần không cần iPhone nên test được trên Linux. `NavCore` lo luật dẫn đường, `BandLink` nói chuyện với vòng, `BandMap` vẽ bản đồ cho vòng và quản lý vùng bản đồ tải về.
- `watch/`: app chạy trên vòng (Vela quick app).
- `UITests/`: chuyến đi thử trong simulator.

## Dựng app

Máy macOS của GitHub biên dịch mỗi khi đẩy lên `main`. `scripts/ipa.sh` lấy bản mới nhất về `out/DuongDi.ipa`.

Chạy thử trong simulator và chụp từng màn hình: `gh workflow run simulator.yml`. Mỗi lần khoảng 8 phút macOS; gói miễn phí có chừng 190 phút một tháng.

Test phần lõi trên máy này: `scripts/test.sh`. Đóng gói lại app trên vòng: `scripts/watch.sh`.

## Cài lên iPhone

IPA chưa ký. Trên Ubuntu có thể ký bằng Apple ID miễn phí và cài qua cáp với [iloader](https://github.com/nab138/iloader) (Import IPA). Bản ký miễn phí dùng được 7 ngày rồi phải ký lại.

- iloader báo lỗi ở một tệp `.appex`: dùng `out/DuongDi-gon.ipa`. Bản này không có thẻ trên màn hình khoá và nút Chia sẻ, còn lại giống hệt.
- Lỗi `0xe8008024` hoặc `0xe8008018`: Apple đang chặn Apple ID đó. [Báo cáo #653](https://github.com/nab138/iloader/issues/653) ghi rằng đổi sang Apple ID khác thì cài được.

## Dữ liệu đường để tìm đường khi mất mạng

`scripts/build_roads.sh` tải bản OpenStreetMap mới nhất của Việt Nam và tạo bốn tệp trong `out/roads/`: cả nước, miền Nam, miền Trung, miền Bắc. Cần Docker, 6 GB trống và khoảng 6 phút. iPhone chỉ cần một tệp.

Chép vào iPhone: cắm cáp, mở ứng dụng Tệp của Ubuntu, chọn “Documents on” kèm tên iPhone, mở thư mục Đường Đi rồi thả tệp vào.

Phiên bản Valhalla trong script phải trùng với phiên bản bên trong app (`Valhalla` trong `project.yml`).

## Cần sao lưu

`watch/sign/` giữ chứng chỉ ký app trên vòng và không nằm trong git. Mất nó thì bản sau không cài đè lên bản cũ trên vòng được.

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

`scripts/band-emu.sh` dựng một vòng ảo trong Docker (container `band10`). `scripts/band-demo.sh kịch-bản.js ảnh.png "1 3"` cài app lên vòng ảo, phát lại các tin trong kịch bản và chụp mặt kính sau mỗi khoảng chờ. `MapPreview` trong `Core/` viết ra kịch bản như thế từ một tuyến thật. Những gì đã đo được nằm ở `docs/band-drawing.md` (vẽ trên vòng, đổi tuyến giữa chuyến), `docs/band-latency.md` (đường truyền) và `docs/band-link.md` (nối lại vòng khi Mi Fitness cũng đang dùng).

## Chọn tuyến

Trước khi đi, app đưa ra tối đa năm tuyến. Người đi chọn kiểu đường (Cân bằng, Đường lớn, Đường nhỏ) và có tránh phà hay không; mặc định là tránh, khi đó tuyến có phà đứng cuối danh sách. Khi đang đi, nút “Đổi tuyến” cho tối đa ba tuyến khác, trong đó có một tuyến tránh đoạn ngay phía trước.

Tham số của từng kiểu, luật bỏ tuyến trùng và số đo nằm ở `docs/routes.md`.

## Dữ liệu đường để tìm đường khi mất mạng

`scripts/build_roads.sh` tải bản OpenStreetMap mới nhất của Việt Nam và tạo bốn tệp trong `out/roads/`: cả nước, miền Nam, miền Trung, miền Bắc. Cần Docker, 6 GB trống và khoảng 6 phút. iPhone chỉ cần một tệp.

Chép vào iPhone: cắm cáp, mở ứng dụng Tệp của Ubuntu, chọn “Documents on” kèm tên iPhone, mở thư mục GNavi rồi thả tệp vào.

Phiên bản Valhalla trong script phải trùng với phiên bản bên trong app (`Valhalla` trong `project.yml`).

## Số nhà và hẻm ở TP.HCM

`scripts/build_numbers.sh` tạo `App/Resources/numbers.bin`: mỗi đường có các mốc số nhà ở hai bên, mỗi hẻm có đường đi từ đầu hẻm vào trong. Cần `python3`, 1 GB trống, mất khoảng 3 phút ngoài thời gian tải 340 MB. Không có tệp này thì app vẫn chạy, chỉ thiếu phần số nhà.

App dùng tệp cho ba việc, đều không cần mạng:

- Tìm `391/31/9 Trần Hưng Đạo`, `số 9 hẻm 391/31`, `9 xẹt 3`… Hẻm nào chưa có dữ liệu thì kết quả ghi “Chưa rõ hẻm …” và dẫn tới chỗ gần nhất đã biết.
- 400 m cuối chuyến, điện thoại hiện số nhà đang đi ngang, ví dụ “Số 345 · hẻm 391 phải”. Vòng hiện “345 · hẻm 391 phải” ở chỗ tên đường.
- Tới nơi, vòng ghi các nhánh phải vào: “Hẻm 391/31 · số 9”.

Thêm `--test` thì script để riêng 1.600 địa chỉ và dựng một tệp không có chúng, để đo app tìm lệch bao nhiêu. Cách chạy nằm ở đầu `scripts/build_numbers.py`.

## HUD khi không dẫn đường

Công tắc nằm trong tab Đồng hồ. Khi bật, vòng hiện giờ, tốc độ, biển giới hạn, tên đường và ba biển báo hoặc camera gần nhất phía trước, không cần chọn nơi đến. Trong cùng thẻ đó chọn được loại xe, tay đeo, loại biển muốn báo và có đọc thành tiếng hay không. Trang Giao diện HUD chỉnh cỡ, màu và những phần hiện trên mặt vòng.

HUD nghỉ sau 5 phút đứng yên và tự bật lại khi xe chạy. Đứng yên hai giờ thì HUD ngủ, mở app là chạy tiếp. Lúc HUD bật, app dùng GPS cả khi tắt màn hình.

Đoạn đường phía trước đoán từ ô bản đồ: app đi thẳng theo con đường đang chạy, tối đa 1,2 km. Rẽ sang đường khác thì đoán lại.

## Lắc vòng để mở GNavi

Trong Cài đặt có công tắc “Lắc vòng để mở”. Khi bật, Quick App trên Xiaomi Smart Band 10 nhận hai lần lắc trong khoảng một giây và gửi sự kiện qua Bluetooth. GNavi chuyển về tab dẫn đường khi đang hiện trên iPhone. Khi chạy nền, iPhone hiện thông báo để người dùng chạm mở app.

Tính năng cần Quick App GNavi đang mở trên vòng, Bluetooth đang nối và firmware Vela có API accelerometer. iOS không cho ứng dụng tự đưa giao diện lên trước từ sự kiện Bluetooth khi app đang nền.

## Máy chủ

GNavi không có máy chủ riêng. App hỏi thẳng các dịch vụ công cộng dùng dữ liệu OpenStreetMap:

- `valhalla1.openstreetmap.de`: tìm đường, giới hạn tốc độ và loại đường. Mỗi chuyến app hỏi ba tới năm lần để có đủ tuyến, rồi một lần cho mỗi tuyến để biết loại đường; các lần cách nhau 1,1 giây. Khi HUD bật, app gửi vị trí và khoảng 1 km đường phía trước.
- `photon.komoot.io`: tìm địa điểm. Vị trí gửi kèm được làm tròn còn khoảng 1 km.
- `tiles.openfreemap.org`: ô bản đồ.
- `s3.amazonaws.com/elevation-tiles-prod`: độ cao, chỉ khi bật bản đồ địa hình.

Khi bạn chia sẻ một nơi từ Google Maps sang GNavi, app hỏi `maps.app.goo.gl` xem liên kết trỏ tới đâu. Liên kết từ iPhone thường chỉ có tên và mã địa điểm, không có toạ độ; khi đó app gửi mã ấy cho `www.google.com` để hỏi vị trí. Trang trả lời không phải API chính thức. Nếu Google đổi trang này thì sửa `GooglePlace` trong `Core/`; trong lúc chờ, app tìm theo tên và thành phố.

Địa chỉ của hai dịch vụ đầu nằm trong `App/Model/Services.swift`, đổi ở đó nếu muốn dùng máy chủ của mình. Có tệp dữ liệu đường trên iPhone (phần trên) thì app tự tìm đường khi máy chủ không trả lời.

## Trạm xăng, trạm sạc và camera

`python3 scripts/update_places.py` tạo lại `App/Resources/places.json`. Trạm xăng, trạm sạc và camera tốc độ lấy từ OpenStreetMap. Camera do công an công bố nằm trong `scripts/cameras.csv`: mỗi dòng một vị trí, dòng chưa có toạ độ thì không vào app và cột `note` ghi lý do. Thêm nguồn mới thì khai báo tên, ngày và link ở `SOURCES` trong script.

Không đưa vào đây dữ liệu lấy từ VietMap, Waze hay Mapillary: điều khoản của họ không cho dùng trong app dẫn đường khác.

## Biển báo và đường cao tốc

`python3 scripts/update_signs.py` tạo lại `App/Resources/signs.json`: biển cấm rẽ, đường ngang đường sắt và gờ giảm tốc cho HUD.

`python3 scripts/update_expressways.py` tạo lại `Core/Sources/NavCore/Resources/expressways.json`: những đoạn cao tốc cho xe máy vào. Tuyến xe máy nào đi qua cao tốc ngoài danh sách này thì bị bỏ.

Cả hai lấy từ OpenStreetMap, và giữ tệp cũ nếu máy chủ trả lời thiếu.

## Cần sao lưu

`watch/sign/` giữ chứng chỉ ký app trên vòng và không nằm trong git. Mất nó thì bản sau không cài đè lên bản cũ trên vòng được.

## Giấy phép

Mã nguồn của GNavi dùng giấy phép MIT, xem `LICENSE`. Những phần lấy từ nơi khác giữ giấy phép gốc:

- Dữ liệu OpenStreetMap (`places.json`, `signs.json`, `expressways.json`, các ô bản đồ, dữ liệu đường mẫu và dữ liệu trong các bài test): © OpenStreetMap contributors, [ODbL](https://www.openstreetmap.org/copyright).
- Số nhà (`numbers.bin`): OpenStreetMap trộn với địa chỉ của [Overture Maps](https://docs.overturemaps.org/attribution/) từ Meta, Microsoft (CDLA-Permissive-2.0) và AllThePlaces (CC0). Tệp chung theo ODbL.
- Các kiểu bản đồ và thư viện vẽ bản đồ: xem `App/Resources/licenses.txt`.
- Phông Roboto trên vòng: SIL Open Font License 1.1, xem `watch/src/common/OFL.txt`.

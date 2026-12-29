# Dữ liệu và máy chủ

## Máy chủ

GNavi không có máy chủ riêng. App hỏi thẳng các dịch vụ công cộng dùng dữ liệu OpenStreetMap:

- `valhalla1.openstreetmap.de`: tìm đường, giới hạn tốc độ và loại đường. Mỗi chuyến app hỏi ba tới năm lần để có đủ tuyến, rồi một lần cho mỗi tuyến để biết loại đường; các lần cách nhau 1,1 giây. Khi HUD bật, app gửi vị trí và khoảng 1 km đường phía trước.
- `photon.komoot.io`: tìm địa điểm. Vị trí gửi kèm được làm tròn còn khoảng 1 km.
- `tiles.openfreemap.org`: ô bản đồ.
- `s3.amazonaws.com/elevation-tiles-prod`: độ cao, chỉ khi bật bản đồ địa hình.

Khi bạn chia sẻ một nơi từ Google Maps sang GNavi, app hỏi `maps.app.goo.gl` xem liên kết trỏ tới đâu. Liên kết từ iPhone thường chỉ có tên và mã địa điểm, không có toạ độ; khi đó app gửi mã ấy cho `www.google.com` để hỏi vị trí. Trang trả lời không phải API chính thức. Nếu Google đổi trang này thì sửa `GooglePlace` trong `Core/`; trong lúc chờ, app tìm theo tên và thành phố.

Địa chỉ của hai dịch vụ đầu nằm trong `App/Model/Services.swift`, đổi ở đó nếu muốn dùng máy chủ của mình. Có tệp dữ liệu đường trên iPhone (phần dưới) thì app tự tìm đường khi máy chủ không trả lời.

## Dữ liệu đường để tìm đường khi mất mạng

`scripts/data/build_roads.sh` tải bản OpenStreetMap mới nhất của Việt Nam và tạo bốn tệp trong `out/roads/`: cả nước, miền Nam, miền Trung, miền Bắc. Cần Docker, 6 GB trống và khoảng 6 phút. iPhone chỉ cần một tệp.

Chép vào iPhone: cắm cáp, mở ứng dụng Tệp của Ubuntu, chọn “Documents on” kèm tên iPhone, mở thư mục GNavi rồi thả tệp vào.

Phiên bản Valhalla trong script phải trùng với phiên bản bên trong app (`Valhalla` trong `project.yml`).

## Số nhà và hẻm ở TP.HCM

`scripts/data/build_numbers.sh` tạo `App/Resources/numbers.bin`: mỗi đường có các mốc số nhà ở hai bên, mỗi hẻm có đường đi từ đầu hẻm vào trong. Cần `python3`, 1 GB trống, mất khoảng 3 phút ngoài thời gian tải 340 MB. Không có tệp này thì app vẫn chạy, chỉ thiếu phần số nhà.

App dùng tệp cho ba việc, đều không cần mạng:

- Tìm `391/31/9 Trần Hưng Đạo`, `số 9 hẻm 391/31`, `9 xẹt 3`… Hẻm nào chưa có dữ liệu thì kết quả ghi “Chưa rõ hẻm …” và dẫn tới chỗ gần nhất đã biết.
- 400 m cuối chuyến, điện thoại hiện số nhà đang đi ngang, ví dụ “Số 345 · hẻm 391 phải”. Vòng hiện “345 · hẻm 391 phải” ở chỗ tên đường.
- Tới nơi, vòng ghi các nhánh phải vào: “Hẻm 391/31 · số 9”.

Thêm `--test` thì script để riêng 1.600 địa chỉ và dựng một tệp không có chúng, để đo app tìm lệch bao nhiêu. Cách chạy nằm ở đầu `scripts/data/build_numbers.py`.

## Trạm xăng, trạm sạc và camera

`python3 scripts/data/update_places.py` tạo lại `App/Resources/places.json`. Trạm xăng, trạm sạc và camera tốc độ lấy từ OpenStreetMap. Camera do công an công bố nằm trong `scripts/data/cameras.csv`: mỗi dòng một vị trí, dòng chưa có toạ độ thì không vào app và cột `note` ghi lý do. Thêm nguồn mới thì khai báo tên, ngày và link ở `SOURCES` trong script.

Repo này không nhận dữ liệu lấy từ VietMap, Waze hay Mapillary: điều khoản của họ không cho dùng trong app dẫn đường khác. CI báo lỗi nếu có tệp như vậy.

## Biển báo và đường cao tốc

`python3 scripts/data/update_signs.py` tạo lại `App/Resources/signs.json`: biển cấm rẽ, đường ngang đường sắt và gờ giảm tốc cho HUD và cho lớp Biển báo trên bản đồ. Thiếu biển nào thì thêm vào OpenStreetMap rồi chạy lại lệnh này.

`python3 scripts/data/update_expressways.py` tạo lại `Core/Sources/NavCore/Resources/expressways.json`: những đoạn cao tốc cho xe máy vào. Tuyến xe máy nào đi qua cao tốc ngoài danh sách này thì bị bỏ.

Cả hai lấy từ OpenStreetMap, và giữ tệp cũ nếu máy chủ trả lời thiếu.

## Tệp biển báo của riêng bạn

App vẽ thêm được biển từ một tệp `.json` của bạn. Có hai cách đưa vào: để tệp ở `App/Resources/own-signs.json` rồi chạy `scripts/ipa.sh`, hoặc bấm “Chọn tệp biển báo” trong app. Tệp này nằm trong `.gitignore`, và gói cài đã ghép tệp chỉ nên cài lên máy của bạn.

```json
{"source": "Tên nguồn", "about": "Lấy khi nào, ra sao", "link": "https://example.org",
 "kinds": [{"title": "Cấm đỗ xe", "note": "Có thể chỉ cấm theo giờ.", "show": "still", "vehicles": ["car"], "picture": "PNG mã hoá base64"}],
 "posts": [[10.7767, 106.7032, [0, 202303, 202609]]]}
```

Mỗi dòng trong `posts` là một cột: vĩ độ, kinh độ, rồi từng biển với số thứ tự trong `kinds`, tháng thấy lần đầu và lần cuối. `show` là một trong bốn giá trị:

- `far`: hiện từ mức thu phóng 15.
- `near`: từ mức 16.
- `still`: từ mức 17, ẩn khi đang chạy.
- `camera`: từ mức 14, bật tắt theo nút Camera.

Tệp không ghi biển quay về hướng nào, nên app chỉ vẽ lên bản đồ. HUD, giọng đọc và vòng không báo các biển này.

## Giấy phép dữ liệu

- Dữ liệu OpenStreetMap (`places.json`, `signs.json`, `expressways.json`, các ô bản đồ, dữ liệu đường mẫu và dữ liệu trong các bài test): © OpenStreetMap contributors, [ODbL](https://www.openstreetmap.org/copyright).
- Số nhà (`numbers.bin`): OpenStreetMap trộn với địa chỉ của [Overture Maps](https://docs.overturemaps.org/attribution/) từ Meta, Microsoft (CDLA-Permissive-2.0) và AllThePlaces (CC0). Tệp chung theo ODbL.
- Các kiểu bản đồ và thư viện vẽ bản đồ: xem `App/Resources/licenses.txt`.
- Phông Roboto trên vòng: SIL Open Font License 1.1, xem `watch/src/common/OFL.txt`.

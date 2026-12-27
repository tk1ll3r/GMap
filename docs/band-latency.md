# Độ trễ từ iPhone tới Xiaomi Smart Band 10

## Đo cái gì

- Tuổi của chữ: từ lúc GPS báo vị trí tới lúc chữ của vị trí đó còn nằm trên vòng, lấy mẫu 20 lần mỗi giây. GPS báo mỗi giây một lần nên dù đường truyền tức thời thì trung vị cũng là 0,5 s và p95 là 0,95 s.
- Mũi tên: từ lúc điện thoại đổi mũi tên tới lúc vòng hiện mũi tên đó. Một mũi tên không bao giờ tới được tính bằng cả khoảng thời gian đáng lẽ phải hiện.
- So sánh bằng p95 và p99. Cùng một trung bình, đuôi dài vẫn là lúc người lái thấy sai.

## Luật gửi (`RideLink`, `BandPipe`)

- Chữ đi theo phần khác nhau, nên không được mất phần nào. Mỗi lúc chỉ có một tin chữ trên đường. Tin sau đợi tin trước được xác nhận; nếu nó còn nằm trong điện thoại mà có vị trí mới thì bị rút lại và thay bằng tin mới, tính từ những gì trang trên vòng thật sự có.
- Mỗi phần khác nhau ghi số của tin nó dựa vào (`b`). Trang trên vòng thấy thiếu thì gửi `WATCH_COMMAND` với `again`, điện thoại gửi lại đủ.
- Vị trí trên bản đồ (`pos`): chỉ tin mới nhất đáng gửi.
- Cảnh báo bỏ sau 3 s, vì rung muộn là rung cho chỗ rẽ đã qua. Thông báo thường, dùng khi trang trên vòng không mở, bỏ sau 5 s. Mọi tin khác (bắt đầu, cài đặt, ảnh nào treo ở đâu, kết thúc) không có hạn.
- Ảnh bản đồ cắt thành mảnh khoảng 1.500 byte, tối đa 2 mảnh trên đường. Chữ phải xếp sau các mảnh này nên không được nhiều hơn. Tối đa 2 ảnh mà vòng chưa báo đã lưu.
- Chờ xác nhận 0,5 s cộng thời gian một đường truyền 3 KB/s cần cho số byte đang bay, rồi mới gửi lại; mỗi lần chờ hụt thì gấp đôi, nhưng không quá 1,5 s. Chỉ coi là đứt khi 4 s không có gì được xác nhận và đã gửi lại ba lần: trước khi có hai giới hạn này, chờ có thể lên 6 s và một gói mất đúng lúc đó làm app tự ngắt vòng.
- Trang trên vòng chỉ xét số thứ tự. Đồng hồ vòng do app khác chỉnh và có thể lệch vài giây, nên giờ gửi `ts` chỉ dùng để đo: tuổi báo về là phần trễ nhiều hơn tin nhanh nhất của chuyến (cách của [Connected but Late](https://arxiv.org/abs/2611.30774)).

## Kết quả

`LinkBench` chạy đúng mã của app (`RideLink`, `BandSession`, `BandPipe`, cả đăng nhập và mã hoá) với một vòng giả và một đường truyền giả: 7 KB/s, trễ 30 ms mỗi chiều, vòng bận 0,1 / 0,6 / 0,9 s cho mỗi ảnh, mất 0 hoặc 2% gói, mỗi 2 s một ảnh mới, ba chuyến 120 s cho mỗi điều kiện.

| | tuổi chữ p50 | p95 | p99 | mũi tên p50 | p95 | lâu nhất |
|---|---|---|---|---|---|---|
| bản 1.3 | 2,17 s | 5,78 s | 8,51 s | 1,62 s | 4,73 s | 7,36 s |
| `8f90e68` | 2,25 s | 6,66 s | 9,79 s | 1,75 s | 7,66 s | 11,67 s |
| luật mới | 0,96 s | 1,67 s | 1,97 s | 0,48 s | 1,55 s | 2,05 s |

Bản 1.3 chỉ gửi chữ khi không còn tin gấp nào trên đường, mà tin vị trí luôn vừa được gửi ngay trước chữ. `8f90e68` còn để vòng bỏ tin quá hạn: ở 3,5 KB/s mọi tin chữ đều tới trễ hơn hạn nên chữ đứng yên cả chuyến.

Trong 10.000 s giả lập có mất gói, có lúc đứng 3 s và vòng nuốt 0,5% số tin đã xác nhận, không mũi tên nào trong 1.005 lần đổi bị mất, lần chậm nhất 5,5 s (`testNoArrowIsLost`, chạy đủ 10.000 s khi có `LINK_BENCH`).

Đây là mô hình. Nó so được các luật gửi với nhau, còn con số thật phải đo trên vòng thật: nhật ký trong app có thời gian đi về của từng tin, `RASTER_RECEIPT` có thời gian vẽ và tuổi tin.

## Chạy lại

```sh
LINK_BENCH=$PWD/link.csv swift test --package-path Core --filter LinkBench
python3 scripts/bench/latency-report.py link.csv
```

`LINK_BENCH_CUTS="1500,6,2,2;3000,3,1,3"` so các cách cắt ảnh: số ký tự mỗi mảnh, số mảnh mỗi ảnh, số mảnh trên đường, số ảnh vòng chưa báo.

## Chưa biết

Thông số công khai của Band 10: Bluetooth 5.4, màn hình AMOLED 212×520 ở 60 Hz, pin 233 mAh. Xiaomi chưa công bố chip, RAM và nhịp kết nối. iOS tự chọn nhịp kết nối; app chỉ thấy cỡ gói (`maximumWriteValueLength`), thời gian xác nhận và `canSendWriteWithoutResponse`.

## Tài liệu gom từ trước, chưa dùng tới

- BLE latency survey và thực nghiệm, DOI `10.1007/978-3-032-47006-5_4`.
- Delay-sensitive BLE transmission, DOI `10.1109/access.2025.3601116`.
- BLE reliability trong wearable, DOI `10.1109/ccnc65079.2026.11366362`.
- Tối ưu lưu trữ và truyền dữ liệu wearable, DOI `10.1007/978-3-031-91481-2_14`.
- Đồng bộ thời gian BLE ở tầng ứng dụng, DOI `10.1007/978-981-95-5021-0_44`.
- Adaptive flow control cho BLE (CrediBLE), DOI `10.1109/access.2026.3705713`.
- OTA test cho thiết bị đeo, DOI `10.1109/isceic63613.2024.10810244`.

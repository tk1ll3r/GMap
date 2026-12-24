# Nghiên cứu độ trễ iOS và Xiaomi Smart Band 10

## Phạm vi đo

Độ trễ chính được tính từ sự kiện vị trí hoặc cảnh báo được tạo trên iPhone đến khi Band chấp nhận bản tin và bắt đầu render hoặc rung. P95 là chỉ số xếp hạng chính, P50 là chỉ số phụ. Mỗi kết quả phải kèm firmware, phiên bản app, RSSI, MTU, commit và điều kiện radio.

## Hiện trạng GNavi

- `BandPipe` trước đây có cửa sổ bốn frame, ACK khoảng 500 ms và tối đa bốn lần lặp.
- Mặt chỉ dẫn trước đây bị giới hạn ở 900 ms.
- Map pieces có thể chiếm toàn bộ slot đang bay.
- FIFO trên iPhone không giữ lại bản vị trí mới nhất.
- Sequence của RideWire chưa được Band page dùng để loại bản tin cũ.

## Thay đổi đã triển khai

- `TransportPolicy` giữ cửa sổ, reserved slots, deadline và chế độ latest-value.
- Hai slot được giữ cho control và position theo mặc định. Renderer chậm vẫn giữ reserve hai, còn feedback renderer nhanh có thể giảm reserve xuống một.
- Packet có deadline, coalesce key, trace ID, queue timestamp và send timestamp.
- Position dùng `coalesceKey = position`, ưu tiên cao và deadline ngắn.
- Map pieces có deadline riêng và dùng các slot còn lại. Envelope của tile có thể bỏ metadata để giữ payload nhỏ, còn control và position giữ metadata để đo freshness.
- RideWire v2 thêm version, session, sequence, source timestamp và expiry timestamp.
- Band page kiểm tra expiry, session và sequence theo từng stream. Map tile có thể đến lệch thứ tự vì Gatherer đã xử lý duplicate theo tile và part.
- `LatencyTrace` xuất NDJSON. Journal của app ghép trace vào file chia sẻ nhật ký.
- Receipt của Band gửi queue sequence, số bản tin stale và tuổi bản tin về iPhone.

## Mã mẫu trong `gnavi-work/build`

Mã mẫu đã decompile có các ý tưởng cần đối chiếu bằng benchmark gồm ACK tuần tự, giới hạn map in-flight, đo queue age, pacing theo byte mỗi mili giây, `partWindow`, capability negotiation và fallback giữa file với message pieces. Binary đã strip không đủ để xác định firmware, connection interval hoặc cùng điều kiện radio. Vì vậy benchmark cùng thiết bị là điều kiện để kết luận.

## Tài liệu tham khảo ban đầu

- BLE latency survey và thực nghiệm, DOI `10.1007/978-3-032-47006-5_4`.
- Delay-sensitive BLE transmission, DOI `10.1109/access.2025.3601116`.
- BLE reliability trong wearable, DOI `10.1109/ccnc65079.2026.11366362`.
- Tối ưu lưu trữ và truyền dữ liệu wearable, DOI `10.1007/978-3-031-91481-2_14`.
- Đồng bộ thời gian BLE ở tầng ứng dụng, DOI `10.1007/978-981-95-5021-0_44`.
- Adaptive flow control cho BLE, DOI `10.1109/access.2026.3705713`.
- OTA test cho thiết bị đeo, DOI `10.1109/isceic63613.2024.10810244`.

Gap còn lại là đánh giá end-to-end trên iOS CoreBluetooth với Xiaomi Vela quick app, kênh dùng chung với Mi Fitness, hàng đợi ảnh và renderer thực tế của Band 10.

## Phần cứng cần xác nhận

Thông số công khai gồm Bluetooth 5.4, màn hình AMOLED 212×520 ở 60 Hz, pin 233 mAh, cảm biến gia tốc, con quay, la bàn, nhịp tim, SpO₂ và ánh sáng môi trường. Xiaomi chưa công bố SoC, RAM, connection interval thực tế hoặc lịch renderer. Các giá trị này được ghi từ GATT discovery, `maximumWriteValueLength`, PacketLogger hoặc HCI log, trace ứng dụng và video quay đồng thời.

## Chạy benchmark

```sh
swift run --package-path Core LatencyBench --runs 30 \
  --duration-ms 30000 --output latency-results.json
python3 scripts/latency-report.py latency-results.json latency-results.csv
node --test watch/test/*.mjs
```

`LatencyBench` là mô hình deterministic để so sánh scheduler và kiểm tra hồi quy trong GitHub Actions. Nó không thay thế phép đo BLE trên Band thật. GitHub-hosted macOS không đảm bảo quyền truy cập Bluetooth vật lý, vì vậy thử nghiệm Band thật cần self-hosted Mac.
`latency-report.py` giữ các dòng thô trong CSV và xếp hạng theo median P95 của các lần lặp, sau đó dùng P50 và stale ratio để phá hoà.

## Tiêu chí chọn cấu hình

Chỉ nhận cấu hình đạt tỷ lệ control và alert hợp lệ ít nhất 99,5%, giữ thứ tự chỉ dẫn, không rung do ảnh cũ và vẫn fallback được về JSON. Trong nhóm hợp lệ, chọn P95 thấp nhất, sau đó P50, stale ratio, retry, reconnect, byte truyền và ảnh hưởng pin.

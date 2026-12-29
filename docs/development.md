# Dựng, test và thử trên vòng ảo

## GitHub Actions

| Workflow | Khi nào chạy | Làm gì |
|---|---|---|
| `ios.yml` | đẩy lên `main`, hoặc bấm tay | biên dịch bằng Xcode, ra IPA chưa ký |
| `tests.yml` | đẩy lên `main`, pull request | test Core và app trên vòng, kiểm chữ ký của `DuongDi.rpk` |
| `band.yml` | `watch/` đổi trên `main` hoặc trong pull request, hoặc bấm tay | mở app trên vòng ảo, lắc thử lúc chờ, lúc HUD bật và lúc xe chạy, đếm số lần trang xin cảm biến |
| `simulator.yml` | bấm tay | chạy một chuyến trong simulator, chụp từng màn hình |
| `latency.yml` | phần nối vòng đổi | đo độ trễ trên đường truyền giả |

```sh
gh workflow run ios.yml --ref <nhánh>
gh workflow run simulator.yml --ref <nhánh> -f only="testTheHud testHomeAndWork"
```

## Trên máy Linux

`scripts/test.sh` chạy toàn bộ test của `Core/` trong Docker. Thêm `--filter BandLinkTests` để chạy một phần.

`scripts/watch.sh` test app trên vòng, đóng gói và chép vào `App/Resources/DuongDi.rpk`. Phần chứng chỉ ký xem [watch/README.md](../watch/README.md).

App iPhone chỉ biên dịch được trên macOS: `xcodegen` tạo `DuongDi.xcodeproj` từ `project.yml`.

## Vòng ảo

`scripts/band-emu.sh` tải vòng ảo của Xiaomi (khoảng 420 MB) và chạy nó trong container `band10`. Tệp nằm ở `~/.cache/duongdi-emu`, chiếm khoảng 2,5 GB. Xoá thư mục đó và container là sạch.

```sh
scripts/band-demo.sh kịch-bản.js ảnh.png "1 3"
scripts/band-demo.sh watch/test/demo-shake.js ảnh.png "2 shake 1"
```

Lệnh này cài app lên vòng ảo, phát lại các tin trong kịch bản và chụp mặt kính sau mỗi khoảng chờ. Vòng ảo không có kênh nói chuyện với điện thoại, nên `watch/test/fake-phone.js` thay cho điện thoại. `MapPreview` trong `Core/` ghi ra kịch bản từ một tuyến thật.

## Script

| Thư mục | Nội dung |
|---|---|
| `scripts/` | cài đặt, test, đóng gói, vòng ảo |
| `scripts/data/` | tạo dữ liệu đường, số nhà, biển báo, camera |
| `scripts/art/` | vẽ biểu tượng, cắt phông chữ |
| `scripts/bench/` | đọc kết quả đo độ trễ và độ mượt |

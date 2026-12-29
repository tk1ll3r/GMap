<div align="center">

<img src="docs/images/logo.png" width="104" alt="">

# GMap

Chỉ đường trên iPhone, xem chỗ rẽ, bản đồ và camera ngay trên Xiaomi Smart Band 10.

[![iOS](https://github.com/tk1ll3r/GMap/actions/workflows/ios.yml/badge.svg?branch=main)](https://github.com/tk1ll3r/GMap/actions/workflows/ios.yml)
[![Tests](https://github.com/tk1ll3r/GMap/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/tk1ll3r/GMap/actions/workflows/tests.yml)
![iOS 16.4+](https://img.shields.io/badge/iOS-16.4%2B-0b4f8a?logo=apple)
![Xiaomi Smart Band 10](https://img.shields.io/badge/Xiaomi-Smart%20Band%2010-1892c8?logo=xiaomi&logoColor=white)
[![MIT](https://img.shields.io/badge/license-MIT-053868)](LICENSE)

<img src="docs/images/hero.webp" width="860" alt="Chọn tuyến và cảnh báo camera trên iPhone, bản đồ và HUD trên vòng">

</div>

## Xem thử

| Đi qua camera rồi rẽ | Lắc cổ tay hai cái để bật HUD |
|:---:|:---:|
| <img src="docs/images/ride.webp" height="480" alt="iPhone báo camera phía trước rồi chỉ rẽ phải"> | <img src="docs/images/shake.webp" height="480" alt="Vòng đang chờ, lắc hai cái thì hiện tốc độ, biển giới hạn và camera"> |

Quay trong iPhone giả lập và vòng Xiaomi ảo. Đoạn sau khi camera hiện ra được tua nhanh gấp đôi.

## Tính năng

- **Trên vòng:** mũi tên, bản đồ trượt theo xe, rung trước chỗ rẽ.
- **Báo camera:** từ 500 m, hình camera nhấp nháy mờ rồi đứng yên trên iPhone và vòng, kèm số mét còn lại. Chạy quá tốc độ thì thẻ trên iPhone chuyển đỏ.
- **HUD không cần nơi đến:** tốc độ, giới hạn, camera và biển cấm phía trước.
- **Lắc cổ tay:** bật HUD, dẫn đường về nhà hoặc đọc lại chỉ dẫn, iPhone cứ để trong túi.
- **Xe máy, ô tô, xe 50 cc:** tối đa năm tuyến, đổi được khi đang chạy.
- **Mất mạng vẫn chạy** nếu đã tải bản đồ và dữ liệu đường.

## Cài đặt

Tệp IPA nằm ở trang [Releases](https://github.com/tk1ll3r/GMap/releases/latest). Tệp này chưa ký, nên phải ký bằng Apple ID của bạn rồi mới cài được. Chưa có bản Android.

Cần máy Ubuntu có [`gh`](https://cli.github.com) đã đăng nhập, cáp USB và một Apple ID miễn phí. Lần đầu xem [docs/install.md](docs/install.md).

```sh
scripts/ipa.sh        # 1. tải bản build mới nhất
scripts/install.sh    # 2. ký và cài lên iPhone đang cắm cáp
```

3. Mở GMap trên iPhone, vào tab **Đồng hồ** và làm theo từng bước để nối vòng.

Bản ký miễn phí dùng được 7 ngày. Chạy lại bước 2 để dùng tiếp, dữ liệu vẫn còn.

## Lắc cổ tay

1. Tab **Đồng hồ**, bật “Lắc cổ tay để điều khiển”. Vòng tự mở trang chờ.
2. Bấm vào thẻ đó để chọn việc cho cú lắc.
3. Lắc hai cái. Vòng rung một lần là đã nhận.

Muốn lắc để về nhà thì đặt Nhà trong Cài đặt trước. Chi tiết: [docs/hud.md](docs/hud.md).

## Mã nguồn

| Thư mục | Nội dung |
|---|---|
| `App/` | App iPhone (SwiftUI), cùng `LiveActivity/` cho màn hình khoá và `ShareExtension/` cho nút Chia sẻ |
| `Core/` | Luật dẫn đường, kết nối với vòng, vẽ bản đồ |
| `watch/` | App trên vòng (Vela quick app) |
| `scripts/` | Cài đặt, đóng gói, tạo dữ liệu |

`scripts/test.sh` chạy test, cần Docker. Đọc thêm: [dựng và thử](docs/development.md), [dữ liệu](docs/data.md), [cách chọn tuyến](docs/routes.md), [kết nối vòng](docs/band-link.md), [độ trễ](docs/band-latency.md), [vẽ bản đồ trên vòng](docs/band-drawing.md), [các bản đã phát hành](CHANGELOG.md).

## Giấy phép

Mã nguồn theo [MIT](LICENSE). Dữ liệu bản đồ © OpenStreetMap contributors, theo [ODbL](https://www.openstreetmap.org/copyright). Phần khác xem [docs/data.md](docs/data.md#giấy-phép-dữ-liệu). GMap là dự án cá nhân, không liên quan tới Google hay Xiaomi.

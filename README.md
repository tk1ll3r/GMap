<div align="center">

<img src="docs/images/logo.png" width="96" alt="">

# GNavi

App chỉ đường cho iPhone, hiện chỗ rẽ, bản đồ và biển báo trên Xiaomi Smart Band 10.

[![iOS](https://github.com/tk1ll3r/GMap/actions/workflows/ios.yml/badge.svg?branch=main)](https://github.com/tk1ll3r/GMap/actions/workflows/ios.yml)
[![Tests](https://github.com/tk1ll3r/GMap/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/tk1ll3r/GMap/actions/workflows/tests.yml)
![iOS 16.4+](https://img.shields.io/badge/iOS-16.4%2B-000?logo=apple)
![Xiaomi Smart Band 10](https://img.shields.io/badge/Xiaomi-Smart%20Band%2010-ff6900?logo=xiaomi&logoColor=white)
[![MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

<img src="docs/images/hero.png" width="840" alt="Chọn tuyến và dẫn đường trên iPhone, HUD và bản đồ trên vòng">

</div>

## Tính năng

- Dẫn đường cho xe máy, ô tô và xe 50 cc, tối đa năm tuyến để chọn, đổi tuyến được khi đang chạy.
- Vòng hiện mũi tên, bản đồ trượt theo xe và rung trước chỗ rẽ.
- HUD không cần nơi đến: tốc độ, biển giới hạn, camera và biển cấm phía trước.
- Lắc cổ tay để bật HUD, dẫn đường về nhà hoặc đọc lại chỉ dẫn, iPhone cứ để trong túi.
- Ẩn tin nhắn và cuộc gọi trên vòng khi đang xem bản đồ.
- Chạy được khi mất mạng nếu đã tải bản đồ và dữ liệu đường.
- Nhận địa điểm chia sẻ từ Google Maps.

## Cài đặt

Cần máy Ubuntu có [`gh`](https://cli.github.com) đã đăng nhập, cáp USB và một Apple ID miễn phí. Lần đầu xem thêm [docs/install.md](docs/install.md).

```sh
scripts/ipa.sh        # 1. tải bản build mới nhất từ GitHub Actions
scripts/install.sh    # 2. ký và cài lên iPhone đang cắm cáp
```

3. Trên iPhone, mở GNavi, vào tab **Đồng hồ** rồi làm theo từng bước để nối vòng và cài app lên vòng.

Bản ký miễn phí dùng được 7 ngày. Chạy lại bước 2 để dùng tiếp, dữ liệu trong app vẫn còn.

## Lắc cổ tay

1. Trên iPhone: tab Đồng hồ, bật “Lắc cổ tay để điều khiển”. GNavi tự mở trang chờ trên vòng.
2. Bấm vào thẻ đó để chọn việc cho cú lắc và lắc thử.
3. Lắc cổ tay hai cái. Vòng rung một lần là đã nhận.

Muốn lắc để về nhà thì đặt Nhà trong Cài đặt, mục Nhà và cơ quan. Chi tiết ở [docs/hud.md](docs/hud.md).

## Mã nguồn

| Thư mục | Nội dung |
|---|---|
| `App/` | App iPhone (SwiftUI). `LiveActivity/` là thẻ trên màn hình khoá, `ShareExtension/` là nút Chia sẻ |
| `Core/` | Luật dẫn đường, giao thức nói chuyện với vòng, phần vẽ bản đồ. Test được trên Linux |
| `watch/` | App trên vòng (Vela quick app) |
| `scripts/` | Cài đặt, đóng gói, tạo dữ liệu |
| `UITests/` | Chuyến đi thử trong simulator |

```sh
scripts/test.sh     # test Core, cần Docker
scripts/watch.sh    # test và đóng gói app trên vòng, cần Docker
```

## Tài liệu

- [Cài lên iPhone](docs/install.md)
- [HUD, lắc cổ tay và ẩn thông báo](docs/hud.md)
- [Dựng, test và thử trên vòng ảo](docs/development.md)
- [Dữ liệu và máy chủ](docs/data.md)
- [Cách chọn tuyến](docs/routes.md)
- Nối với vòng: [giữ kết nối](docs/band-link.md), [độ trễ](docs/band-latency.md), [vẽ bản đồ](docs/band-drawing.md)
- [Các bản đã phát hành](CHANGELOG.md)

## Giấy phép

Mã nguồn theo [MIT](LICENSE). Dữ liệu bản đồ © OpenStreetMap contributors, theo [ODbL](https://www.openstreetmap.org/copyright). Các phần khác xem [docs/data.md](docs/data.md#giấy-phép-dữ-liệu).

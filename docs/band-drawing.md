# Vẽ bản đồ trên vòng

Mọi số ở đây đo trên vòng ảo của Vela (LVGL 9.1.0, vẽ bằng phần mềm, tối đa 30 khung hình mỗi giây). Vòng thật có thể khác. Phim quay bằng `scripts/band-demo.sh`, chấm bằng `scripts/bench/film-score.py`. "Vòng chậm" là vòng ảo phải chia nhân CPU với một tiến trình khác, để mỗi lần vẽ lâu gần bằng những chuyến vẽ chậm nhất từng ghi được trên vòng thật.

## Điều đã đo được

JS và phần vẽ chạy chung một luồng. Mỗi lần trang gọi `this.b = …`, mọi hình có thuộc tính đổi đều phải xếp lại chỗ và vẽ lại. Thời gian đứng sau một lần gọi trên vòng chậm (trung vị, ms):

| | đổi cả danh sách ảnh | ô giữ nguyên thì giữ nguyên đối tượng | chỉ ghi thuộc tính đổi |
|---|---|---|---|
| không có gì đổi | 320–442 | 86–107 | 115 |
| đổi một ảnh ngoài mặt kính | 333–446 | 112–364 | 114 |
| đổi một ảnh trên mặt kính | 372–448 | 226–278 | 131 |
| đổi ba ảnh trên mặt kính | 363–468 | 155–416 | 261 |
| xoay 10° | 347 | 336 | 189 |

Ảnh có `rotate(0deg)` vẽ nhanh hơn ảnh xoay góc khác 2–4 lần.

## Cách làm hiện nay

- Đoạn đường thẳng từ 250 m có bộ ảnh vẽ sẵn theo hướng đường (`MapFrame.up`), nên vòng không phải xoay. Trên sáu tuyến 4 km ở TP.HCM, 68–95% thời gian là như vậy.
- Các điểm nhìn trước nằm cố định trên tuyến. Khi chúng xê dịch theo xe, tên đường trên ảnh phía trước đổi chiều qua lại và ảnh bị treo lại gần như mỗi giây.
- `Wall` (`watch/src/common/map.js`) nhận cả bộ ảnh mới nhưng mỗi lần dịch hình chỉ thay một ảnh đang hiện. Ảnh ngoài mặt kính được cất đi để lúc rẽ khỏi phải xoay theo.
- `Pace` chọn nhịp dịch hình theo sức vẽ của vòng ở từng lần dịch.
- `MapFeed` ngừng gửi ảnh chưa cần khi bản đồ đang xoay, và gửi thưa hơn khi vòng báo vẽ chậm.

## Trước và sau

Vòng chậm, mỗi chuyến quay cả ba bản trong cùng một lượt. "Bản 1.3" là điện thoại và trang vòng của bản đã phát hành.

| cả chuyến: số lần hình đổi mỗi giây / lần đứng lâu nhất (ms) | bản 1.3 | điện thoại mới, trang cũ | cả hai mới |
|---|---|---|---|
| tuyến mẫu ở Quận 3 | 3,2 / 1.090 | 6,1 / 753 | 7,9 / 465 |
| chợ Bến Thành đi sân bay | 2,2 / 1.073 | 9,6 / 691 | 9,4 / 417 |
| Đầm Sen đi Thảo Điền, nhiều khúc rẽ | 2,1 / 1.138 | 5,1 / 1.121 | 6,4 / 480 |

| riêng lúc rẽ: thời gian giữa hai lần đổi, trung vị / lâu nhất (ms) | bản 1.3 | điện thoại mới, trang cũ | cả hai mới |
|---|---|---|---|
| tuyến mẫu ở Quận 3 | 704 / 977 | 224 / 753 | 225 / 465 |
| chợ Bến Thành đi sân bay | 947 / 1.073 | 96 / 691 | 216 / 417 |
| Đầm Sen đi Thảo Điền | 1.017 / 1.122 | 817 / 1.121 | 256 / 448 |

Ở tốc độ đầy đủ thì bản 1.3 vốn đã khá đều. Quay chuyến Đầm Sen đi Thảo Điền hai lượt: 10,5–10,9 rồi 11,5 lần đổi mỗi giây, lần đứng lâu nhất 241–273 còn 176–192 ms. Riêng lúc rẽ, thời gian giữa hai lần đổi từ 80–96 còn 64–79 ms, lần lâu nhất 208–224 còn 144–161 ms.

Lượng ảnh phải gửi cho sáu tuyến: 785 ảnh, 2.818 KB còn 471 ảnh, 1.513 KB.

Mức đặt ra cho lần đứng lâu nhất là 250 ms: đạt ở tốc độ đầy đủ, chưa đạt trên vòng chậm. Ở đó riêng một lần vẽ ảnh xoay đã mất 220–260 ms.

## Khi có tuyến mới

Vela không có thành phần nào vẽ được đường tự do, nên đường đi phải nằm sẵn trong ảnh. Tuyến đổi thì mọi ảnh có đường cũ hoặc đường mới đều phải gửi lại. Máy chủ trả lời sau 0,7 s (trung vị của 20 lần tìm lại đường trong nhật ký); phần lâu là gửi ảnh.

- Ô nào trên mặt kính chưa có ảnh, hoặc đang có ảnh của tuyến khác, thì nhận một ảnh phác trước: 128 px thay vì 256, không có tên đường. Ảnh phác nặng trung bình 640 byte, ảnh đủ nặng 2.900. Ô có đường đi được gửi trước.
- Bốn ký tự đầu của tên ảnh cho biết đường đi chạy thế nào trên ô đó, `0000` là không có. Nhờ vậy `MapFeed` phân biệt được ảnh sai đường với ảnh chỉ khác tên phố.
- Bản đồ mới lên kính ngay khi đủ các ô có đường đi. Bình thường nó đợi đủ mọi ô, vì bản đồ cũ khi ấy vẫn đúng. Ảnh có đường cũ không được treo lên lại.
- Hai tuyến chung một đoạn thẳng thì dùng chung khung ảnh của đoạn đó (`MapRoute(_:isTurned:after:)`), nên ảnh đã gửi vẫn dùng được.
- Ảnh của tuyến cũ mà vòng chưa báo đã lưu thì không còn chiếm chỗ của ảnh mới.

Đo bằng `BandManager` và `BandMapper` thật với một trang giả, trên 48 lần đổi tuyến ở TP.HCM: 24 lần rẽ khỏi tuyến, 24 lần bấm “Đổi tuyến”. Số giây tính từ lúc có tuyến mới tới lúc mọi đoạn đường trên mặt kính đều đúng, kể cả bằng ảnh phác (trung vị / 9 trong 10 lần / lâu nhất):

| đường truyền, thời gian lưu một ảnh | rẽ khỏi tuyến: trước | sau | bấm “Đổi tuyến”: trước | sau |
|---|---|---|---|---|
| 7 KB/s, 0,1 s | 4,0 / 7,5 / 11,4 | 1,1 / 1,8 / 2,0 | 0,1 / 3,2 / 6,8 | 0,1 / 1,1 / 1,4 |
| 3,5 KB/s, 0,1 s | 7,2 / 12,9 / 22,9 | 2,5 / 3,7 / 3,9 | 1,8 / 11,1 / 24,9 | 0,1 / 2,5 / 2,5 |
| 7 KB/s, 0,6 s | 5,6 / 8,1 / 17,9 | 3,0 / 4,0 / 5,9 | 0,1 / 4,2 / 7,3 | 0,1 / 2,7 / 3,8 |
| 14 KB/s, 0,1 s | 2,4 / 4,2 / 5,9 | 0,8 / 1,1 / 1,4 | 0,1 / 2,0 / 3,9 | 0,1 / 0,8 / 1,1 |

Bấm “Đổi tuyến” thì chỗ tách thường còn ngoài mặt kính nên hơn nửa số lần không phải đợi.

Cái giá là ảnh nét về đủ muộn hơn. Rẽ khỏi tuyến ở 7 KB/s: 5,8 s thay vì 4,0 s (trung vị). Một chuyến 3 km bình thường gửi thêm khoảng 10 ảnh, 3% số byte. `LinkBench.testANewRouteIsSeenSoon` đo lại một trường hợp như vậy mỗi lần chạy test, và đủ các điều kiện khi có `LINK_BENCH`.

## Bộ nhớ ảnh

Firmware giữ ảnh đã bung trong một vùng 5 MB. `config.imageCache` trong `manifest.json` đổi được vùng này (byte, dưới 10 MB). App không đặt nó: chưa biết vòng thật chịu được giá trị nào. Chuyến Đầm Sen – Thảo Điền, lúc rẽ, thời gian giữa hai lần đổi (trung vị) và lần đứng lâu nhất (ms):

| | trang mới, tốc độ đầy đủ | trang mới, vòng chậm | trang 1.3, vòng chậm |
|---|---|---|---|
| 5 MB | 95 / 177 | 272 / 464 | 1.001 / 1.106 |
| 2 MB | 65 / 208 | 256 / 577 | chưa đo |
| 1 MB | 80 / 161 | 410–463 / 608–963 | 576 / 1.220 |

Trang 1.3 đứng hình cả giây ngay với 5 MB, nên bộ nhớ ảnh không phải lý do chính của những lần đứng đó. Số ảnh đang treo (tối đa 21) vẫn vừa với 2 MB.

# Chọn tuyến

## Ba kiểu đường

GNavi hỏi Valhalla ba lần cho mỗi chuyến, mỗi kiểu đường một bộ tham số (`Route.weights`).

| | Cân bằng | Đường lớn | Đường nhỏ |
|---|---|---|---|
| Xe máy | `use_distance` 0,6, `use_highways` 0,4, `speed_penalty_factor` 0,2 | 0, 1, 0 | 1, 0,4, 0,2, `service_factor` 2 |
| Xe 50 cc | `use_distance` 0,6, `speed_penalty_factor` 0,01 | 0, 0, `use_primary` 1 | 0,8, 0,01, `use_primary` 0,1 |
| Ô tô | mặc định của Valhalla | `use_highways` 1 | `use_highways` 0,4, `use_distance` 0,9 |

Xe máy dùng cách tính `motorcycle`, trần 70 km/h, cho cả ba kiểu nên thời gian so được với nhau. Cách tính `motor_scooter` đi vào cả đường cấm mô tô, ví dụ Điện Biên Phủ và cầu Sài Gòn 2, nên chỉ dùng cho xe 50 cc và khi không còn đường nào khác. Lúc đó thẻ tuyến ghi “Có thể có đoạn cấm xe máy”.

`use_highways` 0 cho Đường nhỏ đi vòng quá xa: đường nhỏ không phải lúc nào cũng nối với nhau. Ở `use_distance` 1 Valhalla bỏ qua mọi khoản phạt tính bằng giây, chỉ hệ số nhân còn tác dụng. `service_factor` 2 giữ tuyến khỏi đi vào từng con hẻm.

So với Cân bằng, xe máy:

| | thời gian, trong phố | tỷ lệ đường lớn, trong phố | khác hẳn Cân bằng và chậm hơn không quá 1,4 lần |
|---|---|---|---|
| Cân bằng | 1 | 72–74 % | |
| Đường lớn | 0,98 | 82 % | 37 % số chuyến |
| Đường nhỏ | 1,10 (trung vị 1,06) | 54 % | 52 % số chuyến |

Đường lớn là `motorway`, `trunk` và `primary` trong OpenStreetMap. Ngoài thành phố thường chỉ có một con đường đáng đi nên ba kiểu gần nhau hơn: Đường nhỏ mất 1,09 lần thời gian, 55 % là đường lớn.

## Hỏi gì, lúc nào

`RouteChoices.next` cho câu hỏi kế tiếp, `Services.routes` hỏi:

1. Kiểu người đi đã chọn. Có câu trả lời là hiện ngay.
2. Hai kiểu còn lại.
3. Một lần cho đi phà, nếu người đi tránh phà mà đường bộ ngắn nhất vẫn dài hơn 1,5 lần đường chim bay. Trên 500 chuyến ở miền Nam, cách này hỏi thêm 66 lần và bắt được 18 trong 21 chuyến mà phà nhanh hơn hẳn. 8 chuyến không có đường bộ; khi đó Valhalla tự dùng phà.
4. Tuyến xe máy nào cũng dính cao tốc cấm xe máy thì hỏi lại và loại những điểm trên đoạn cao tốc đó (`exclude_locations`, tối đa 50 điểm). Trong 300 chuyến xa có 7 chuyến như vậy, hỏi thêm một lần là đủ, nhiều nhất 14 điểm.

Máy chủ công cộng cho [một lần hỏi mỗi giây](https://www.fossgis.de/arbeitsgruppen/osm-server/nutzungsbedingungen/). `Pace` giữ các lần hỏi cách nhau 1,1 s và cho lần tìm lại đường khi đang chạy đi trước. Có tệp dữ liệu đường trên iPhone thì những câu sau câu đầu được tính ngay trên máy.

Valhalla chỉ cho tuyến thay thế khi chuyến đi có đúng hai điểm. Chuyến có điểm dừng thì mỗi kiểu cho một tuyến.

## Bỏ gì, xếp thế nào

- Trùng hơn 80 % với một tuyến đã có thì bỏ. Giới hạn này lấy từ [Abraham và cộng sự, 2010](https://microsoft.com/en-us/research/wp-content/uploads/2010/01/alternativeSea2010.pdf). `Footprint` đo phần trùng trên lưới ô vuông 15–100 m, tuỳ độ dài chuyến.
- Lâu hơn 1,4 lần tuyến nhanh nhất thì bỏ, như [Li và cộng sự, 2020](https://arxiv.org/abs/2006.08475). Đường bộ thay cho phà không bị so với phà.
- Tối đa 5 tuyến. Kiểu đang chọn đứng đầu, các tuyến khác xếp theo thời gian.
- Người đi tránh phà thì tuyến có phà đứng cuối, và chỉ có mặt khi nhanh hơn mọi đường bộ. Hai chuyến phà lâu gần bằng nhau thì lấy phà gần hơn: 1 km tính như 1 phút.

Trên 780 lần tìm, mỗi chuyến trong phố còn 3,8–3,9 tuyến khác nhau, chuyến xa 4,4–4,5. Bản 1.4 có 2,5–2,8 tuyến, tính cả những tuyến gần như trùng.

## Đổi tuyến khi đang đi

Nút “Đổi tuyến” mở tối đa ba tuyến khác, tính từ chỗ cách xe 12 giây chạy, ít nhất 150 m, để người đi còn kịp chọn (`RouteChoices(_:_:instead:from:)`). Câu đầu tiên tránh đoạn đường từ 250 m tới 2.250 m phía trước, vì người muốn đổi tuyến thường muốn tránh đúng đoạn đó. Ba câu sau là ba kiểu đường.

Chọn xong, `Route.branch` nối phần đang đi với tuyến mới, nên lệnh rẽ trước chỗ tách vẫn giữ nguyên. Đi lệch khỏi tuyến đã chọn thì app tìm lại theo đúng kiểu đường và cách tránh phà của tuyến đó.

## Vài chuyến

Xe máy, tránh phà. Phần trăm là tỷ lệ đường lớn.

| | Cân bằng | Đường lớn | Đường nhỏ | số tuyến |
|---|---|---|---|---|
| Bến Thành đi Tân Sơn Nhất | 7,7 km, 22 phút, 77 % | 8,5 km, 24 phút, 96 % | 7,2 km, 21 phút, 42 % | 5 |
| Đầm Sen đi Thảo Điền | 14,2 km, 40 phút, 72 % | 14,3 km, 40 phút, 74 % | 14,1 km, 40 phút, 70 % | 4 |
| Thủ Đức đi Quận 7 | 19,7 km, 52 phút, 52 % | 20,4 km, 51 phút, 92 % | 18,7 km, 55 phút, 29 % | 5 |
| Cát Lái đi Nhơn Trạch | 57,1 km, 119 phút, 48 % | 56,1 km, 108 phút, 72 % | 56,8 km, 117 phút, 41 % | 5, cuối cùng là phà Cát Lái 20,6 km, 54 phút |
| Quận 7 đi Vũng Tàu | 116 km, 222 phút, 73 % | 117 km, 221 phút, 73 % | 114 km, 217 phút, 80 % | 3, cuối cùng là phà 72,1 km, 186 phút |
| Nhà Bè đi Cần Giờ | 53,5 km, 121 phút | như Cân bằng | như Cân bằng | 1, chỉ có phà |

Thời gian chưa tính kẹt xe. Mỗi chuyến phà được cộng 10 phút chờ (`ferry_cost` 600). Riêng dòng phà Cát Lái là số của máy chủ công cộng ngày 26/12, qua sông mất 5 phút. Dữ liệu ngày 22/12 trên máy tính đoạn đó mất 34 phút, tức 1 km/h, nên cả chuyến thành 83 phút.

## Đo lại

Mọi số ở trên tính bằng Valhalla 3.9.3 chạy trên máy (`pip install pyvalhalla`) với dữ liệu OpenStreetMap ngày 22/12/2026 từ `scripts/data/build_roads.sh`, nên không tốn lần hỏi nào của máy chủ công cộng. Các chuyến nối những cây xăng chọn ngẫu nhiên ở năm thành phố và cả miền Nam.

`ChoiceTests` trong `Core/Tests/NavCoreTests` chạy trên câu trả lời ghi sẵn của năm chuyến (`Fixtures/choices.json`).

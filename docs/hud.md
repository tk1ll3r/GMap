# HUD, lắc vòng và ẩn thông báo

## HUD

Công tắc nằm trong tab Đồng hồ. Khi bật, vòng hiện giờ, tốc độ, biển giới hạn, tên đường và ba biển báo hoặc camera gần nhất phía trước, không cần chọn nơi đến. Trong cùng thẻ đó chọn được loại xe, tay đeo, loại biển muốn báo và có đọc thành tiếng hay không. Trang Giao diện HUD chỉnh cỡ, màu và những phần hiện trên mặt vòng.

HUD nghỉ sau 5 phút đứng yên và tự bật lại khi xe chạy. Đứng yên hai giờ thì HUD ngủ, mở app là chạy tiếp. Lúc HUD bật, app dùng GPS cả khi tắt màn hình.

Đoạn đường phía trước đoán từ ô bản đồ: app đi thẳng theo con đường đang chạy, tối đa 1,2 km. Rẽ sang đường khác thì đoán lại.

## Lắc vòng để bật HUD

Bật công tắc trong thẻ HUD, mở GNavi trên vòng rồi lắc cổ tay hai cái. iPhone có thể khoá màn hình và nằm trong túi.

- Vòng chỉ đọc cảm biến khi app GNavi đang mở trên vòng và đang chờ. Vela không cho quick app chạy nền dùng cảm biến.
- Ba cú giật mạnh hơn trọng lực 0,8 g trong 1,2 giây được tính là lắc. Ngưỡng nằm ở `watch/src/common/shake.js`.
- iPhone giữ kết nối với vòng và định vị ở mức tiết kiệm tới 2 giờ sau lần dùng cuối, rồi thả ra. iOS không cho app mở GPS từ lúc chạy nền, nên app phải giữ sẵn. Hết 2 giờ, hoặc khi đã vuốt đóng GNavi, thì mở lại app trên iPhone một lần.
- Đang dẫn đường thì lắc không có tác dụng.

Lắc mà HUD không bật: mở nhật ký trong Cài đặt và tìm dòng “Tay lắc mạnh nhất … g”. Không có dòng này hoặc số nhỏ hơn 0,8 nghĩa là lắc chưa đủ mạnh.

## Ẩn thông báo khi xem bản đồ

Công tắc nằm trong tab Đồng hồ, mặc định tắt. Khi bật, GNavi chuyển vòng sang Không làm phiền trong lúc app đang hiện trên vòng, cả khi dẫn đường lẫn khi bật HUD, rồi trả về cài đặt cũ khi bạn rời app hoặc kết thúc chuyến.

- Theo [Xiaomi](https://www.mi.com/uk/support/faq/details/KA-230091/) (tài liệu của Smart Band 9), vòng ở chế độ này vẫn nhận tin nhắn và cuộc gọi nhưng không rung và không sáng màn hình. Báo thức, đếm ngược và cảnh báo sức khoẻ vẫn chạy.
- iPhone vẫn đổ chuông và hiện thông báo như thường.
- Vòng đang Không làm phiền sẵn thì GNavi để nguyên. Tự tắt trên vòng giữa chuyến thì GNavi không bật lại.
- Mất kết nối hoặc iPhone hết pin giữa chuyến thì vòng còn ở Không làm phiền. GNavi trả lại khi được mở lần sau, hoặc bạn tự tắt trên vòng.

Lệnh gửi cho vòng nằm ở `Core/Sources/BandLink/BandQuiet.swift`: hỏi bằng `{2, 22}`, đặt bằng `{2, 23}`, đặt xong thì hỏi lại để chắc vòng đã nhận.

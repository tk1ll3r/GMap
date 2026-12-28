# HUD, lắc cổ tay và ẩn thông báo

## HUD

Công tắc nằm trong tab Đồng hồ. Khi bật, vòng hiện giờ, tốc độ, biển giới hạn, tên đường và ba biển báo hoặc camera gần nhất phía trước, không cần chọn nơi đến. Trong cùng thẻ đó chọn được loại xe, tay đeo, loại biển muốn báo và có đọc thành tiếng hay không. Trang Giao diện HUD chỉnh cỡ, màu và những phần hiện trên mặt vòng.

HUD nghỉ sau 5 phút đứng yên và tự bật lại khi xe chạy. Đứng yên hai giờ thì HUD ngủ, mở app là chạy tiếp. Lúc HUD bật, app dùng GPS cả khi tắt màn hình.

Đoạn đường phía trước đoán từ ô bản đồ: app đi thẳng theo con đường đang chạy, tối đa 1,2 km. Rẽ sang đường khác thì đoán lại.

## Lắc cổ tay

Bật “Lắc cổ tay để điều khiển” trong tab Đồng hồ, bấm vào thẻ để chọn việc. Cùng một cú lắc hai cái làm việc khác nhau tuỳ lúc:

| Lúc lắc | Chọn được | Mặc định |
|---|---|---|
| Vòng đang chờ | bật HUD, mở bản đồ không cần tuyến, dẫn đường về nhà, dẫn đường tới cơ quan, không làm gì | bật HUD |
| HUD đang bật | tắt HUD, đọc tên đường và biển phía trước, bật tắt giọng đọc, dẫn đường về nhà hoặc tới cơ quan | không làm gì |
| Đang đi | đọc lại chỉ dẫn, bật tắt giọng đọc, đổi bản đồ và chữ | không làm gì |

Khi vòng đang chờ:

- Vòng chỉ cho app đang mở đọc cảm biến, nên iPhone tự mở sẵn GNavi trên vòng. Trang chờ hiện giờ, ngày và việc mà cú lắc sẽ làm.
- Vuốt để thoát thì mặt đồng hồ trở lại. GNavi tự hiện lại khi xe chạy, sau 20 giây ở lần đầu rồi thưa dần tới 10 phút một lần, hoặc khi bạn mở app trên iPhone.
- Trang bị khuất sau app khác hay sau màn hình tắt vẫn nghe tiếp tối đa 20 phút, nếu vòng cho phép. Lắc lúc đó thì iPhone mở lại trang rồi mới làm việc đã chọn.
- iPhone giữ kết nối với vòng và định vị ở mức tiết kiệm tới 30 phút sau lần dùng cuối hoặc sau khi xe dừng, rồi thả ra. iOS không cho app mở GPS từ lúc chạy nền, nên app phải giữ sẵn. Hết 30 phút, hoặc khi đã vuốt đóng GNavi, thì mở lại app trên iPhone một lần.
- Chọn “Không làm gì” thì iPhone không mở sẵn trang chờ và không giữ vòng.

Khi HUD đang bật hoặc đang đi, vòng chỉ nghe lúc xe xuống dưới 5 km/h và thôi nghe khi xe vượt 10 km/h, vì đường xóc cũng làm rung tay.

Mỗi lần mở, trang trên vòng chỉ xin cảm biến một lần. Bản 11 trả cảm biến rồi xin lại ngay khi HUD hiện lên, và Band 10 thật khởi động lại sau cả hai lần lắc trong nhật ký ngày 28/12/2026. Vòng ảo không bị vì cảm biến của nó là giả. Từ bản 12:

- Có chọn việc cho lúc HUD bật hoặc lúc đang đi thì trang giữ cảm biến suốt chuyến và bỏ qua cú lắc khi xe chạy. Không chọn thì trả ngay khi HUD hoặc chỉ đường hiện lên.
- Đã trả mà lại cần nghe, ví dụ đổi việc giữa lúc HUD đang bật, thì iPhone đóng trang và mở trang mới, mất khoảng 3 giây.

Dẫn đường về nhà hoặc tới cơ quan cần đặt nơi đó trước, trong Cài đặt, mục Nhà và cơ quan. Lắc xong, iPhone tìm tuyến ngay từ vị trí đang có nếu sai số không quá 30 m, theo kiểu đường đã chọn. Vị trí thô hơn thì chờ thêm: tới 80 m sau 3 giây, 100 m sau 6 giây, 150 m sau 10 giây. Trong lúc tìm mà GPS cho thấy bạn đứng ở chỗ khác thì iPhone tìm lại một lần từ chỗ đó. Vòng báo khi chưa đặt nơi, mất mạng hoặc không có GPS.

### Lực lắc

Ba cú giật trong 1,2 giây được tính là lắc. Mỗi cú phải mạnh hơn trọng lực 0,6 g ở mức Nhẹ, 0,8 g ở mức Vừa và 1,3 g ở mức Mạnh. Các số này đặt theo vòng ảo và tính toán, chưa đo trên nhiều cổ tay; hai lần lắc đầu tiên có số đo là 1,7 g và 2,2 g. Phần Lắc thử trong trang cài đặt cho biết cú mạnh nhất vòng đo được.

Lắc mà không có gì xảy ra thì mở nhật ký trong Cài đặt:

- “Tay lắc mạnh nhất … g”: không có dòng này hoặc số nhỏ hơn mức đã chọn nghĩa là lắc chưa đủ mạnh.
- “App trên vòng bị khuất … s, trong đó nghe được cú lắc … s”: cho biết vòng có để app nghe tiếp khi màn hình tắt không. Tài liệu của Xiaomi không nói rõ, và vòng ảo không thử được.

### Những việc đã xét và bỏ

- Bỏ qua cú lắc ngay sau khi màn hình vòng tắt, để hạ tay không bị tính là lắc: trong nhật ký ngày 28/12/2026, 6 trên 27 cú lắc được nhận 0,2 đến 0,7 giây sau khi trang bị khuất, vì chính động tác lắc làm vòng tắt màn hình. Cùng thời gian đó trang bị khuất 48 lần, 42 lần không sinh ra cú lắc nào.
- Dừng chuyến: lắc nhầm một lần là mất chỉ dẫn giữa đường. Trên vòng chạm vào màn hình rồi bấm Dừng.
- Lưu camera: phải chọn loại và tốc độ, lắc nhầm thì để lại camera sai trong danh sách.
- Gọi điện, nhắn tin: iOS bắt phải chạm trên iPhone mới gửi được.
- Tìm iPhone, chỉnh nhạc: vòng có sẵn.
- Gán hai việc cho hai kiểu lắc: phải chờ xem người dùng còn lắc nữa không, nên việc nào cũng chậm đi. Cần số đo từ tay thật trước đã.

### Các cách khác đã xem

- Band gửi được gia tốc thô qua Bluetooth (`{8, 53}`), không cần app nào mở. Nhưng phải mở một bài tập trên vòng, vòng tự cộng calo cho bài tập đó, và dữ liệu về liên tục khoảng 100 mẫu mỗi giây.
- Xiaomi chỉ liệt kê âm thanh, tải tệp và định vị là việc được [chạy nền](https://iot.mi.com/vela/quickapp/zh/guide/framework/other/background-running.html), không có cảm biến.

## Tự dừng chuyến bỏ quên

Chuyến đi giữ GPS chính xác cả khi tắt màn hình, nên quên bấm dừng là hao pin cả đêm. GNavi tự dừng khi xe đứng yên 1 giờ. Chuyến do cú lắc mở ra mà xe chưa chạy lần nào thì dừng sau 10 phút. Chuyến có tuyến đã chạy dở thì lần mở app sau có câu hỏi đi tiếp.

## Ẩn thông báo khi xem bản đồ

Công tắc chỉ hiện trong tab Đồng hồ sau khi vòng đã trả lời GNavi về chế độ Không làm phiền. Smart Band 10 với phần mềm 3.2.8 không trả lời lần nào trong nhật ký ngày 28/12/2026, nên trên vòng này không có công tắc. Muốn yên thì bật Không làm phiền ngay trên vòng trước khi đi.

GNavi không đặt chế độ này khi chưa biết cài đặt đang có, vì sau chuyến sẽ không trả lại đúng được, ví dụ lịch Không làm phiền ban đêm. Mỗi lần mở tab Đồng hồ, app hỏi lại vòng một lần, phòng khi bản phần mềm sau có trả lời.

Trên vòng có trả lời, công tắc mặc định tắt. Khi bật, GNavi chuyển vòng sang Không làm phiền trong lúc app đang hiện trên vòng, cả khi dẫn đường lẫn khi bật HUD, rồi trả về cài đặt cũ khi bạn rời app hoặc kết thúc chuyến.

- Theo [Xiaomi](https://www.mi.com/uk/support/faq/details/KA-230091/) (tài liệu của Smart Band 9), vòng ở chế độ này vẫn nhận tin nhắn và cuộc gọi nhưng không rung và không sáng màn hình. Báo thức, đếm ngược và cảnh báo sức khoẻ vẫn chạy.
- iPhone vẫn đổ chuông và hiện thông báo như thường.
- Vòng đang Không làm phiền sẵn thì GNavi để nguyên. Tự tắt trên vòng giữa chuyến thì GNavi không bật lại.
- Mất kết nối hoặc iPhone hết pin giữa chuyến thì vòng còn ở Không làm phiền. GNavi trả lại khi được mở lần sau, hoặc bạn tự tắt trên vòng.

Lệnh gửi cho vòng nằm ở `Core/Sources/BandLink/BandQuiet.swift`: hỏi bằng `{2, 22}`, đặt bằng `{2, 23}`, đặt xong thì hỏi lại để chắc vòng đã nhận.

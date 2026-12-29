# HUD, lắc cổ tay và ẩn thông báo

## HUD

Công tắc nằm trong tab Đồng hồ. Khi bật, vòng hiện giờ, tốc độ, biển giới hạn, tên đường và ba biển báo hoặc camera gần nhất phía trước, không cần chọn nơi đến. Trong cùng thẻ đó chọn được loại xe, tay đeo, loại biển muốn báo và có đọc thành tiếng hay không. Trang Giao diện HUD chỉnh cỡ, màu và những phần hiện trên mặt vòng.

HUD nghỉ sau 5 phút đứng yên và tự bật lại khi xe chạy. Đứng yên hai giờ thì HUD ngủ, mở app là chạy tiếp. Lúc HUD bật, app dùng GPS cả khi tắt màn hình.

Đoạn đường phía trước đoán từ ô bản đồ: app đi thẳng theo con đường đang chạy, tối đa 1,2 km. Rẽ sang đường khác thì đoán lại.

## Camera phía trước

| Lúc nào | iPhone | Vòng |
|---|---|---|
| Đang đi theo tuyến | thẻ camera từ 500 m, dòng camera trên màn hình khoá | hình camera, số mét ngay dưới, nhấp nháy mờ ba nhịp và rung hai nhịp ngắn |
| Chạy không có tuyến | thẻ camera từ 500 m, màn hình khoá hiện camera ở dòng lớn | như trên |
| HUD | như trên | camera nằm trong ba dòng phía trước, thêm thẻ báo và hai nhịp rung |
| Chỉ mở app | thẻ camera từ 500 m | thông báo, hoặc thẻ trên trang chờ lắc |

Khoảng cách báo trên vòng chọn được trong trang Giao diện.

Chạy nhanh hơn giới hạn thì thẻ trên iPhone chuyển đỏ. Khi còn 200 m mà vẫn quá tốc độ, vòng rung ba nhịp và hiện “Giảm tốc”. Giọng nói nhắc thêm một lần khi còn khoảng 8 giây. Mức so sánh là giới hạn ghi ở camera, không có thì lấy giới hạn của đường.

Không đi, không bật HUD và cũng không mở app thì không có cảnh báo.

## Lắc cổ tay

Bật “Lắc cổ tay để điều khiển” trong tab Đồng hồ, bấm vào thẻ để chọn việc. Cùng một cú lắc hai cái làm việc khác nhau tuỳ lúc:

| Lúc lắc | Chọn được | Mặc định |
|---|---|---|
| Vòng đang chờ | bật HUD, mở bản đồ không cần tuyến, dẫn đường về nhà, dẫn đường tới cơ quan, không làm gì | bật HUD |
| HUD đang bật | tắt HUD, đọc tên đường và biển phía trước, bật tắt giọng đọc, dẫn đường về nhà hoặc tới cơ quan | không làm gì |
| Đang đi | đọc lại chỉ dẫn, bật tắt giọng đọc, đổi bản đồ và chữ | không làm gì |

Khi vòng đang chờ:

- Vòng chỉ cho app đang mở đọc cảm biến, nên iPhone tự mở sẵn GMap trên vòng. Trang chờ hiện giờ, ngày và việc mà cú lắc sẽ làm.
- Vuốt để thoát thì mặt đồng hồ trở lại. GMap tự hiện lại khi xe chạy, sau 20 giây ở lần đầu rồi thưa dần tới 10 phút một lần, hoặc khi bạn mở app trên iPhone.
- Trang bị khuất sau app khác hay sau màn hình tắt vẫn nghe tiếp tối đa 20 phút, nếu vòng cho phép. Lắc lúc đó thì iPhone mở lại trang rồi mới làm việc đã chọn.
- iPhone cần quyền vị trí Luôn luôn. Có quyền này thì trong lúc chờ, định vị chạy ở mức thô nhất (3 km, không dùng GPS), iPhone được ngủ và Bluetooth đánh thức nó khi vòng lắc. Dấu vị trí trên màn hình chỉ hiện khi GPS chạy thật. Chờ được 12 giờ sau lần dùng cuối.
- Chỉ có quyền Khi dùng app thì iOS hiện dấu vị trí suốt lúc chờ, và iPhone phải thức, nên GMap chỉ chờ 30 phút.
- iOS không cho app bắt đầu định vị từ lúc chạy nền, nên app giữ sẵn định vị thô rồi nâng lên khi có cú lắc. Nếu GPS không lên trong 40 giây thì từ lần sau iPhone thức để chờ, định vị ở mức 100 m. Nhật ký có dòng “GPS không lên khi iPhone đang ngủ”.
- Hết giờ chờ, hoặc khi đã vuốt đóng GMap, thì mở lại app trên iPhone một lần. iOS không mở lại app đã bị vuốt đóng.
- Mi Fitness dùng chung kết nối với vòng. Khi nó đăng nhập thì GMap không đọc được tin của vòng. GMap đăng nhập lại sau 3 giây, và lâu dần tới 5 phút nếu nó vào liên tục. Từ bản 13, vòng gửi lại cú lắc mỗi 2 giây, tối đa 7 lần, tới khi iPhone nhận được.
- Chọn “Không làm gì” thì iPhone không mở sẵn trang chờ và không giữ vòng.

Khi HUD đang bật hoặc đang đi, vòng chỉ nghe lúc xe xuống dưới 5 km/h và thôi nghe khi xe vượt 10 km/h, vì đường xóc cũng làm rung tay.

Mỗi lần mở, trang trên vòng chỉ xin cảm biến một lần. Bản 11 trả cảm biến rồi xin lại ngay khi HUD hiện lên, và Band 10 thật khởi động lại sau cả hai lần lắc trong nhật ký ngày 28/12/2026. Vòng ảo không bị vì cảm biến của nó là giả. Từ bản 12:

- Có chọn việc cho lúc HUD bật hoặc lúc đang đi thì trang giữ cảm biến suốt chuyến và bỏ qua cú lắc khi xe chạy. Không chọn thì trả ngay khi HUD hoặc chỉ đường hiện lên.
- Đã trả mà lại cần nghe, ví dụ đổi việc giữa lúc HUD đang bật, thì iPhone đóng trang và mở trang mới, mất khoảng 3 giây.

Dẫn đường về nhà hoặc tới cơ quan cần đặt nơi đó trước, trong Cài đặt, mục Nhà và cơ quan. Lắc xong, vòng mở bản đồ ngay với dòng “Đang chờ GPS” hoặc “Đang tìm đường”, rồi tuyến hiện lên trên bản đồ đó. iPhone tìm tuyến từ vị trí đang có nếu sai số không quá 50 m, theo kiểu đường đã chọn. Vị trí thô hơn thì chờ thêm: tới 80 m sau 2 giây, 100 m sau 5 giây, 150 m sau 8 giây. Trong lúc tìm mà GPS cho thấy bạn đứng ở chỗ khác thì iPhone tìm lại một lần từ chỗ đó. Đang đứng trong vòng 100 m quanh nơi đó thì vòng báo và chỉ mở bản đồ, 3 phút không đi đâu thì tự đóng. Mất mạng thì vòng báo và giữ bản đồ. Vòng cũng báo khi chưa đặt nơi hoặc không có GPS.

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

Chuyến đi giữ GPS chính xác cả khi tắt màn hình, nên quên bấm dừng là hao pin cả đêm. Xe đứng yên 5 phút mà không ai mở app thì GPS nghỉ, và chạy lại khi iPhone rời chỗ. GMap tự dừng khi xe đứng yên 1 giờ. Chuyến do cú lắc mở ra mà xe chưa chạy lần nào thì dừng sau 10 phút. Chuyến có tuyến đã chạy dở thì lần mở app sau có câu hỏi đi tiếp.

Trong nhà, GPS tự báo tốc độ 2 đến 4 m/s dù iPhone nằm yên. Tối 28/12/2026 một chuyến bỏ quên chạy 80 phút vì vậy. Giờ tốc độ chỉ được tính khi iPhone cũng rời chỗ xa hơn sai số.

## Ẩn thông báo khi xem bản đồ

Công tắc chỉ hiện trong tab Đồng hồ sau khi vòng đã trả lời GMap về chế độ Không làm phiền. Smart Band 10 với phần mềm 3.2.8 không trả lời lần nào trong nhật ký ngày 28/12/2026, nên trên vòng này không có công tắc. Muốn yên thì bật Không làm phiền ngay trên vòng trước khi đi.

GMap không đặt chế độ này khi chưa biết cài đặt đang có, vì sau chuyến sẽ không trả lại đúng được, ví dụ lịch Không làm phiền ban đêm. Mỗi lần mở tab Đồng hồ, app hỏi lại vòng một lần, phòng khi bản phần mềm sau có trả lời.

Trên vòng có trả lời, công tắc mặc định tắt. Khi bật, GMap chuyển vòng sang Không làm phiền trong lúc app đang hiện trên vòng, cả khi dẫn đường lẫn khi bật HUD, rồi trả về cài đặt cũ khi bạn rời app hoặc kết thúc chuyến.

- Theo [Xiaomi](https://www.mi.com/uk/support/faq/details/KA-230091/) (tài liệu của Smart Band 9), vòng ở chế độ này vẫn nhận tin nhắn và cuộc gọi nhưng không rung và không sáng màn hình. Báo thức, đếm ngược và cảnh báo sức khoẻ vẫn chạy.
- iPhone vẫn đổ chuông và hiện thông báo như thường.
- Vòng đang Không làm phiền sẵn thì GMap để nguyên. Tự tắt trên vòng giữa chuyến thì GMap không bật lại.
- Mất kết nối hoặc iPhone hết pin giữa chuyến thì vòng còn ở Không làm phiền. GMap trả lại khi được mở lần sau, hoặc bạn tự tắt trên vòng.

Lệnh gửi cho vòng nằm ở `Core/Sources/BandLink/BandQuiet.swift`: hỏi bằng `{2, 22}`, đặt bằng `{2, 23}`, đặt xong thì hỏi lại để chắc vòng đã nhận.

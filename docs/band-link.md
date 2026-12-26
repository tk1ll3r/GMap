# Nối lại vòng và dùng chung đường truyền với Mi Fitness

## Chuyện gì xảy ra

Vòng có một đường Bluetooth với iPhone, mọi app trên iPhone dùng chung đường đó. App nào đăng nhập sau cùng thì giữ khoá, app kia không đọc được vòng nữa. Số thứ tự của gói tin thuộc về đường truyền, không thuộc về từng app, và cả hai app đều nghe thấy mọi câu trả lời của vòng.

Khi vòng ra khỏi tầm rồi trở lại, một app khác (gần như chắc là Mi Fitness) mở phiên khoảng 0,3–0,4 s sau GNavi. Tới bản 1.4.1, GNavi đăng nhập ngay nên hai lần đăng nhập chồng lên nhau. Sau đó vòng vẫn xác nhận từng gói nhưng không trả lời gì, có lần nhiều phút liền. App tưởng đường truyền còn tốt nên chỉ thử mở lại trang trên vòng.

## Luật

Trong `BandSession`:

- Đường truyền vừa có lại thì nghe 1 s trước khi mở phiên.
- App khác mở phiên hoặc bắt đầu đăng nhập thì GNavi ngừng gửi. Đợi nó vào xong và vòng im 1,5 s, lâu nhất 8 s. Nếu trong 2 phút đã có hai lần nó không vào được, hoặc chưa nghe thấy app nào khác, thì lâu nhất 3 s. Sau đó mới mở phiên và đăng nhập.
- Câu hỏi nào vòng cũng trả lời là hỏi pin. Vòng xác nhận câu đó mà 2 s không trả lời (6 s nếu vừa mở app trên vòng) thì GNavi đăng nhập lại. Câm lần nữa trong 60 s thì đợi như trên rồi mới vào.
- Tin quá hạn trong lúc đợi thì bỏ. Tin khác đi tiếp sau khi vào lại, không mất và không lặp.

Trong `BandPage`, khi trang trên vòng im:

- 6 s: hỏi trang, và hỏi pin để biết trang im hay cả vòng im.
- 2 s nữa: báo app điện thoại đã đi rồi trở lại. Trang chào lại mỗi khi kênh của nó mở.
- 4 s nữa: mở lại trang. Hai lần mở không được thì nối lại từ đầu; các lần nối lại như thế cách nhau ít nhất 10, 20 rồi 60 s.

Trong `BandManager`:

- Sau khi mất nối thì thử lại sau 0,5 s, rồi 2, 5, 10, 20 s. Trong chuyến đi thì không bỏ cuộc.
- Vòng im 20 s thì hỏi pin; trong phút đầu sau khi đăng nhập là 4 s.
- App khác vào nhiều lần trong 2 phút thì mỗi lần đợi thêm 2 s trước khi vào lại, tới 20 s.
- Mất vòng quá 10 s thì màn hình dẫn đường báo và có nút Nối lại. App khác vào 3 lần trong 2 phút thì báo đóng hẳn Mi Fitness.

## Kết quả

`BandManager` thật chạy với một vòng giả, một app thứ hai và đồng hồ giả. Vòng giả bỏ qua mọi tin mã hoá từ lúc có người hỏi đăng nhập tới lúc một lần đăng nhập xong. Số giây là thời gian chữ trên vòng đứng yên, cộng lại.

| | bản 1.4.1 | luật mới |
|---|---|---|
| mất sóng 2,5 s, app kia vào cùng lúc | 8 s, hoặc 32 s nếu app kia không thử lại | 7 s |
| như trên, app kia bỏ dở giữa chừng | 32 s | 12 s |
| vòng câm hai lần trong 25 s | 170 s | 10 s |
| app kia bỏ dở khi được mở giữa chuyến | 23 s | 9 s |
| tắt Bluetooth 6 s rồi bật | 7 s | 11 s |

Tắt bật Bluetooth chậm hơn 4 s vì GNavi nhường app kia vào trước. Khi đường truyền không đứt, `LinkBench` cho cùng con số ở cả 36 điều kiện.

Đây là mô hình dựng theo nhật ký của những chuyến thật. Chưa biết vòng thật xử lý hai lần đăng nhập chồng nhau ra sao. Vì vậy mỗi kết nối để lại một dòng trong nhật ký: số khung nhận được, số khung không đọc được, số khung trùng, số lần app khác mở phiên hoặc đăng nhập, số lần vòng câm. App vòng từ bản 8 gửi kèm lời chào các mã lỗi của kênh nó đang dùng.

Test: `SharingTests` và `PageTests` trong `Core/Tests/BandLinkTests`.

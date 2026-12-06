## PrivateAgent v1.0.4 (arm32)

Bản phát hành này thêm hai tool "nhìn màn hình" dự phòng cho agent khi UI tree
không đủ: **get_ocr** và **get_image**.

### Thay đổi chính
- Thêm tool `get_ocr`: OCR offline bằng ML Kit bản bundled (có thư viện native
  `armeabi-v7a`), trả về text + bounds theo **tọa độ màn hình thật**, gộp các ô
  gần nhau thành dòng, tối đa 150 dòng. Không thấy chữ thì trả danh sách rỗng kèm
  ghi chú, không bịa kết quả.
- Thêm tool `get_image`: chụp màn hình bằng **MediaProjection** (hoạt động trên
  Android 10 / API 29, không dùng `takeScreenshot()` API 30). Hỗ trợ `region`
  `[x1,y1,x2,y2]` và `with_marks` để đánh số các phần tử bấm được kèm bảng
  `id -> bounds`.
- Ảnh được thu nhỏ cạnh dài ~1024px, JPEG chất lượng 70%, gửi cho LLM trong
  tin nhắn role `user`; tool result chỉ chứa text placeholder. Lịch sử chỉ giữ
  ảnh mới nhất, ảnh cũ bị loại bỏ.
- Phát hiện màn hình gần như đen hoàn toàn (nghi FLAG_SECURE) và báo "màn hình
  bị chặn chụp" thay vì gửi ảnh đen.
- Chưa cấp quyền MediaProjection hoặc quyền hết hạn: trả lỗi rõ ràng, không treo,
  không crash.
- Agent ưu tiên UI tree trước; chỉ gọi OCR khi UI tree dưới 3 phần tử hoặc thiếu
  chữ, và chỉ gọi ảnh khi OCR vẫn chưa đủ (game/canvas/nội dung dạng hình).
- Settings có thêm mục cấp/thu hồi quyền **Screen capture (MediaProjection)**.
- Không lưu ảnh chụp màn hình ra bộ nhớ ngoài và không ghi ảnh vào log.

### Cài đặt
APK dành cho thiết bị Android **arm32 (armeabi-v7a)**, yêu cầu Android 8.0
(API 26) trở lên. Android 10 hỗ trợ đầy đủ cả hai tool mới.

> APK được ký bằng debug key của project (giống cấu hình release sẵn có), phù hợp
> để cài thủ công/sideload.

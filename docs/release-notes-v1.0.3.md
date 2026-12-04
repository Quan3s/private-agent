## PrivateAgent v1.0.3 (arm32)

Bản phát hành này tập trung vào việc dùng PrivateAgent ổn định với các proxy OpenAI-compatible như **opencode2api**.

### Thay đổi chính
- Gửi kèm định nghĩa `tools` chuẩn OpenAI ở cả chat, chat streaming và task executor.
- Đọc và parse `tool_calls` từ response thường lẫn streaming (gộp fragment theo `index`).
- Chuyển `tool_calls` thành action JSON để app thực thi; thêm tool `send_reply` cho hội thoại thường.
- `parseAction` trích được JSON nằm trong code fence, lẫn văn xuôi hoặc bị cắt cụt.
- Thêm chip chọn nhanh **opencode2api** trong Settings.
- Cập nhật README hướng dẫn cấu hình opencode2api.
- Thêm test cho việc chuyển tool call thành action.

### Cài đặt
APK dành cho thiết bị Android **arm32 (armeabi-v7a)**, yêu cầu Android 8.0 (API 26) trở lên.

> APK được ký bằng debug key của project (giống cấu hình release sẵn có), phù hợp để cài thủ công/sideload.

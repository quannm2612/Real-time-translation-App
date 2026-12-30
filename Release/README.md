# Bản cài sẵn

| File | Phiên bản | SHA-256 |
|---|---|---|
| `KoVi_Talk_5.45.apk` | 5.45 (versionCode 545) | `1c1e37b68e859952eb035c1c76856762c087fac1925b982a978dc97c2e0f3cf9` |

- Một file cài cho mọi điện thoại Android 8.0 trở lên (arm64, armv7, x86_64). Cài cùng một bản trên cả hai máy.
- File này **ký bằng khóa debug của máy dựng**, không phải khóa của bạn. Nếu trên điện thoại đã có KoVi Talk do bạn tự
  dựng, Android sẽ báo "Ứng dụng chưa được cài đặt" (xung đột chữ ký). Khi đó phải gỡ app cũ trước rồi mới cài file
  này, và **mất cài đặt đã lưu** (API key, từ khóa, tên…): ghi lại key trước khi gỡ. Lần cập nhật sau dùng file trong
  thư mục này thì cài đè được, không phải gỡ.
- Muốn cài đè lên app đang dùng mà không mất cài đặt: tự dựng trên máy tính của bạn (HUONG_DAN_CAI_DAT_VA_SU_DUNG.md
  mục 2.0).
- Repo này công khai: ai có đường link cũng tải được file này. Trong file không có API key hay dữ liệu cá nhân; key
  nhập trong app chỉ lưu trên điện thoại.

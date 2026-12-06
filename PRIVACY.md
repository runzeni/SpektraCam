# SpektraCam Privacy Policy · 隐私政策

Effective 5 December 2026 · 生效日期：2026 年 12 月 5 日

## English

SpektraCam is a free, open-source on-device photo editor and camera. Your photos, edits, formulae, LUTs and settings stay on your device unless you export or share them yourself.

**On-device storage**

- Imported or captured photos, edits, formulae, LUT files and app preferences are stored locally inside the app container. Deleted photos stay locally in Recently Deleted for 30 days before permanent removal (originals in Apple Photos or Files are untouched).
- Shared formulae include the selected parameters and optional note (plus a chosen photo on a Formula Card, or LUT files when you choose to bundle them). Formula links and QR codes store the payload after `#` and decode locally on your device.

**Permissions**

- **Camera** — to capture photos into the app library.
- **Location (optional, while using the app)** — to record capture coordinates in photos taken with the camera. Export also provides a **Hide location** option to omit GPS coordinates from exported images.
- **Add to Photos** — to save exported images when you tap Save to Photos or when shooting with Camera EZ Mode configured to save to Photos. Photo imports use the system picker, which provides only the items you select.

**Reverse geocoding**

When you open a geotagged photo in the viewer, MapKit looks up a place name from Apple's geocoding service under [Apple's privacy policy](https://www.apple.com/legal/privacy/).

**Diagnostics and contact**

Crash or usage diagnostics are provided only through Apple's opt-in iOS or TestFlight system settings. Policy updates are published in the public repository; for questions, open an issue at <https://github.com/runzeni/SpektraCam/issues>.

## 简体中文

SpektraCam 是一款免费开源的本地照片编辑与拍摄应用。除你主动导出或共享外，所有照片、编辑、配方、LUT 与设置均保存在你的设备上。

**本地存储**

- 导入或拍摄的照片、编辑参数、配方、LUT 文件与应用偏好均保存在设备本地的应用容器内。删除的照片会在本地“最近删除”中保留 30 天后永久移除（不会影响 Apple 照片或“文件”中的原图）。
- 共享配方时仅包含所选参数与可选备注（配方卡可包含你选择的照片；选择附带 LUT 时才会打包对应文件）。配方链接与二维码将编码放在 `#` 之后，在本地解码。

**权限**

- **相机**：用于拍摄照片并存入应用图库。
- **位置（可选，使用期间）**：用于为应用相机拍摄的照片写入地理坐标；导出时可开启“隐藏位置信息”以移除导出图像中的 GPS 坐标。
- **添加到“照片”**：在你轻点“存储到‘照片’”或启用将照片存入系统相册的相机 EZ 模式拍摄时，将导出图像写入系统图库。导入照片通过系统照片选择器完成，仅访问你选中的项目。

**地点名称解析**

在查看器中打开带地理坐标的照片时，应用会通过 Apple 的 MapKit 服务查询地点名称，受 [Apple 隐私政策](https://www.apple.com/legal/privacy/zh-cn/)约束。

**诊断与联系**

崩溃与使用诊断仅由你在 iOS 系统设置或 TestFlight 中主动开启的 Apple 系统机制提供。政策更新发布在公开代码仓库中；如有问题，请在 <https://github.com/runzeni/SpektraCam/issues> 提交 issue。

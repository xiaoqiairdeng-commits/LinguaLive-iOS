# LinguaLive iOS

原生 iPhone 中 / 俄 / 英自动同声传译 App（SwiftUI + 原生 `AVAudioEngine` + 直连 Google Gemini API + 多模型切换）。

## 主要特性
- **原生录音与 VAD 智能断句**：16kHz 单声道 WAV 编码，自适应环境底噪、380ms 预缓冲防吞字、静音/气口智能切句、远场音量轻度归一化，支持 AirPods 蓝牙耳机与后台音频会话。
- **零服务器直连 Google Gemini API**：手机开启 VPN 后直连 Google 官方接口，同时支持填写自定义中转地址及切换 OpenAI 兼容模型（如 DeepSeek）。
- **四大核心页面**：
  - **听译**：全自动中 / 俄 / 英识别，实时滚动双语字幕，支持三语输出与自动播报。
  - **对话**：面对面双向自动同传，自动跟随对方外语语种，支持 180° 上下分屏。
  - **文本**：快捷文本互译、三语同时输出、精翻模式（俄语重音标记 + 语法说明 + 例句）。
  - **设置**：多模型方案切换与连通性测速、相册照片自定义聊天背景（暗化与模糊调节）、收音参数调节、纯本地收藏与历史记录。

## 云端自动打包 `.ipa`（免费，无需 Mac）
1. 将本目录所有文件上传到 GitHub 仓库（确保包含 `.github/workflows/build-ipa.yml`）。
2. 打开仓库顶部的 **Actions**（行动）标签，等待 `Build iOS IPA` 跑完变成绿色 ✅（约 2–3 分钟）。
3. 点进该运行记录，在底部 **Artifacts** 下载 **`LinguaLive-ipa`** 并解压得到 `LinguaLive.ipa`。

## 安装到 iPhone（Windows + Sideloadly）
1. 在 Windows 安装免费签名工具 [Sideloadly](https://sideloadly.io/) 并用数据线连接 iPhone。
2. 将 `LinguaLive.ipa` 拖入 Sideloadly，填入 Apple ID，点击 **Start** 完成 7 天免费自签安装。
3. 首次安装后在 iPhone 上设置：
   - `设置 → 通用 → VPN 与设备管理` → 信任你的 Apple ID
   - `设置 → 隐私与安全性 → 开发者模式` → 开启并重启
4. 打开 App → 进入「设置」→ 点 `Gemini 3.5 Lite` 右侧的 **配置** → 粘贴 Google AI Studio API Key → 点 **测试连接** 即可开始使用。

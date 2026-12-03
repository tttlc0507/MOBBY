<p align="center">
  <img src="docs/assets/icon.png" width="100" alt="MOBBY 应用图标">
</p>

<h1 align="center">MOBBY</h1>

<p align="center"><strong>为 Mac、iPhone 和 iPad 打造的原生多平台音乐播放器</strong></p>

<p align="center">
  <strong>仅支持 Apple 生态</strong> · macOS 15+（macOS 26 效果最佳） · iOS 16+ · iPadOS 16+<br>
  暂不支持 Windows / Android
</p>

> **站在巨人的肩膀上。** MOBBY 基于 **[Wow-CaiCai/Coda](https://github.com/Wow-CaiCai/Coda) v0.1.4** 深度定制与二次打磨，由 [`6bcc56c`](https://github.com/Wow-CaiCai/Coda/commit/6bcc56c13a02091a90ef7bd1dc4d9104855700cd) 派生。感谢 Wow-CaiCai 和 Coda 贡献者建立的原生播放、多平台曲库及歌词基础。MOBBY 的修改记录于 **2026-12-03**，沿用 [GNU AGPL-3.0-or-later](LICENSE)。

<p align="center">
  <img src="docs/assets/screenshots/mac/mobby-carousel.jpg" width="100%" alt="MOBBY macOS 首页，中央封面与两侧立体 CD 排成书架">
</p>
<p align="center"><sub>macOS 首页 · 原生 Metal 3D 专辑书架</sub></p>

## macOS 上的 MOBBY

### 专辑书架 · 原生 Metal 与 ProMotion

[`HomeAlbumCarousel.swift`](Sources/Coda/Features/Home/HomeAlbumCarousel.swift) 以 `CAMetalLayer` 和内联 MSL 着色器替换早期的 SceneKit 轮播。独立的高优先级 Metal 渲染队列以三缓冲提交画面，全场景约 **192 个三角形**。轮播在支持 ProMotion 的屏幕上请求最高 **120 Hz**，帧率随系统和屏幕能力调整。弹簧收敛后，轮播停止 VSync 驱动与连续渲染，静置时轮播模块持续渲染开销为零。

- **静止展开。** 中央封面正对观众，两侧分别以约 60° 与 120° 陈列立体 CD。
- **拖动折叠。** 鼠标拖动或触控板双指横滑时，封面过渡到约 90° 的实体书脊排布。支持慢拖回弹、快甩惯性、半途反拉和接住运动中的书架。
- **点选即播。** 点击侧边专辑将其滑入中央。点击居中封面从第一首进入沉浸播放；也可从专辑标题进入详情。
- **逐张制作书脊。** 从封面边缘取色，在后台用 CoreText 绘制竖排文字并生成 Metal 纹理。

<p align="center">
  <img src="docs/assets/screenshots/mac/mobby-carousel-detail.jpg" width="88%" alt="3D 轮播特写，展示立体书脊、纹理及不同颜色的专辑侧面">
</p>

### 悬浮桌面与沉浸播放

macOS 26 的桌面布局参考 Apple Music 的 Liquid Glass。圆角悬浮侧边栏包住红黄绿窗口控件，底部固定账户入口和设置。居中的胶囊播放条由左侧五键播控、中部封面与歌曲进度、右侧同尺寸工具键组成。

<p align="center">
  <img src="docs/assets/screenshots/mac/mobby-home.jpg" width="100%" alt="MOBBY 首页全景，展示红黄绿控件、悬浮圆角侧边栏、3D 轮播和底部胶囊播放条，私人歌单与账户已遮挡">
</p>
<p align="center"><sub>悬浮侧边栏与胶囊播放条 · 截图中的私人歌单及账号已遮挡</sub></p>

全窗口沉浸播放页以居中双栏呈现。左栏将封面、曲目信息、进度条与六键工具栏排在同一对齐线上，右栏全高留给歌词、评论或队列。

<p align="center">
  <img src="docs/assets/screenshots/mac/mobby-now-playing.jpg" width="100%" alt="沉浸播放双栏，左栏封面和播放控制，右栏逐字歌词">
</p>

更多菜单、输出设备、悬停音量条采用通透的亮玻璃浮层。macOS 26 使用 Liquid Glass `.clear`，在 ProMotion 屏幕上由系统动画呈现最高 120 Hz 的临界阻尼展开，末端无回弹。流体背景对纯红和荧光绿等高饱和色做选择性柔化，保留其他专辑的原有色彩与光感。

<p align="center">
  <img src="docs/assets/screenshots/mac/mobby-liquid-glass.jpg" width="55%" alt="新版清透输出设备浮层，后方的封面、进度条与播控隐约可见，虚拟设备名称已遮挡">
</p>
<p align="center"><sub>输出设备的 Liquid Glass 浮层 · 虚拟设备名已遮挡</sub></p>

### 歌词、专辑简介与新碟货架

- **歌词滚动与逐字高亮。** macOS 用 Core Animation 以最高 120 Hz 驱动弹簧级联滚动。下一行的视觉焦点可提前 **0.30 秒**移动，前一句的尾字仍按原唱词时钟高亮。
- **切换译文、罗马音或假名时保留当前歌词锚点。** 支持多平台歌词自动优选，以及逐行、逐字同步。
- **专辑简介。** 数据源提供简介时显示摘要，点开可阅读全文。
- **新碟上架。** 双行货架为专辑标题保留固定的一行，长标题尾端省略，避免上下行错位。

<p align="center">
  <img src="docs/assets/screenshots/mac/mobby-album.jpg" width="88%" alt="专辑详情界面与曲目列表">
</p>

## 原生低能耗

下表是改造时提供的 macOS 本机对照样本。MOBBY 的读数来自**暂停、静置**状态。网易云音乐样本使用 Chromium / CEF 架构，只记录了进程、线程和内存；当时的采样工具与时长未随数据留档。

| 指标 | MOBBY | 网易云音乐 macOS 客户端 |
| --- | ---: | ---: |
| 进程 | 1 | 4 |
| 线程 | 10 | 94 |
| 内存 | 约 212 MB（物理内存） | 约 491 MB |
| CPU 使用率（暂停静置） | **0.0%** | — |
| 空闲唤醒（暂停静置） | **0 次/秒** | — |
| Power Impact（暂停静置） | **0.0** | — |

- **按需计时。** 暂停时停止播放进度和歌词轮询，窗口不可见时停止绘制、歌词采样和列表音柱。后台有声播放保留 AutoMix 和播放检查点所需的低频维护。
- **减少流体背景填充。** macOS 流体背景的目标帧率为 20–30 fps，常规模式最长边从 960 px 降到 640 px，同一宽高比下渲染像素面积减少约 56%。
- **实时音频线程无锁检查 FFT 开关。** 用 RAII 订阅管理频谱消费者，没有可见背景或音柱订阅时跳过频谱计算。
- **控制 UI 更新频率。** 逐字歌词以 60 Hz 绘制，相同布局复用排版和渲染数据，避免逐帧堆分配；沉浸播放页进度条以 4 Hz 更新。

## 五个平台曲库，一个入口

支持**网易云音乐、QQ 音乐、酷狗音乐、汽水音乐、波点音乐**。在同一应用中搜索单曲、歌手、专辑和歌单，查看每日推荐、私人雷达、精选歌单和排行榜。按平台支持情况，可扫码或导入凭证登录，切换账号、查看会员状态、收藏歌曲和专辑，以及访问歌单、最近播放、下载与云盘。

<p align="center">
  <img src="docs/assets/screenshots/ios/home.png" width="18%" alt="网易云音乐首页">
  <img src="docs/assets/screenshots/ios/home-qq.png" width="18%" alt="QQ 音乐首页">
  <img src="docs/assets/screenshots/ios/home-kugou.png" width="18%" alt="酷狗音乐首页">
  <img src="docs/assets/screenshots/ios/home-qishui.png" width="18%" alt="汽水音乐首页">
  <img src="docs/assets/screenshots/ios/home-bodian.png" width="18%" alt="波点音乐首页">
</p>
<p align="center"><sub>Coda 上游平台截图 · 网易云音乐、QQ 音乐、酷狗音乐、汽水音乐、波点音乐</sub></p>

### iPhone 与 iPad

iPhone 的迷你播放器可展开为沉浸播放页，横屏将封面与歌词并排。iPad 保留适合大屏的资料库侧边栏，横屏支持播放与歌词或评论并排。两端共享底层低能耗改进、流体背景柔化、专辑简介与歌词渲染优化。**3D 专辑轮播与桌面界面重构目前为 macOS 专属。**

<p align="center">
  <img src="docs/assets/screenshots/ios/lyrics.png" width="20%" alt="iPhone 播放页与歌词">
  <img src="docs/assets/screenshots/ipad/player.png" width="69%" alt="iPad 横屏播放页与同步歌词">
</p>
<p align="center"><sub>Coda 上游布局截图 · iPhone 与 iPad</sub></p>

## 从源码构建

```sh
git clone https://github.com/tttlc0507/MOBBY.git
cd MOBBY
```

### macOS

在装有 macOS 26 SDK 的开发环境中验证 SwiftPM 可执行文件：

```sh
swift build -c debug -Xlinker -platform_version -Xlinker macos -Xlinker 15.0 -Xlinker $(xcrun --show-sdk-version) --product Coda
```

`-platform_version` 将最低系统版本记录为 15.0，并写入实际 SDK 版本。macOS 26 据此选择当前一代窗口外观，使 Liquid Glass 生效。SwiftPM 产品名仍为 `Coda`。

用完整 Xcode 打包应用（包含图标资源和 Sparkle 框架），随后在构建目录中打开：

```sh
bash Scripts/build-app.sh debug
open .build/app/MOBBY.app
```

### iOS / iPadOS

用 Xcode 打开 `ios/CodaIOS.xcworkspace`，选择 `CodaIOS` scheme。可选择自己的签名团队后直接运行到设备，或在 [GitHub Actions](https://github.com/tttlc0507/MOBBY/actions/workflows/ios-ipa.yml) 手动执行 **Build unsigned iOS IPA**，下载构建产物并解压取得 `MOBBY.ipa`。Fork 首次运行前需在 Actions 页启用工作流。

本地同样可生成未签名 IPA：

```sh
repo_dir="$PWD"
work="$(mktemp -d)"
mkdir -p "$repo_dir/dist" "$work/Payload"
xcodebuild -workspace ios/CodaIOS.xcworkspace -scheme CodaIOS \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$work/DerivedData" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build &&
  ditto "$work/DerivedData/Build/Products/Release-iphoneos/CodaIOS.app" "$work/Payload/CodaIOS.app" &&
  (cd "$work" && zip -qry MOBBY.ipa Payload) &&
  mv "$work/MOBBY.ipa" "$repo_dir/dist/MOBBY.ipa"
```

先完成 [AltStore Classic](https://faq.altstore.io/altstore-classic/your-altstore) 或 [SideStore](https://docs.sidestore.io/docs/installation/install.html) 的设置，再将 IPA 保存到设备的「文件」中，从侧载工具的「My Apps」页导入，按工具提示签名、安装和刷新。

## 开源许可

MOBBY 以 **GNU AGPL-3.0-or-later** 发布，可按许可证条款再分发。对应源码和构建脚本在本仓库。项目保留上游 [LICENSE](LICENSE)、[COPYING](COPYING) 和 [ThirdPartyNotices](ThirdPartyNotices/README.md)，第三方组件及改编文件沿用各自的许可证和 SPDX 声明。版本记录见 [CHANGELOG](CHANGELOG.md)。

MOBBY 是独立维护的第三方播放器。音乐、歌词、封面和平台数据的权利归原权利人所有。

## 站在开源的肩膀上

以下开源仓库让 Coda 成为可能；方式为「参考」的仓库仅作为接口协议或视觉参考，未复制源码：


| 仓库                                                                                                                                                                                                                                                        | 在 Coda 中的作用                        | 方式 |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------- | ------ |
| [missuo/kumone](https://github.com/missuo/kumone)                                                                                                                                                                                                           | 上游项目                                | 使用 |
| [youshen2/MeloX](https://github.com/youshen2/MeloX)                                                                                                                                                                                                         | 逐字歌词解析、同步与滚动动效            | 使用 |
| [dimitris-c/AudioStreaming](https://github.com/dimitris-c/AudioStreaming)                                                                                                                                                                                   | iOS 流式播放                            | 使用 |
| [XIaodou0416/Beans-Music](https://github.com/XIaodou0416/Beans-Music)                                                                                                                                                                                       | QQ 音乐、酷狗音乐接口与登录             | 使用 |
| [WXRIW/Lyricify-Lyrics-Helper](https://github.com/WXRIW/Lyricify-Lyrics-Helper)                                                                                                                                                                             | 多平台歌词获取与 KRC 解码               | 使用 |
| [guowenye/qishui-api](https://github.com/guowenye/qishui-api) · [sodahub-org/libresoda](https://github.com/sodahub-org/libresoda) · [sodahub-org/sodam](https://github.com/sodahub-org/sodam)                                                             | 汽水音乐接口、播放与音频解密            | 使用 |
| [Mintcolour/bodian-music-api](https://github.com/Mintcolour/bodian-music-api) · [chthollyphile/folia-major](https://github.com/chthollyphile/folia-major) · [ldm0715/bowen_music](https://github.com/ldm0715/bowen_music) | 波点音乐接口、扫码登录、首页模块与逐字歌词解码 | 使用 |
| [yakult-green-tea/qq-music-api](https://github.com/yakult-green-tea/qq-music-api) · [jixunmoe/qmweb-sign](https://github.com/jixunmoe/qmweb-sign)                                                                                                          | QQ 音乐收藏操作与请求签名               | 使用 |
| [NeteaseCloudMusicApiEnhanced/api-enhanced](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced)                                                                                                                                                   | 网易云音乐听歌记录上报                  | 使用 |
| [lucide-icons/lucide](https://github.com/lucide-icons/lucide)                                                                                                                                                                                               | 一些界面图标                            | 使用 |
| [sparkle-project/Sparkle](https://github.com/sparkle-project/Sparkle)                                                                                                                                                                                       | macOS 自动更新                          | 使用 |
| [MakcRe/KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi) · [moli-lihuashi/Mineradio-Vision](https://github.com/moli-lihuashi/Mineradio-Vision) · [1970905901/kgka_Music_hl](https://github.com/1970905901/kgka_Music_hl)                           | 酷狗歌单、云盘、听歌历史与会员接口      | 参考 |
| [jsososo/QQMusicApi](https://github.com/jsososo/QQMusicApi) · [Yyyangshenghao/simple-music](https://github.com/Yyyangshenghao/simple-music) · [GitHub-ZC/wp_MusicApi](https://github.com/GitHub-ZC/wp_MusicApi)                                           | QQ 音乐歌单、歌手、专辑、搜索与播放接口 | 参考 |
| [MeoProject/lx-music-api-server](https://github.com/MeoProject/lx-music-api-server) · [chongya369/qqmusic-api-py](https://github.com/chongya369/qqmusic-api-py)                                                                                            | QQ 音乐会员身份                         | 参考 |
| [XxHuberrr/Mineradio-paused](https://github.com/XxHuberrr/Mineradio-paused) · [zihe114514/qishui-reverse-report](https://github.com/zihe114514/qishui-reverse-report) · [Px-asen/Twilight-Echo-plugins](https://github.com/Px-asen/Twilight-Echo-plugins) | 汽水音乐登录与二次验证流程              | 参考 |
| [guohuiyuan/music-lib](https://github.com/guohuiyuan/music-lib)                                                                                                                                                                                             | libresoda 的原始实现                    | 参考 |
| [jayfunc/BetterLyrics](https://github.com/jayfunc/BetterLyrics)                                                                                                                                                                                             | 流光背景与歌词高亮的视觉参考            | 参考 |
| [FFmpeg/FFmpeg](https://github.com/FFmpeg/FFmpeg)                                                                                                                                                                                                           | MP4 重排思路                            | 参考 |
| [pdone/lx-music-source](https://github.com/pdone/lx-music-source)                                                                                                                                                                                           | 洛雪音源解析接口                        | 参考 |
| [lyswhut/lx-music-mobile](https://github.com/lyswhut/lx-music-mobile)                                                                                                                                                                                       | 自定义音源脚本协议                       | 参考 |
| [jiajia2222/Moumusic](https://github.com/jiajia2222/Moumusic)                                                                                                                                                                                               | 自定义音源导入与 JavaScriptCore 承载      | 参考 |

Coda 以 [AGPL-3.0-or-later](LICENSE) 发布；部分改编文件保留原许可证，并在文件头以 `SPDX-License-Identifier` 标明。

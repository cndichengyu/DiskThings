# DiskThings

简体中文 | [English](README.md)

DiskThings 是一款轻量、原生的 macOS 移动硬盘管理工具。它通过 macOS 系统服务读取设备、卷、S.M.A.R.T. 和 NVMe 健康数据，并集中提供挂载、卸载、访达打开、复制报告和安全推出功能。

![DiskThings 健康面板](docs/health-dashboard.png)

## 功能

- 识别外置物理硬盘及其 APFS 或常规文件系统卷。
- 显示厂商、型号、固件版本、序列号（默认打码，可点击显示）、容量、接口、分区方案、逻辑块大小、挂载路径和写入权限。
- “连接与 I/O”页：物理连接、传输协议（UAS / BOT / NVMe / SATA）、USB 规范与实际链路速率、VID:PID、供电分配、PCIe 链路代数与通道宽度；链路降速或未启用 UAS 时给出提示。
- “全部属性”页：列出读取到的每一个原始字段（DiskArbitration、diskutil、S.M.A.R.T. 原始数据、分区表、APFS 容器、IOKit 设备链各层、卷属性、文件系统特性和挂载表），可搜索、按来源折叠、一键复制；序列号类字段默认打码。
- 图形化仪表盘：剩余寿命、备用空间（含阈值刻度）、异常断电占比、控制器忙碌占比环形图；温度分区刻度与温度曲线；累计读写与命令比例条；全盘写入次数方格；链路速率与供电分配刻度；I/O 读写比例、延迟与平均块大小对比；按卷分段的容量条与每卷使用率环形图。
- 实时读写速度曲线（每秒采样），以及本次连接以来的读写量、操作次数、平均延迟、错误与重试计数。
- 分区布局图，以及每个卷的详细属性：精确文件系统、UUID、分配块大小、含可清除空间的可用容量、最大文件大小、是否区分大小写、日志、所有权、克隆/压缩支持、加密与锁定状态、APFS 容器。
- 显示 S.M.A.R.T./NVMe 温度、通电时间、通电次数、异常断电、剩余寿命、备用空间、介质错误和错误日志。
- 在设备支持时显示累计读取/写入、主机命令计数和控制器忙碌时间，并计算日均写入量、全盘写入次数和通电年数。
- 综合健康评估：根据 S.M.A.R.T. 状态、介质错误、剩余寿命、备用空间和温度给出“良好 / 需要关注 / 存在风险”，并列出具体提示。
- 在访达中打开卷、挂载或卸载单个卷、挂载/卸载全部卷，以及安全推出物理硬盘。
- 菜单栏图标：无需打开主窗口即可打开、挂载卷，安全推出单个或全部外置硬盘（可在设置中关闭）。
- 一键复制报告，或导出为纯文本 / JSON 文件，便于长期记录硬盘状态。
- 磁盘查询带超时保护并并行读取，单个响应缓慢的设备不会卡住界面。
- 完全本地运行，不包含分析统计、账号或网络依赖。

## 系统要求

- macOS 13 Ventura 或更高版本。
- Apple 芯片或 Intel Mac；Release 安装包为通用二进制。
- 详细健康字段取决于硬盘及 USB/Thunderbolt 转接桥，部分设备只提供基础信息。

## 下载

从 [GitHub Releases](../../releases/latest) 下载最新的 `DiskThings-*-macos-universal.zip`，解压后将 `DiskThings.app` 移入“应用程序”文件夹。

下载版本使用本地临时签名，未经过 Apple 公证。首次启动时，如果 macOS 要求确认，请按住 Control 点击应用并选择“打开”。

## 从源码构建

先安装 Apple Command Line Tools，然后运行：

```bash
git clone https://github.com/cndichengyu/DiskThings.git
cd DiskThings
chmod +x build.sh package.sh
chmod +x test.sh
./test.sh
./build.sh
open build/DiskThings.app
```

仅构建单一架构：

```bash
ARCHS=arm64 ./build.sh
ARCHS=x86_64 ./build.sh
```

生成通用版发布压缩包和 SHA-256 校验文件：

```bash
./package.sh
```

## 项目结构

```text
Sources/Models.swift          数据模型、健康评估与报告生成
Sources/DiskService.swift     diskutil 调用与解析
Sources/IORegistryProbe.swift IOKit 硬件、链路与 I/O 计数器读取
Sources/DiskArbitrationProbe.swift 整盘信息（不打开原始设备）
Sources/RawProperties.swift   原始属性展开与敏感字段识别
Sources/Charts.swift          仪表盘图形组件
Sources/PropertiesView.swift  “全部属性”页
Sources/DriveStore.swift      应用状态、磁盘操作与实时读写采样
Sources/Views.swift           SwiftUI 界面与菜单栏
Sources/DiskThingsApp.swift   应用入口
Resources/AppIcon.icns   macOS 应用图标
Assets/AppIcon.png       1024px 图标源文件
Tools/generate_icon.py   可重复执行的图标生成脚本
Tests/SMARTParserTests.swift  SMART/NVMe 解析测试
build.sh                 通用版应用构建脚本
test.sh                  本机架构测试脚本
package.sh               发布压缩包与 SHA-256 生成脚本
```

## 隐私与操作安全

DiskThings 通过 DiskArbitration、IOKit 和直接调用 `/usr/sbin/diskutil`（不经过 shell）读取信息，整盘信息来自 DiskArbitration，通常不会打开原始磁盘设备，也不会上传硬盘信息。应用默认使用安全推出，界面不会提供强制卸载操作。序列号默认不写入复制或导出的报告（可在设置中开启）；报告仍可能包含卷名、挂载路径、UUID 和设备树路径，公开发布前请先检查内容。

## 参与贡献

欢迎提交 Issue 和 Pull Request。反馈设备识别问题时，请注明 macOS 版本、硬盘型号、连接方式和文件系统。除非确有必要并已主动脱敏，请勿提交硬盘序列号。

## 许可证

[MIT](LICENSE)

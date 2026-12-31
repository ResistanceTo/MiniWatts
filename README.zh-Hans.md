# MiniWatts

[English](README.md) · **简体中文**

[![Build](https://github.com/ResistanceTo/MiniWatts/actions/workflows/build.yml/badge.svg)](https://github.com/ResistanceTo/MiniWatts/actions/workflows/build.yml)

一个用 Apple 私有 API 做的 iPhone 和 iPad 电池与充电信息 app。它读取设备自己的电源管理传感器——也就是 iOS 用来控制充电的那一套——显示充电器正在输出多少、其中有多少真正进到电芯、有多少用在设备自身的负载和转换损耗上，以及这期间设备里每一个温度传感器的读数。

| 功率 | 温度 | 充电器 | 历史 |
|:-:|:-:|:-:|:-:|
| <img src="docs/screenshots/power.jpg" width="200" alt="功率"> | <img src="docs/screenshots/thermal.jpg" width="200" alt="温度"> | <img src="docs/screenshots/adapter.jpg" width="200" alt="充电器"> | <img src="docs/screenshots/history.jpg" width="200" alt="历史"> |

> **只能自签安装。** 用了私有 API，所以永远上不了 App Store，需要你自己签名安装。不联网也能用。可选的「精确电池读数」默认关闭，开启后会通过网络连接本机的诊断服务。读到的数据不会上传到服务器。

## 安装

从 [Releases](https://github.com/ResistanceTo/MiniWatts/releases) 下载最新的
`MiniWatts-unsigned.ipa`，用你自己的 Apple ID 签名安装——[Sideloadly](https://sideloadly.io)、
[AltStore](https://altstore.io)、[SideStore](https://sidestore.io) 和 Xcode 都可以。
免费 Apple ID 可用，但应用 7 天后过期，需要重新签名。

运行要求：iPhone 或 iPad，iOS 17 或更高版本。

也可以在 SideStore 或 AltStore（包括 LiveContainer 自带的 SideStore）里添加这个源，从源里安装，之后新版本会作为更新出现：

```
https://github.com/ResistanceTo/MiniWatts/releases/latest/download/apps.json
```

LiveContainer 无法运行 App 扩展，所以装在 LiveContainer 里的 MiniWatts 没有小组件，也没有实时活动。

MiniWatts 带有主屏幕与锁定屏幕小组件，以及充电时的实时活动。签名时小组件扩展会多占用一个 App ID——免费 Apple ID 每周只能注册 10 个；如果签名工具提示移除扩展，移除后就没有小组件了。

## 精确电池读数（可选）

在「设置 → 精确电池读数」导入 [idevice_pair](https://github.com/jkcoxson/idevice_pair) 为本机导出的文件，开启「通过配对文件读取电池数据」。MiniWatts 会识别文件类型，只保存一份配对记录，不会发起新配对。请勿分享配对文件。

- **Lockdown** 通过本机 Wi-Fi 地址直连，不需要回环 VPN。请保持无线调试开启，并连接支持 IPv4 的 Wi-Fi；只有蜂窝网络时无法使用。已在 iPhone Air（iOS 27.3.1）上验证，其他版本可能会拒绝连接。
- **Remote Pairing** 需要回环 VPN 或能将连接转回本机的局域网网关，支持自动发现端口。要切换方式，点「替换配对文件」。

成功读取后，设置页会显示上次读取时间和字段数。电池面板会显示设备提供的剩余电量（mAh）、健康度、循环次数等。连接失败时仍可使用常规读数。

## 电池档案

日志由 iOS 生成，通常要先打开「共享 iPhone 分析」才会有（位于「设置 → 隐私与安全性 → 分析与改进」，名称因设备而异，例如英文系统上的 Share iPhone & Watch Analytics）。打开后也会向 Apple 发送诊断和使用数据。第一份文件至少要等一天，部分设备可能仍然没有，或者文件里没有电池读数。

之后在同一页面进入「分析数据」（较新的 iOS 上名称可能不同，英文为 View Analytics Logs），搜索 `Analytics-`，选择本机的 `Analytics-…` 日志。`ExcUserFault_…`、`….cpu_resource-…` 等其他名称的崩溃或资源占用报告不含电池读数。可以用系统分享菜单里的 MiniWatts 打开文件，也可以先存到「文件」，再到「历史 → 电池档案」点「导入日志」批量选择。若「快捷指令」里已有文件输入，可使用「导入电池日志」操作，获取导入结果。没有日志时，常规充电记录仍可独立使用。

档案按日志覆盖的日期合并（通常比文件名里的日期早一天），支持查看循环次数、满充容量、最大容量百分比、电芯内阻、每日电量范围及同日开始的充电记录。可以选择日期、查看趋势、导出 CSV、删除某天或清空档案。仅在本地保存日期、时间和指定的电池读数，不保存整份日志，也不会自动访问系统日志目录。请只导入本机文件，日志中不一定有机型信息，相同机型也无法区分。导出时请留意接收方。

支持未压缩的逐行 JSON 日志，每份最多 128 MiB。缺少日期或电池字段的文件会被跳过。日志字段和量纲可能随机型与系统版本变化，电芯内阻和充电路径电阻分别展示，诊断标记不能用于鉴定电池真伪。iPhone 的「设置 → 电池能量」可选用最近一份日志的满充容量按 3.87 V 估算的 Wh，导入本身不会修改设置。

## 它做不到的事

传感器叫什么、怎么换算、甚至有没有这个传感器，都因设备机型而异，而且没有任何官方文档。这个版本是在 iPhone Air 上开发和验证的，换一个机型，某项读数可能不存在，也可能名字和实际含义对不上。不可能出现的数值——比如真有人看到充电芯片显示 −9199 °C——会保留在 Raw data 里供诊断，但不会进入派生温度；一个看着合理、实际却是错的数值仍然拦不住。看到反常的数字，请带上机型标识反馈。

未使用配对读取时，只能显示 iOS 真正交给沙盒应用的数据。电池健康度和循环次数被从注册表里过滤掉了；配件电量（Watch、AirPods）返回的是空列表；无线充电不暴露输入电流，所以用 MagSafe 时只能看到进入电芯的部分；放电功率没有对应传感器，只能按电量百分比估算。充电暂停只能靠行为推断，推断出来的应用会标注 `inferred`。

有线充电的实时输入功率是在手机 USB-C 电源轨上测得的（`VQ0u × IQ0u`）。充电器标称功率是协商出来的上限，而墙上功率计还包含充电器和线缆的损耗；它们测量的是电源路径上的不同位置，因此不应期待两者数值相同。

小组件何时刷新由 iOS 决定，通常每 15 到 60 分钟一次，每个小组件都会标明数据的读取时间。实时活动只在 MiniWatts 打开时更新；进入后台后 iOS 可能不让它继续更新，读数会显示为已暂停。这两者都做不到每秒刷新一次——刷新次数由系统分配，App 说了不算。

想在别的 App 里也看到每秒变化的读数，可以在设置里打开悬浮读数：一个画中画小窗，开着的时候 MiniWatts 会一直运行，所以锁屏后也能继续记录这次充电。代价是更耗电，用完需要自己关掉。它不播放任何声音。App 声明音频播放能力有两个原因：画中画本来是视频功能；设置里默认关闭的“充电时在后台保持运行”靠播放静音来维持运行。

## 构建

Xcode 26 或更高版本，iOS 17 部署目标。配对读取使用 Rust 静态库，所以真机构建还需要 [rustup](https://rustup.rs) 和 iOS 目标；模拟器构建不需要。

```bash
rustup target add aarch64-apple-ios
./RemoteBattery/build-ios.sh                       # 首次构建或 Rust 代码有更新时运行
```

`build-ipa.sh` 会自己编译这个库：

```bash
./scripts/build-ipa.sh                             # 不签名，Releases 发布的就是这个
TEAM_ID=ABCDE12345 ./scripts/build-ipa.sh signed   # 签名，装自己的设备
```

测试不需要真机，在 Mac 上就能跑；CI 也会先跑完测试再构建：

```bash
./scripts/test.sh
```

[`CLAUDE.md`](CLAUDE.md) 是这个项目的工程笔记：沙盒具体封了哪些 API、结论是怎么验证出来的、每个传感器最后查明是什么，以及这个项目已经踩过的 Swift 6 隔离陷阱。

## 许可

Apache 2.0，见 [LICENSE](LICENSE)。读取 PMU 的方法衍生自
[ios-charging-monitor](https://github.com/gregsramblings/ios-charging-monitor)（MIT），
`BatteryCenterBridge` 有两处细节参考自 [Batsie](https://github.com/leptos-null/Batsie)。
两者都记录在 [NOTICE](NOTICE) 中，上游的 MIT 声明也逐字保留在那里。

私有 API 可能在任何一次 iOS 更新中变化或消失。

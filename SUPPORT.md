# 技术支持与使用指南 / Technical Support

- **适用产品 / Product**：驭见（YUJIAN）iOS 客户端及自托管服务端（`com.luchong.yujian`）
- **技术支持邮箱 / Support Email**：[luchong9908@163.com](mailto:luchong9908@163.com)
- **问题反馈 / Issue Tracker**：[https://github.com/edisonluc/YUJIAN/issues](https://github.com/edisonluc/YUJIAN/issues)

---

## 一、快速上手：3 步连接个人自托管服务

> **免配置体验**：首次安装打开「驭见」iOS 客户端，点击「同意并进入」即可直接在**本地演示模式**下浏览爱车展厅、行程、全景统计与常去地点洞察，无需事先部署服务器。

如需连接您自己的车辆数据看板，请按以下 3 步操作：

1. **一键部署自托管服务端**：在家用 NAS（飞牛 fnOS / 群晖 / 极空间 / 威联通）或 Linux 主机终端执行公开仓库提供的一键编排脚本（详见 [README.md](./README.md) 与 [docs/nas-deployment.md](./docs/nas-deployment.md)）。
2. **生成设备配对码**：使用浏览器打开自托管实例的车主网页版（默认 `http://<宿主机IP>:7078` 或您配置的 HTTPS 域名），完成初始化后在「设置 → iOS 客户端配对中心」生成一次性配对二维码或复制配对链接。
3. **iPhone 扫码即连**：在「驭见」iOS 客户端进入「我的 → 自托管服务」，点击「扫描网页端配对二维码」（或展开「粘贴配对链接连接」），App 将自动完成令牌兑换、离线 Apple `App Attest` 硬件密钥注册与数据同步。

## 二、常见问题排障（FAQ）

- **局域网或 Tailscale 无法连接服务端？**
  请确认 iPhone 与 NAS 处于同一局域网（或已在手机端开启 Tailscale 组网），并在 iOS「系统设置 → 隐私与安全性 → 本地网络」中允许「驭见」访问本地网络。
- **提示配对码已过期或无效？**
  车主网页版生成的一次性配对码（`yj_pair_...`）默认 5 分钟内单次有效；超时后请在网页版点击刷新重新生成二维码即可。
- **公网连接有哪些安全建议？**
  若将服务端暴露在公网，强烈建议使用一键脚本的 `--mode caddy --domain <您的域名>` 模式自动启用 HTTPS（TLS 1.2/1.3）与 `Secure` Cookie，避免在公网环境使用明文 HTTP。
- **如何断开连接并清除手机上的数据？**
  进入「我的 → 自托管服务」或「我的 → 法律信息 → 数据与合规说明」，点击「断开连接并清空缓存」，即可一键清除本机 Keychain 令牌与缓存并回到本地演示模式。

## 三、联系技术支持

如在使用、部署或配对过程中遇到任何问题，欢迎通过以下渠道联系开发者：

- **电子邮件**：[luchong9908@163.com](mailto:luchong9908@163.com)（通常在 1–2 个工作日内回复）
- **GitHub Issues**：[https://github.com/edisonluc/YUJIAN/issues](https://github.com/edisonluc/YUJIAN/issues)

---

## English Support Summary

**YUJIAN** is a 100% self-hosted vehicle telemetry companion app for iOS (`iOS 18.0+`).

- **Built-in Demo Mode**: Launch the app and tap *Agree & Continue* to explore all 5 tabs immediately with built-in sample data—no account or server required.
- **Pairing with Your Self-Hosted Server**: Deploy `yujian-server` via Docker Compose (see [README.md](./README.md)), open the built-in web console to generate a pairing QR code or `yujian://pair?...` link, and scan or paste it under **Me → Self-Hosted Server** in the iOS app.
- **Contact & Assistance**: Email **[luchong9908@163.com](mailto:luchong9908@163.com)** or open an issue at [github.com/edisonluc/YUJIAN/issues](https://github.com/edisonluc/YUJIAN/issues).

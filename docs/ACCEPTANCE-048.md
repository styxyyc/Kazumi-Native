# Android 0.4.8 直连测试

Android 14 及以上，预览版。

规则仓库在对应版本的规则下标出直连异常。点击「检测直连」后，使用当前网络向默认仓库的来源搜索固定片名“柯南”，不使用 HTTP 代理，不读取用户搜索记录。结果只在本次页面内显示。系统 VPN 或运营商网络可能影响结果。

2026 年 12 月 28 日在电脑与 Android 15 模拟器测试，14 条规则文件最终均可下载。按规则搜索并解析结果，未测试视频播放。

- 直连搜索正常 8 条，7sefun、AGE、cyfz、dalvdm、DM84、giriGiriLove、lzizy、mifun。
- 返回 HTTP 403 的有 Fantuan、mutefun、xzh、zakoway。
- moonci 域名解析异常，LMM 需要搜索验证。

修复 AGE 同域链接的 HTTPS 兼容性，以及非公网 DNS 结果导致网络线程崩溃的问题。

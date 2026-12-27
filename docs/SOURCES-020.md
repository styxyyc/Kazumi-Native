# 0.2.0 视频源配置

首页右上角齿轮 → 视频源规则。粘贴单条 JSON 或选择一个 JSON 文件，最多 262144 个字符，名称不可重复。导入默认关闭，启用前请核对规则内容和域名。仅使用可信、获准访问的来源。上移调整查询顺序，删除时会解除相关绑定，保留其他来源与进度。

在详情页点「选源 → 规则搜源与线路管理」。可改关键词，指定规则或搜全部。选择作品，输入本季目标集号，点对应的来源集。比如输入 13 再点来源第 1 集，来源第 3 集将补到本季第 15 集，空缺不补，已有来源的其他集不覆盖。当前集可以同时绑定本地文件、直链和多条规则线路。停用后相应候选暂时隐藏。规则更新需删除重导，建议保留原文件。

开启「无绑定时自动搜源」会向已启用的网络来源发送公开片名。仅有一个规范化片名或原名命中且目标集号唯一时自动播放，重名、缺号、多线路歧义转为手选。未启用时仍可手动搜索。播放时重新解析，首帧成功后记忆首选，起播失败尝试其他已绑定来源。播放中断流不自动切换。竖屏播放器下方的「播放诊断」提供候选、状态、首帧与位置，不输出完整地址。

## 本地索引

以下为结构示例，域名无实际内容。改成你有权访问的 HTTPS 直链和目录中的作品名后导入。索引不需要搜索服务器，播放时仍需联网。本地索引直接保存提供的链接，请勿填入凭据、临时签名或私人令牌。

```json
{
  "name": "我的视频库",
  "library": [{
    "title": "作品名",
    "roads": "主线$$$备用",
    "episodes": "1$https://media.example.org/01.mp4#2$https://media.example.org/02.mp4$$$1$https://backup.example.org/01.mp4"
  }]
}
```

## Kazumi API 10 支持范围

```json
{
  "name": "自有目录",
  "api": "10",
  "searchMode": "api",
  "chapterMode": "api",
  "useWebview": false,
  "searchApiConfig": {
    "request": {"method":"GET","url":"https://catalog.example.org/search","query":{"q":"@keyword"}},
    "listPath":"$.items[*]", "namePath":"$.title", "sourcePath":"$.id"
  },
  "chapterApiConfig": {
    "request": {"method":"GET","url":"https://catalog.example.org/detail","query":{"id":"@source"}},
    "format":"delimited", "roadNamesPath":"$.names", "roadEpisodesPath":"$.urls",
    "roadSeparator":"$$$", "episodeSeparator":"#", "fieldSeparator":"$"
  }
}
```

搜索返回示例 `{"items":[{"title":"作品名","id":"a"}]}`。分集返回示例 `{"names":"主线","urls":"1$https://media.example.org/01.mp4"}`。两个请求必须同主机、HTTPS GET，变量在 query 中各出现一次。支持点路径、数字下标和列表结尾 [*]。仅支持 Accept 与 Referer 请求头，规则请求不自动跟随重定向，单次响应上限 2 MiB。将 useWebview 设为 true 时仅解析静态 video 或其 source 的 src，不运行页面脚本。媒体由 Media3 独立请求。未支持 POST、XPath、登录、验证码及 DRM。

资料代理只作用于 Bangumi 目录 API，填写 HTTP 代理主机与端口，留空恢复系统设置。封面、规则与播放器仍按系统网络访问。

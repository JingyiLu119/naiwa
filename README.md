# 奶蛙换装

发一张短袖照片，说「给奶蛙穿上这件，放到我的桌面上」。Skill 会制作试穿图，在本机打开一只可拖动、会轻微晃动的奶蛙。桌宠自己运行，下次换装会更新同一只奶蛙。右键点它即可退出。

## WorkBuddy

第一次下载下面的 ZIP。在 WorkBuddy 打开「专家·技能·连接器 → 技能 → 添加技能 → 上传技能」，选择下载的原始 ZIP，一次导入即可。使用本机桌面任务，这样奶蛙会出现在你的电脑上。

[下载 WorkBuddy 技能包](https://raw.githubusercontent.com/JingyiLu119/naiwa/main/dist/naiwa-wardrobe-workbuddy.zip) · [WorkBuddy 官方安装说明](https://www.codebuddy.cn/docs/workbuddy/From-Beginner-to-Expert-Guide/Function-Description/Skills-Market)

## Codex

把这句话发到本机 Codex 对话框：

```text
请从 https://github.com/JingyiLu119/naiwa/tree/main/skills/naiwa-wardrobe 安装奶蛙换装 Skill。如果已安装旧版，请更新到最新版。
```

## 试穿

上传一张短袖的正面照，再说：

> 给奶蛙穿上这件，放到我的桌面上。

衣领、袖口和胸前图案清楚的照片最适合这只侧身奶蛙。两只手会保留在衣服前面。如果只想得到图片，可以说「只给我试穿预览」。

[下载示例短袖](examples/blue-shirt.jpg)

![奶蛙穿上示例短袖](examples/try-on.png)

## 桌宠如何运行

- **Windows** 用系统自带的 Windows PowerShell 和 WPF 打开透明置顶窗口。**macOS** 用系统自带的 JXA 和 AppKit 显示奶蛙。两者都支持移动和退出，无需安装 Codex 或单独的桌宠程序。
- 每次换装只要一张短袖图。图片在本机 CPU 上处理，用到助手自己的识图额度，无需生图 API Key。首次如果缺少 Python 和 Pillow，Skill 会自动准备轻量依赖。请按本机提示确认必要的下载、桌宠文件写入或打开窗口。
- 想重新打开上次的造型，可以双击助手返回的 `Naiwa.app`（Mac）或 `Start-Naiwa.cmd`（Windows）。任务运行在云电脑时，可让助手导出对应平台的桌宠文件夹，下载解压后本机双击启动。

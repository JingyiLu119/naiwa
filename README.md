# 奶蛙换装

发一张短袖照片，说「给奶蛙穿上这件，放到我的桌面上」。Skill 会制作试穿图，在本机打开一只可拖动、会轻微晃动的奶蛙。桌宠自己运行，下次换装会更新同一只奶蛙。右键点它即可退出。

## WorkBuddy

第一次下载下面的 ZIP。在 WorkBuddy 打开「专家·技能·连接器 → 技能 → 添加技能 → 上传技能」，选择下载的原始 ZIP，一次导入即可。使用本机桌面任务，这样奶蛙会出现在你的电脑上。

[下载 WorkBuddy 技能包](https://raw.githubusercontent.com/JingyiLu119/naiwa/main/dist/naiwa-wardrobe-workbuddy.zip) · [WorkBuddy 官方安装说明](https://www.codebuddy.cn/docs/workbuddy/From-Beginner-to-Expert-Guide/Function-Description/Skills-Market)

## Codex

在本机 Codex 对话框粘贴下面这句话。

```text
请从 https://github.com/JingyiLu119/naiwa/tree/main/skills/naiwa-wardrobe 安装奶蛙换装 Skill。如果已安装旧版，请更新到最新版。
```

## 试穿

上传一张短袖的正面照，再发这句话。

> 给奶蛙穿上这件，放到我的桌面上。

衣领、袖口和胸前图案清楚的照片最适合这只侧身奶蛙。两只手会保留在衣服前面。如果只想得到图片，可以说「只给我试穿预览」。

[下载示例短袖](examples/blue-shirt.jpg)

![奶蛙穿上示例短袖](examples/try-on.png)

## 自动换装

**Mac** 用一个常驻的原生 App 显示奶蛙。本机 Codex 或 WorkBuddy 收到新的短袖照片后，Skill 会为衣服生成试穿图和捧腹笑动画，在原窗口里换装，同时将完整的穿搭文件和透明 PNG 存进衣橱。衣橱属于当前系统账户。Mac 的文件夹在 `~/Library/Application Support/NaiwaWardrobe/Live/Outfits`。第一次运行时会准备播放器。拖动过的奶蛙会留在原处。退出再打开会穿着上次的衣服。

**在远程对话里**可以让助手返回一个 `.naiwa` 穿搭文件。打开文件后，穿搭会存进这台 Mac 的衣橱。右键点奶蛙，选「打开穿搭…」，就能在衣橱文件夹中选择以前的奶蛙形象再穿一次。首次升级到 6.0 时，请先从奶蛙的右键菜单退出旧桌宠，再打开新版。[下载 Mac 衣橱播放器](https://raw.githubusercontent.com/JingyiLu119/naiwa/main/skills/naiwa-wardrobe/scripts/viewer/naiwa-mac-app.zip)

**Windows** 换装时会将整套 `.naiwa` 和透明 PNG 自动存入当前 Windows 账户的 `%LOCALAPPDATA%\NaiwaWardrobe\Outfits`，并通过系统自带的 Windows PowerShell 和 WPF 在同一个窗口里更新试穿图。Windows 版可通过 `Start-Naiwa.cmd` 重新打开。

衣服在本机 CPU 上处理，识图使用助手自身的额度。首次若缺少 Python 或 Pillow，Skill 会在用户缓存中准备依赖。整个过程无需生图 API Key。

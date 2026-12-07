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

**在远程对话里给 Mac 换装**需要先连接一次。每位用户选择一个自己的公开 GitHub 项目，或一个已向其对话助手授予写权限的公开项目。如果是新建的项目，创建时勾选「添加 README」，让项目先有一次提交。每人单独配对。GitHub 保存加密的穿搭和清单，衣名、图片和配对密钥不会随投递公开；密文的大小、提交时间和历史可见。

1. 先从旧版奶蛙右键菜单退出，打开 7.0 或更新的衣橱播放器。它会沿用这台 Mac 上已有的衣橱。[下载 Mac 衣橱播放器](https://raw.githubusercontent.com/JingyiLu119/naiwa/main/skills/naiwa-wardrobe/scripts/viewer/naiwa-mac-app.zip)
2. 在装有最新版 Skill、可以写入该项目的对话中说「把我的 Mac 衣橱与 `用户名/项目名` 配对，以后新穿搭自动送过去」。助手会生成一个仅供你使用的 `.naiwapair` 文件。请在 Mac 上打开一次，也可以从奶蛙菜单选「连接对话衣橱…」打开它。首次打开空衣橱时，直接在「打开奶蛙穿搭或连接衣橱」窗口选这份文件。配对后，菜单栏的「奶蛙」会等待第一件穿搭。这个文件含有密钥，请私下保存。
3. 以后在能读取这份配对资料的对话中发衣服，说「给奶蛙穿上这件」。助手投递后，联网运行的奶蛙会自动入柜并换装。桌宠退出期间收到的衣服会在下次打开后补收。右键选「打开穿搭…」可找回以前的衣服，选「立即收取穿搭」可主动检查。

只想偶尔传一件时，也可以让助手导出 `.naiwa` 文件，在 Mac 打开即可入柜。

**Windows** 换装时会将整套 `.naiwa` 和透明 PNG 自动存入当前 Windows 账户的 `%LOCALAPPDATA%\NaiwaWardrobe\Outfits`，并通过系统自带的 Windows PowerShell 和 WPF 在同一个窗口里更新试穿图。Windows 版可通过 `Start-Naiwa.cmd` 重新打开。

衣服在本机 CPU 上处理，识图使用助手自身的额度。首次若缺少 Python 或 Pillow，Skill 会在用户缓存中准备依赖。整个过程无需生图 API Key。

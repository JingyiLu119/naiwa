# 奶蛙换装

奇迹蛙蛙功能已上线！谁不想要一只日常陪伴自己且能搭配换装的奶蛙桌宠呢？项目支持用户自己上传衣服参考实现奶蛙换装。快来定制你的专属奶蛙吧！

## 初始衣橱

第一次打开奶蛙，就能试穿这三套。点击下方图片可以查看穿搭原图，点击衣名可以下载带动画的穿搭文件。

| 蓝色短袖 | 哪吒装 | 小黑裙 |
| :---: | :---: | :---: |
| <a href="examples/try-on.png"><img src="examples/try-on.png" width="128" alt="奶蛙穿蓝色短袖"></a> | <a href="examples/nezha.png"><img src="examples/nezha.png" width="128" alt="奶蛙穿哪吒红马甲和火焰裤"></a> | <a href="examples/black-dress.png"><img src="examples/black-dress.png" width="128" alt="奶蛙穿黑色方领短裙"></a> |
| [蓝色短袖](https://raw.githubusercontent.com/JingyiLu119/naiwa/main/skills/naiwa-wardrobe/scripts/starter-outfits/blue-shirt.naiwa) | [哪吒装](https://raw.githubusercontent.com/JingyiLu119/naiwa/main/skills/naiwa-wardrobe/scripts/starter-outfits/nezha.naiwa) | [小黑裙](https://raw.githubusercontent.com/JingyiLu119/naiwa/main/skills/naiwa-wardrobe/scripts/starter-outfits/black-dress.naiwa) |

在本机 WorkBuddy 或 Codex 装好 Skill 后，直接说 **「打开奶蛙」**，或 **「给奶蛙穿上哪吒装」**。这三套已放进衣橱，右键奶蛙选「打开穿搭…」也能挑选。已有衣橱会补齐示例，并保留原先选中的衣服。

## Windows 上用 WorkBuddy 换装

**在自己的 Windows 电脑上导入一次技能，以后每次发一张新的短袖照片，奶蛙就会换上它，穿搭也会自动存进这台电脑的衣橱。本机换装无需配对。**

1. 下载 [WorkBuddy 技能包](https://raw.githubusercontent.com/JingyiLu119/naiwa/main/dist/naiwa-wardrobe-workbuddy.zip)。如果你已经用 GitHub 的 **Code → Download ZIP** 下载了整个项目，解压外层压缩包，在 `dist` 文件夹里找到 `naiwa-wardrobe-workbuddy.zip`。保留这个内层 ZIP，下一步直接选它。
2. 打开 WorkBuddy 桌面端，在左侧依次选择 **专家·技能·连接器 → 技能 → 添加技能 → 上传技能**，选中刚才的 `naiwa-wardrobe-workbuddy.zip`。之后换装都用这个已安装的技能。[WorkBuddy 官方安装说明](https://www.codebuddy.cn/docs/workbuddy/From-Beginner-to-Expert-Guide/Function-Description/Skills-Market)
3. 新建一个在**本机**运行的任务，上传一张短袖正面照，说 **「给奶蛙穿上这件，放到我的桌面上。」** 奶蛙形象已内置。第一次会打开悬浮桌宠，以后再发衣服，同一只奶蛙会更新穿搭。

每套穿搭都会保存为一个 `.naiwa` 文件和一张透明 PNG。首次换装后，按 **Win + R**，粘贴下面对应的路径，再按回车。

| 想做什么 | 粘贴的路径 |
| --- | --- |
| 打开衣橱，查看已保存的穿搭和图片 | `%LOCALAPPDATA%\NaiwaWardrobe\Outfits` |
| 退出桌宠后，重新叫出奶蛙 | `%LOCALAPPDATA%\NaiwaWardrobe\Naiwa-Desktop-Pet\Start-Naiwa.cmd` |

macOS 上使用 WorkBuddy 也可以按上面三步导入技能并在本机换装。Mac 衣橱的位置见下方「Mac 衣橱」。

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

## Mac 衣橱

在 Mac 上也可以直接下载含三套穿搭的桌宠，解压后打开 `Naiwa.app`。新衣橱默认穿蓝色短袖。公开版采用临时签名，尚未经 Apple 公证。[下载含初始衣橱的 Mac 桌宠](https://raw.githubusercontent.com/JingyiLu119/naiwa/main/dist/naiwa-mac-starter.zip)

**Mac** 用一个常驻的原生 App 显示奶蛙。本机 Codex 或 WorkBuddy 收到新的短袖照片后，Skill 会为衣服生成试穿图和捧腹笑动画，在原窗口里换装，同时将完整的穿搭文件和透明 PNG 存进衣橱。衣橱属于当前系统账户。Mac 的文件夹在 `~/Library/Application Support/NaiwaWardrobe/Live/Outfits`。第一次运行时会准备播放器。拖动过的奶蛙会留在原处。退出再打开会穿着上次的衣服。

### 从远程对话发送到 Mac（可选）

在远程对话中生成穿搭、让另一台 Mac 自动收取时，需要先连接一次。每位用户选择一个自己的公开 GitHub 项目，或一个已向其对话助手授予写权限的公开项目。如果是新建的项目，创建时勾选「添加 README」，让项目先有一次提交。每人单独配对。GitHub 保存加密的穿搭和清单，衣名、图片和配对密钥不会随投递公开；密文的大小、提交时间和历史可见。

1. 先从旧版奶蛙右键菜单退出，打开 7.0 或更新的衣橱播放器。它会沿用这台 Mac 上已有的衣橱。[下载 Mac 衣橱播放器](https://raw.githubusercontent.com/JingyiLu119/naiwa/main/dist/naiwa-mac-starter.zip)
2. 在装有最新版 Skill、可以写入该项目的对话中说「把我的 Mac 衣橱与 `用户名/项目名` 配对，以后新穿搭自动送过去」。助手会生成一个仅供你使用的 `.naiwapair` 文件。请在 Mac 上打开一次，也可以从奶蛙菜单选「连接对话衣橱…」打开它。这个文件含有密钥，请私下保存。
3. 以后在能读取这份配对资料的对话中发衣服，说「给奶蛙穿上这件」。助手投递后，联网运行的奶蛙会自动入柜并换装。桌宠退出期间收到的衣服会在下次打开后补收。右键选「打开穿搭…」可找回以前的衣服，选「立即收取穿搭」可主动检查。

只想偶尔传一件时，也可以让助手导出 `.naiwa` 文件，在 Mac 打开即可入柜。

## 运行环境

衣服在本机 CPU 上处理，识图使用助手自身的额度。首次若缺少 Python 或 Pillow，Skill 会在用户缓存中准备依赖。整个过程无需生图 API Key。

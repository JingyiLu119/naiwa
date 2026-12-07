---
name: naiwa-wardrobe
description: 用户只发一张短袖上衣照片，说“给奶蛙穿上这件”“奶蛙换装”或“试穿”，即用内置的侧身奶蛙底图在 macOS 或 Windows 本机生成试穿图，自动将穿搭和形象图存入当前用户的衣橱，并打开独立悬浮桌宠；在 Mac 的同一只奶蛙上自动换装并保留悬停大笑，支持配对远程对话衣橱，后续穿搭可自动送达 Mac，也可打开 .naiwa 穿搭文件。支持“打开奶蛙”、直接试穿初始衣橱的蓝色短袖、哪吒装和小黑裙。适用于 WorkBuddy 和 Codex。Use for one-photo Naiwa frog shirt try-on.
---

# 奶蛙换装

Accept **one garment photo** and a brief prompt. Use the included `assets/naiwa-side.png` (the author's left-facing frog) and `assets/naiwa-side.json` (its fitted body, sleeve and hands). A first-time user needs only the shirt. Never ask them for the frog, its coordinates, a style description, or a separate app. Never reconstruct the character or fetch a substitute. If a bundled asset is missing, refresh the installation from its source.

## Choose the user's wardrobe

For setup, connection, disconnection or delivery troubleshooting, use `references/remote-wardrobe.md`. Setting up sync or publishing the feature does not authorize delivery of an old outfit. For a new try-on, use the current user's local wardrobe when running on their desktop. In a remote task, check for that user's active private pairing before choosing a delivery route. If paired, deliver the new final outfit as part of the same request. An explicit preview-only or file-only request takes precedence.

## Open the starter wardrobe or wear a saved example

When the wearer asks to open the pet or try one of the three supplied looks, no clothing attachment is needed. On their own Mac, run `wardrobe.py --start`. On their own Windows desktop, run `desktop_pet.py --start`. The first start opens the blue shirt. An existing wearer keeps their selected outfit. To switch a local pet to a named starter, use the same platform's script with `--wear PATH` and the outfit from `scripts/starter-outfits/`. The blue shirt is `blue-shirt.naiwa`, the Nezha red vest is `nezha.naiwa`, and the little black dress is `black-dress.naiwa`. Each includes its original animation. These starters also appear when the wearer first requests a custom fit. On a remote task, offer the ready-made file or use an active authorized pairing for a requested named outfit.

## Identify the garment

1. Resolve the supplied attachment to its original local file using the host’s attachment facilities. If the host exposes a thumbnail only and cannot export it, ask the user to drop **that clothing file** into the active project. Support a short-sleeved top photographed from the front on a flat surface or clearly visible on a person. Choose the main garment unless the prompt names another one. Use PNG, JPEG or another format decodable by the available Pillow build. Explain if the garment is too obscured to identify. A dress, open coat, hat or hood falls outside this version.
2. Make a new output folder in the active project. Run `guide.py --garment SHIRT --output WORK/measure.png` and inspect the measured reference. The normalized coordinates below run from 0 to 1 on the EXIF-upright garment photo, x from the left, y from the top. Ignore the outer ruler margins. Perform the annotation yourself.
3. Write a UTF-8 JSON file `WORK/source.json` containing only the top-level key `source`. Its value has two keys:
   - `panel` is a dictionary of ten `[x,y]` landmarks outlining the **front torso** of the shirt. In clockwise screen order use `top_left`, `neck_left`, `neck_dip`, `neck_right`, `top_right`, `side_right`, `hem_right`, `hem_center`, `hem_left`, `side_left`. Put the top corners at the shoulder seams, the neck points on the left, bottom and right edges of the collar opening, the side points below the sleeves, and the last three hem points on the fabric edge. Keep the printed design inside the torso patch. Sample just inside the cloth edge to avoid skin, hangers and background.
   - `sleeve` is a quadrilateral covering cloth on one short sleeve. Use four distinct points in clockwise screen order: upper left, upper right, lower right, lower left. Fit the skew to the actual fabric. Screen left/right never depend on which way a person in the source photo is facing. Do not mirror readable prints.

## Render and save to the user’s wardrobe

On a local Mac or Windows task, run `dress.py --garment SHIRT --layout WORK/source.json --name NAME` as the normal action after reading the photo. Give the outfit a short descriptive name. This one command fits the shirt, saves the .naiwa and original transparent PNG in the current OS user’s wardrobe, and refreshes the pet. Keep the returned `collection_file` and `preview_file` paths and inspect the portrait. Report the actual saved location; report a visible pet only when the publisher acknowledges it. No folder selection or drag-and-drop is part of local generation.

Use `dress.py --garment SHIRT --layout WORK/source.json --output WORK/try-on.png` for an explicit preview, a fitting iteration, or a remote export. Check the face, hands, neckline and design. If you staged a portrait for fitting, apply the final result with the platform command below exactly once. An image-only export does not add an item to the wearer’s local wardrobe.

## Apply the outfit

For ordinary requests, show the dressed desktop pet automatically. Keep the full uncropped transparent try-on PNG.

- **Local Mac (WorkBuddy or Codex).** Run `wardrobe.py --image WORK/try-on.png --name NAME`. For every completed try-on, including custom fittings, apply the finished transparent image immediately in the local Mac session. Use the finished animation directory via `--frames` when present. This automatically stores the .naiwa document and the exact PNG preview in the user’s existing wardrobe and displays the outfit. The running Mac pet puts on the outfit in its current window. The native player is installed on first use if necessary. Read the returned JSON. Report the outfit as visible only for `status=visible`, which includes an acknowledgment from the Mac window. For `unconfirmed`, return the saved outfit location and the reported error if present. Relay any returned upgrade note.
- **Remote chat for a Mac user.** Export a finished outfit with `wardrobe.py --image WORK/try-on.png --name NAME --export WORK/Outfit.naiwa` (add `--frames DIRECTORY` for custom animation). For an active pairing, follow `references/remote-wardrobe.md` to send that exact file immediately. Report the sender's actual delivery status. If unpaired, offer the one-time connection and make the outfit file available for opening in the Mac player. An open Mac receives paired outfits into its Outfits folder alongside their transparent PNGs. The right-click menu “打开穿搭…” lets the wearer switch back to an earlier outfit.
- **Local Windows.** Run `desktop_pet.py --image WORK/try-on.png --name NAME`. It saves the complete wearable and its original PNG to this Windows user’s Outfits folder, then refreshes the current pet. Supply `--frames DIRECTORY` for a finished custom sequence. Report visibility only after the viewer returns `status=visible`; return the existing launcher for reopening. For a first portable Windows export from another host, run `desktop_pet.py --image WORK/try-on.png --platform windows --output-root WORK --no-launch` and return the complete folder as a ZIP.
- **Preview only.** Return the try-on PNG when explicitly requested. For a deliberately custom pose, pass `--static` to wardrobe.py to use the Mac wardrobe without hover frames. The default animated pose uses the bundled original.

Run the scripts through the launchers below when necessary. For each subsequent clothing request, use the same local account and default wardrobe location. Keep the wardrobe private to this user. Return a new app only when the user explicitly asks for a new player or needs the one-time installation.

Keep original geometry for each new outfit. If the user explicitly wants **Codex's own Pets selector**, the optional legacy `pack_pet.py --image WORK/try-on.png --name NAME --output-root PETROOT` exports its sprite sheet. This is opt-in only. If the user explicitly wants a different character image or pose, the renderer also accepts `--pet CHARACTER` with a full custom layout. This optional authoring route is separate from the one-photo default.

## Run the local tools

Execute in the environment containing the attachment. Use its Python with Pillow when available. Otherwise let the bundled launcher provision lightweight dependencies in the user cache. Resolve the Skill path and pass paths as separate arguments. Do not call an image API, start a cloud service, install ComfyUI or download model weights.

- macOS: `bash scripts/runner-macos.sh dress.py ...` (also for `guide.py`, `wardrobe.py` and `desktop_pet.py`).
- Windows: from the Skill directory run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/runner-windows.ps1 dress.py ...`.
- Linux/developer testing: use the environment's Python with Pillow.

If the platform requests its usual confirmation for an initial download or local pet-folder write, allow that flow. Keep user attachments and work products out of the installed Skill.

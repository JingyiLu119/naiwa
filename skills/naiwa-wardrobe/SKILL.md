---
name: naiwa-wardrobe
description: 用户只发一张短袖上衣照片，说“给奶蛙穿上这件”“奶蛙换装”或“试穿”，即用内置的侧身奶蛙底图在 macOS 或 Windows 本机生成试穿 PNG，并自动打开独立悬浮桌宠；适用于 WorkBuddy 和 Codex。Use for one-photo Naiwa frog shirt try-on.
---

# 奶蛙换装

Accept **one garment photo** and a brief prompt. Use the included `assets/naiwa-side.png` (the author's left-facing frog) and `assets/naiwa-side.json` (its fitted body, sleeve and hands). A first-time user needs only the shirt. Never ask them for the frog, its coordinates, a style description, or a separate app. Never reconstruct the character or fetch a substitute. If a bundled asset is missing, refresh the installation from its source.

## Identify the garment

1. Resolve the supplied attachment to its original local file using the host’s attachment facilities. If the host exposes a thumbnail only and cannot export it, ask the user to drop **that clothing file** into the active project. Support a short-sleeved top photographed from the front on a flat surface or clearly visible on a person. Choose the main garment unless the prompt names another one. Use PNG, JPEG or another format decodable by the available Pillow build. Explain if the garment is too obscured to identify. A dress, open coat, hat or hood falls outside this version.
2. Make a new output folder in the active project. Run `guide.py --garment SHIRT --output WORK/measure.png` and inspect the measured reference. The normalized coordinates below run from 0 to 1 on the EXIF-upright garment photo, x from the left, y from the top. Ignore the outer ruler margins. Perform the annotation yourself.
3. Write a UTF-8 JSON file `WORK/source.json` containing only the top-level key `source`. Its value has two keys:
   - `panel` is a dictionary of ten `[x,y]` landmarks outlining the **front torso** of the shirt. In clockwise screen order use `top_left`, `neck_left`, `neck_dip`, `neck_right`, `top_right`, `side_right`, `hem_right`, `hem_center`, `hem_left`, `side_left`. Put the top corners at the shoulder seams, the neck points on the left, bottom and right edges of the collar opening, the side points below the sleeves, and the last three hem points on the fabric edge. Keep the printed design inside the torso patch. Sample just inside the cloth edge to avoid skin, hangers and background.
   - `sleeve` is a quadrilateral covering cloth on one short sleeve. Use four distinct points in clockwise screen order: upper left, upper right, lower right, lower left. Fit the skew to the actual fabric. Screen left/right never depend on which way a person in the source photo is facing. Do not mirror readable prints.

## Render and return

Run `dress.py --garment SHIRT --layout WORK/source.json --output WORK/try-on.png`. The renderer reads the built-in pose automatically. Inspect the preview. Check the frog's side face, eyes and hands, the neckline, and whether the reference pattern and hem were retained. If background or skin comes through, adjust the source points and rerender. A large chest design can be partly occluded by the hands folded across the belly. Preserve that overlap and mention it if it matters to the user.

By default, show a **standalone desktop pet**. This works in a local WorkBuddy task or a local Codex task on Windows or macOS. Ordinary requests such as “给奶蛙穿上这件” include showing it on the desktop. In the same turn, run:

```text
desktop_pet.py --image WORK/try-on.png --name "奶蛙·衣服简称"
```

Invoke it through the same Python or bundled launcher as the fitting script. This creates a standalone native viewer in the user's application-data folder; on a subsequent run it switches the outfit in the existing window. The viewer can be dragged and closed by right-click. It can be reopened later using the returned launcher. The desktop app itself uses built-in OS facilities. Do not open the assistant's Pets settings or require a built-in pet picker for this workflow.

Read the final JSON. Say that the frog appeared or changed clothes **only** when `status` is `visible`, which requires a fresh acknowledgment from the GUI. Return the PNG and the launcher location. If `unconfirmed`, the files were prepared. Check the returned directory's `viewer.log` and, on Windows, `viewer-error.txt` for an actionable error, report that desktop display was unconfirmed, and give the launcher. Avoid starting duplicate pets in a loop. Honor normal host approvals for launching a local app. On a cloud computer or a remote shell, explicitly export with `--platform windows|macos --output-root WORK --no-launch` for the user's OS and return the complete generated folder (zip it for transfer, preserving Mac executable permissions). A window on a cloud desktop is distinct from a window on the user's screen. For a preview-only request, return just the image.

Keep original geometry for each new outfit. If the user explicitly wants **Codex's own Pets selector**, the optional legacy `pack_pet.py --image WORK/try-on.png --name NAME --output-root PETROOT` exports its sprite sheet. This is opt-in only. If the user explicitly wants a different character image or pose, the renderer also accepts `--pet CHARACTER` with a full custom layout. This optional authoring route is separate from the one-photo default.

## Run the local tools

Execute in the environment containing the attachment. Use its Python with Pillow when available. Otherwise let the bundled launcher provision lightweight dependencies in the user cache. Resolve the Skill path and pass paths as separate arguments. Do not call an image API, start a cloud service, install ComfyUI or download model weights.

- macOS: `bash scripts/runner-macos.sh dress.py ...` (also for `guide.py` and `desktop_pet.py`).
- Windows: from the Skill directory run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/runner-windows.ps1 dress.py ...`.
- Linux/developer testing: use the environment's Python with Pillow.

If the platform requests its usual confirmation for an initial download or local pet-folder write, allow that flow. Keep user attachments and work products out of the installed Skill.

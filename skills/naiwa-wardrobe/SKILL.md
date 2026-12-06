---
name: naiwa-wardrobe
description: 给侧面站姿的奶蛙换上参考照片中的短袖上衣，保留角色的侧脸、肚子和近侧手臂，输出试穿 PNG 和 Codex 桌宠。适用于用户上传奶蛙全身图和上衣图，说“给奶蛙换上这件”“奶蛙穿同款”等。Use for side-profile Naiwa T-shirt transfer in either facing direction.
---

# 奶蛙换装

Treat the first attachment as the character and the second as the shirt unless the user specifies otherwise. Complete the fitting and present the result in this turn. The user supplies pictures, not coordinates or terminal commands. Use Codex vision to interpret the images and the bundled CPU renderer to transfer real garment pixels. Use the original character and original facing direction each time. A plain “穿上这件” implies returning the image and preparing the desktop pet when a local destination is available. If the user only wants a preview, skip pet installation.

## Read the two references

1. Obtain the original local image files via the host attachment interface or use the supplied local paths. When the host only shows a visual thumbnail, use its attachment export if available; if it exposes no file bytes at all, ask the user to add the two originals to the current project. Resolve relative paths before invoking scripts. Never reconstruct a supplied character, download a substitute, or pass either image to a third-party service.
2. Check that the character is a standing profile or near-profile, head and torso visible, facing left or right. A back view and a torso completely hidden by the head are unsuitable. Pick the clearly identified single short-sleeve top from a flat lay or clearly visible, front-facing worn shirt. Ask for a clearer photo only if a missing part makes the fitting unusable. For a dress, open coat, elaborate hood or back print, explain that the first release supports visible front panels of short-sleeve tops.
3. Work in a fresh output directory in the active project. When needed, run `guide.py --pet PET --garment TOP --output WORK/measure.png` and inspect the two upright images with rulers. Coordinates below are fractions of the full EXIF-upright picture, x from the left, y from the top. The white margins and ruler labels in the guide are outside the original picture. The shirt image and character image each have their own coordinate system.

## Fit the shirt

Write a private UTF-8 `layout.json` in the work directory. Use this structure, replacing every descriptive value with coordinates measured on the actual pictures.

```text
facing       "left" or "right" (direction the frog's face points)
source       { "panel": { ...ten named points... }, "sleeve": [TL, TR, BR, BL] }
target       { "panel": { ...ten named points... }, "sleeve": [TL, TR, BR, BL] }
pet_outline  [point, ...] for opaque backgrounds; optional for a proper transparent cutout
foreground   [ [point, ...], ... ] polygons for visible hand, forearm or lower face that overlaps the garment
```

- Each point is `[x,y]` with values between 0 and 1. For both panel dictionaries use these keys in visual order: `top_left`, `neck_left`, `neck_dip`, `neck_right`, `top_right`, `side_right`, `hem_right`, `hem_center`, `hem_left`, `side_left`. Left and right are always **screen** directions, including for a left-facing pet. Keep the outline simple, with distinct points and left-to-right order across the neck. Place the hem center on the lower hem contour.
- On the source, trace the garment's front torso from shoulder to hem, including the design, excluding the sleeves, hanger, skin and background. Put the three neck points at the fabric edges around the neck opening. Put the side points at the underarm or mid-side. For the sleeve quadrilateral take fabric from the appropriate reference sleeve.
- On the target, put the collar immediately below the jaw; fit the near side of the torso between belly and back, above the legs and feet. Follow the eye outline, mouth, cheeks and markings seen in the actual Naiwa reference; keep them visible. Bias the neck and chest design toward the front of the chest without mirroring the print. Place the sole visible sleeve between the near shoulder and the hand. Apply the four sleeve points clockwise, top left to bottom left via the right edge, in *both* pictures. Use a skewed shape to follow the arm. Keep the hand visible with the foreground mask. Protect any part of the jaw that would otherwise be covered. The far sleeve is hidden in the side view.
- Opaque character photos need a close `pet_outline`. Trace the actual character boundary including protruding eyes, fingers and toes wherever visible in the reference. Use more points along rounded cheeks, the mouth contour and narrow gaps between limbs. A PNG with opaque alpha still needs an outline. Use the original alpha for already cut-out artwork. Keep protected foreground polygons tight so they do not erase the design.

Run `dress.py --pet PET --garment TOP --layout WORK/layout.json --output WORK/try-on.png`. Open the transparent output and compare it with both inputs. Check that the face and feet survive, the belly wears the shirt, one sleeve meets the near hand, the print is upright, and background or mannequin skin has not transferred. If there is a placement error, adjust the affected points and render again. A user should never have to label points. Be clear if an obscured detail cannot be transferred.

## Display the new outfit

Use `pack_pet.py --image WORK/try-on.png --name "奶蛙·衣服简称" --output-root PETROOT`. On the user's local desktop, PETROOT is `pets` under the configured `CODEX_HOME`, or `~/.codex/pets` by default. Use a workspace output directory instead if the host is remote or the user wants to export only. This preserves existing outfits. Return the preview image or a clickable PNG and the new pet name. Where desktop selection is manual, say “设置 → Pets → Refresh，然后选择这个造型。” Describe the animations as sprite movement (sway, hop, tilt). Never report installation on another machine for a workspace export.

## Execute without user setup

Run in the environment with the actual attachments. If the host supplies a Python interpreter with Pillow, run the scripts directly using that interpreter. Otherwise use the launchers below from the installed Skill directory. Pass paths as distinct arguments, including paths containing spaces. They set up needed lightweight dependencies when necessary. No image-generation API, model download, ComfyUI or graphics card is used. If network policy blocks the first dependency download, report that specific issue rather than switching to a cloud renderer.

- macOS: `bash scripts/runner-macos.sh dress.py ...` (same pattern for `guide.py` and `pack_pet.py`).
- Windows PowerShell: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/runner-windows.ps1 dress.py ...` from the Skill directory.
- Local Linux/developer testing: use the environment’s Python with Pillow. Never include the user’s references or the layout in the installed Skill itself.

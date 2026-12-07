# Connect a remote conversation to one Mac wardrobe

## First connection

A pair belongs to the user who requests it. Ask for their chosen public GitHub repository if unknown. The sender needs write access to it. Never assume that access to the public Skill project grants other users an inbox. Confirm that this repository is public and writable with the host's connected GitHub account. The connector needs an existing commit on its default branch. When the user selects a new repository, initializing it with a README suffices. For a terminal-only Git host, check public visibility without credentials and use that user's configured Git credentials for delivery. Explain once that encrypted garments stay in the public repository history with visible timing and sizes. Pair only at the user's request. A feature release by itself does not pair anyone.

Look for `Naiwa-Remote-Wardrobe.naiwapair` in the current user's **private** durable files (in ChatGPT use the user's personal file library), or the user's explicitly configured private local pairing file. Materialize it privately without displaying its contents. Reuse an existing pair for the requested repository. Ask which destination to use if several match. Replace an existing destination only when the user requests a switch. Never commit pairing data to a repository, put it in a shared folder, include it in the Skill, or share it with other wearers.

For a new pairing, run the following with a private destination. The assistant executes the command. Save the result with its exact name in the user's private durable files and return it privately to that user. Where the host cannot persist the pair, explain that future chats need private access to this file. If the host cannot deliver the secret file privately, stop before creating a delivery channel.

```sh
python3 scripts/wardrobe_sync.py pair --repository OWNER/REPO --output PRIVATE/Naiwa-Remote-Wardrobe.naiwapair
```

Have the wearer quit an older player once and open the [Mac v7+ player](https://raw.githubusercontent.com/JingyiLu119/naiwa/main/skills/naiwa-wardrobe/scripts/viewer/naiwa-mac-app.zip). Open the private `.naiwapair` on the Mac once using Finder or the player's “连接对话衣橱…” command. On first launch with an empty wardrobe, select the private file directly in the “打开奶蛙穿搭或连接衣橱” chooser. Once paired, the “奶蛙” menu bar item remains available while waiting for the first garment. A pairing file issued by the sender is not an acknowledgment from the Mac. Pairing sends no garments. Only send older outfits if the user explicitly asks for them.

## Deliver a new completed outfit

1. Resolve the active private pairing in this user's account. For a paired user, ordinary requests such as “给奶蛙穿上这件” include delivery. A preview-only or export-only request skips the queue. Without a pairing, provide a private outfit export and offer pairing.
2. Finish the fitting and export one `.naiwa` file with the Skill's `wardrobe.py --export`. Keep this exact file for all retries, including after a lost response. The sender needs Python with Pillow and `cryptography`. Use an available interpreter with these dependencies or install them in the sender host's private environment. The Mac receiver uses its bundled native runtime.
3. With authorized Git write credentials on the sender, run the following. Use absolute paths as separate arguments. With GitHub connector write access and shell-only **read** access to public Git, use the connector adapter below.

```sh
python3 scripts/wardrobe_sync.py publish --pair PRIVATE/Naiwa-Remote-Wardrobe.naiwapair --outfit WORK/Outfit.naiwa
```

4. For `queued` or `already_queued`, tell the user the outfit is queued for this paired Mac. It polls while open and connected, and catches up after restarting. After receiving a valid outfit, the player stores its `.naiwa` and original PNG in `~/Library/Application Support/NaiwaWardrobe/Live/Outfits` and applies it. Only the local player can confirm this step. If sending fails, state that delivery is unconfirmed and keep the exact export available for retry. Never substitute a public upload of an outfit, photo, name, decryption key, or pairing file.

## Connector delivery

The bundled `scripts/publish-with-github.js` is an async function for the host code runner. Load the trusted installed script as a function and pass the host tool registry and absolute paths. Do not print the source of the pair file or ciphertext. The adapter stages ciphertext, verifies Git blob hashes, and commits to `naiwa-inbox` with concurrency checks. Use the status from the returned object. The host needs public Git read access and connected GitHub write access to the selected repository. If its connector cannot perform Git data writes, use the authenticated Git CLI path above or report the missing access.

For the ChatGPT code runner, resolve the installed scripts directory first and use this call. `PAIRED_FILE` and `OUTFIT` refer to separate private local files already materialized on the sender. `PYTHON` is the path to the interpreter with the sender dependencies.

```javascript
const quote = value => "'" + value.replaceAll("'", "'\\''") + "'";
const source = await tools.exec_command({
  cmd: "cat -- " + quote(SCRIPTS + "/publish-with-github.js"), max_output_tokens: 16000
});
if (source.exit_code !== 0) throw new Error("Cannot load the installed delivery adapter");
const publish = eval(source.output);
const receipt = await publish(tools, {
  scriptsDir: SCRIPTS, pairFile: PAIRED_FILE, outfitFile: OUTFIT, python: PYTHON
});
text(receipt);
```

## Stop or troubleshoot

To stop future delivery, disable or remove the sender's private active pairing at the user's request. To stop receiving, select “断开衣橱同步” on the Mac. Previously received items remain in the local wardrobe. A disconnected Mac can reconnect with its private pairing file. If an outfit is queued but absent, open the paired v7+ player, check that the Mac can reach GitHub, and right-click “立即收取穿搭”. The menu shows sync status. GitHub caching can delay a fresh upload. When someone wants to test a release without authorizing garment uploads, use synthetic local fixtures only.

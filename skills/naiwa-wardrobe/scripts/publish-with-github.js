// Evaluate this expression in the connector host and call it with (tools, options).
(async function publishWithGitHub(tools, {scriptsDir, pairFile, outfitFile, python = "python3"}) {
  const branch = "naiwa-inbox";
  const block = 9216;
  const partSize = 393216;
  const maxIndex = 2 * 1024 * 1024;
  const maxEnvelope = 64 * 1024 * 1024 + 28;
  const id = /^[0-9a-f]{32}$/;
  const sha = /^[0-9a-f]{40}$/;
  const required = ["get_repo", "create_blob", "create_tree", "create_commit", "create_branch", "update_ref"];
  const connector = op => tools["mcp__codex_apps__github_" + op];
  if (!required.every(op => typeof connector(op) === "function")) {
    throw new Error("The GitHub connector needs Git data and branch write tools.");
  }
  const quote = value => {
    if (typeof value !== "string" || !value || /[\x00-\x1f\x7f]/.test(value)) {
      throw new Error("Expected a nonempty local path.");
    }
    return "'" + value.replace(/'/g, "'\\''") + "'";
  };
  const bridge = scriptsDir + "/wardrobe_sync_bridge.py";
  async function local(args, tokens) {
    let reply = await tools.exec_command({
      cmd: [python, bridge, ...args].map(quote).join(" "), yield_time_ms: 1000, max_output_tokens: tokens
    });
    let output = reply.output;
    while (reply.session_id != null && reply.exit_code == null) {
      reply = await tools.write_stdin({
        session_id: reply.session_id, chars: "", yield_time_ms: 1000, max_output_tokens: tokens
      });
      output += reply.output;
    }
    if (reply.exit_code !== 0) {
      // Stage failures describe repository access, pairing, or .naiwa validation without printing a key.
      const diagnostic = args[0] === "stage" ? " " + output.trim().slice(-350) : "";
      throw new Error("Wardrobe " + args[0] + " failed." + diagnostic);
    }
    return output.trim();
  }

  async function call(op, args) {
    const result = await connector(op)(args);
    if (!result || result.isError) {
      throw new Error("GitHub rejected " + op + ". Check repository access and write permissions.");
    }
    if (result.structuredContent != null) return result.structuredContent;
    const raw = result.content?.find(x => x.type === "text")?.text;
    try { return JSON.parse(raw); } catch { return {}; }
  }
  function objectSHA(response, kind) {
    const value = response?.sha ?? response?.[kind + "_sha"] ?? response?.[kind]?.sha ??
                  response?.object?.sha;
    if (!sha.test(value)) throw new Error("GitHub did not return a valid " + kind + " SHA.");
    return value;
  }
  function validate(manifest) {
    const {channel, item, repository, entries, head, tree, exists, status} = manifest;
    if (!/^[A-Za-z0-9][A-Za-z0-9-]{0,38}\/[A-Za-z0-9_.-]{1,100}$/.test(repository) ||
        [".", ".."].includes(repository.split("/")[1]) || manifest.branch !== branch ||
        !id.test(item) || !id.test(channel) || !sha.test(head) || typeof exists !== "boolean" ||
        (exists ? !sha.test(tree) : tree !== null)) {
      throw new Error("Invalid encrypted wardrobe staging metadata.");
    }
    if (status === "already_queued" && exists) return;
    if (status !== "prepared" || !Array.isArray(entries) || typeof manifest.directory !== "string" ||
        entries.length < 2 || entries.length > Math.ceil(maxEnvelope / partSize) + 1) {
      throw new Error("Invalid encrypted wardrobe staging list.");
    }
    const prefix = "inbox/" + channel + "/";
    let total = 0;
    entries.forEach((entry, index) => {
      const isIndex = index === entries.length - 1;
      const path = isIndex ? prefix + "index.bin" : prefix + item + "/" + String(index).padStart(4, "0") + ".bin";
      const n = entry.bytes;
      if (entry.path !== path || !sha.test(entry.sha) || !Number.isSafeInteger(n) || n < 1 ||
          (isIndex ? (n < 28 || n > maxIndex) : n > partSize) ||
          (index < entries.length - 2 && n !== partSize)) {
        throw new Error("Unexpected encrypted wardrobe blob.");
      }
      if (!isIndex) total += n;
    });
    if (total <= 28 || total > maxEnvelope) throw new Error("Invalid encrypted outfit size.");
  }
  async function upload(repo, directory, entry) {
    // A local slice fits in one bounded terminal reply. Slice sizes are divisible by three.
    const pieces = [];
    for (let start = 0; start < entry.bytes; start += 4 * block) {
      const reads = [];
      for (let offset = start; offset < Math.min(start + 4 * block, entry.bytes); offset += block) {
        reads.push(local(["read", "--directory", directory, "--path", entry.path, "--offset", String(offset)], 14500)
          .then(text => {
            const bytes = Math.min(block, entry.bytes - offset);
            if (text.length !== 4 * Math.ceil(bytes / 3) || !/^[A-Za-z0-9+/]+={0,2}$/.test(text)) {
              throw new Error("Incomplete ciphertext slice from the wardrobe helper.");
            }
            return text;
          }));
      }
      pieces.push(...await Promise.all(reads));
    }
    const result = await call("create_blob", {...repo, encoding: "base64", content: pieces.join("")});
    if (objectSHA(result, "blob") !== entry.sha) throw new Error("GitHub returned a different blob digest.");
    return {path: entry.path, mode: "100644", type: "blob", sha: entry.sha};
  }

  let checkedRepository;
  let lastRefError;
  let firstIdentity;
  for (let attempt = 0; attempt < 4; attempt++) {
    const manifest = JSON.parse(await local(["stage", "--pair", pairFile, "--outfit", outfitFile], 46000));
    validate(manifest);
    const {repository, channel, item, status, head, tree, exists, entries, directory} = manifest;
    // Never redirect a retry to a different recipient or a regenerated outfit.
    const identity = [repository, channel, item].join("|");
    if (firstIdentity !== undefined && firstIdentity !== identity) {
      if (directory) await local(["clean", "--directory", directory], 200);
      throw new Error("The pairing or outfit changed during delivery.");
    }
    firstIdentity = identity;
    const receipt = {repository, branch, channel, item};
    if (status === "already_queued") return {...receipt, status, commit: head};
    try {
      const repo = {repository_full_name: repository};
      if (checkedRepository !== repository) {
        const metadata = await call("get_repo", repo);
        if (metadata.visibility !== "public" || metadata.archived === true || metadata.permissions?.push !== true) {
          throw new Error("Choose a public delivery repository where the connected GitHub account can push.");
        }
        checkedRepository = repository;
      }
      const blobs = [];
      for (const entry of entries) blobs.push(await upload(repo, directory, entry));
      const nextTree = objectSHA(await call("create_tree", {...repo, base_tree_sha: tree, tree_elements: blobs}), "tree");
      const nextCommit = objectSHA(await call("create_commit", {...repo, tree_sha: nextTree, parent_sha: head,
        message: "Deliver an encrypted wardrobe item"}), "commit");
      try {
        if (exists) {
          await call("update_ref", {...repo, branch_name: branch, sha: nextCommit, expected_sha: head, force: false});
        } else {
          await call("create_branch", {...repo, branch_name: branch, sha: nextCommit});
        }
        return {...receipt, status: "queued", commit: nextCommit};
      } catch (error) {
        lastRefError = error;
      }
    } finally {
      await local(["clean", "--directory", directory], 200);
    }
    // A network failure may have happened after the ref changed. Re-read its actual state.
    if (attempt < 3) await new Promise(resolve => setTimeout(resolve, (attempt + 1) * 400));
  }
  const final = JSON.parse(await local(["stage", "--pair", pairFile, "--outfit", outfitFile], 46000));
  validate(final);
  if (final.directory) await local(["clean", "--directory", final.directory], 200);
  if (final.status === "already_queued" && [final.repository, final.channel, final.item].join("|") === firstIdentity) {
    return {status: "already_queued", repository: final.repository, branch, channel: final.channel, item: final.item,
      commit: final.head};
  }
  throw (lastRefError || new Error("The inbox kept changing. Retry the same .naiwa file."));
})

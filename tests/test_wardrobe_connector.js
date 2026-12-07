// Run with: node --test tests/test_wardrobe_connector.js
// This host double has no network or credentials. Only synthetic blobs are used.
"use strict";
const assert = require("node:assert/strict");
const { createHash } = require("node:crypto");
const { readFileSync } = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { runInThisContext } = require("node:vm");

const scriptsDir = path.resolve(__dirname, "../skills/naiwa-wardrobe/scripts");
const publish = runInThisContext(readFileSync(path.join(scriptsDir, "publish-with-github.js"), "utf8"));
const options = { scriptsDir, pairFile: "/private/synthetic.naiwapair", outfitFile: "/private/synthetic-outfit.naiwa" };
const repo = "sample/fixture";
const channel = "1".repeat(32);
const item = "2".repeat(32);
const initialHead = "a".repeat(40);
const currentTree = "b".repeat(40);
const nextCommit = "c".repeat(40);
const branch = "naiwa-inbox";

function blobSha(bytes) {
  return createHash("sha1").update("blob " + bytes.length + "\0").update(bytes).digest("hex");
}

function mockHost() {
  const payload = Buffer.alloc(2 * 9216 + 5);
  for (let i = 0; i < payload.length; i++) payload[i] = i % 241;
  const base = "inbox/" + channel + "/";
  const files = new Map([[base + item + "/0000.bin", payload], [base + "index.bin", Buffer.alloc(62, 97)]]);
  const entries = [...files].map(([path, bytes]) => ({ path, bytes: bytes.length, sha: blobSha(bytes) }));
  const manifest = { repository: repo, branch, channel, item, status: "prepared", head: initialHead,
    exists: false, tree: null, entries, directory: "/tmp/synthetic-cipher" };
  const stages = [manifest];
  const operations = [];
  const cleaned = [];
  let pending = null;
  const tools = {
    async exec_command({ cmd }) {
      // Harness paths contain no embedded apostrophe. All arguments must be shell-quoted.
      const args = [...cmd.matchAll(/'([^']*)'/g)].map(x => x[1]);
      assert.equal(args[1], path.join(scriptsDir, "wardrobe_sync_bridge.py"));
      let result;
      switch (args[2]) {
        case "stage":
          assert.deepEqual(args.slice(3), ["--pair", options.pairFile, "--outfit", options.outfitFile]);
          result = JSON.stringify(stages.shift());
          assert.ok(result, "The adapter made an unexpected stage request");
          // Simulate exec_command yielding partway through a bounded reply.
          pending = result.slice(10);
          return { output: result.slice(0, 10), session_id: 17, exit_code: null };
        case "read": {
          assert.deepEqual(args.slice(3, 5), ["--directory", manifest.directory]);
          const start = Number(args[8]);
          result = files.get(args[6]).subarray(start, start + 9216).toString("base64");
          break;
        }
        case "clean":
          cleaned.push(args[4]);
          result = "";
          break;
        default: throw new Error("Unexpected local operation: " + args[2]);
      }
      return { output: result, exit_code: 0 };
    },
    async write_stdin({ session_id }) {
      assert.equal(session_id, 17);
      assert.notEqual(pending, null);
      const output = pending;
      pending = null;
      return { output, exit_code: 0 };
    },
  };
  const implementations = {
    get_repo: () => ({ visibility: "public", permissions: { push: true } }),
    create_blob: a => ({ sha: blobSha(Buffer.from(a.content, "base64")) }),
    create_tree: () => ({ tree_sha: currentTree }),
    create_commit: () => ({ commit: { sha: nextCommit } }),
    create_branch: () => ({ ref: branch }),
    update_ref: () => ({ ref: branch }),
  };
  for (const op of Object.keys(implementations)) {
    tools["mcp__codex_apps__github_" + op] = async function (args) {
      operations.push({ op, args });
      assert.equal(args.repository_full_name, repo);
      const value = await implementations[op](args);
      // Both MCP response representations must be readable.
      return op === "create_blob" ? { content: [{ type: "text", text: JSON.stringify(value) }] }
                                 : { structuredContent: value };
    };
  }
  return { tools, manifest, stages, implementations, files, operations, cleaned };
}

test("publishes exactly the staged ciphertext and advances only the inbox branch", async () => {
  const h = mockHost();
  const ack = await publish(h.tools, options);
  assert.deepEqual(ack, { repository: repo, branch, channel, item, status: "queued", commit: nextCommit });
  assert.deepEqual(h.operations.map(x => x.op),
    ["get_repo", "create_blob", "create_blob", "create_tree", "create_commit", "create_branch"]);
  const uploaded = h.operations.filter(x => x.op === "create_blob");
  assert.deepEqual(uploaded.map(x => x.args.encoding), ["base64", "base64"]);
  assert.deepEqual(uploaded.map(x => Buffer.from(x.args.content, "base64")), [...h.files.values()]);
  const tree = h.operations.find(x => x.op === "create_tree").args;
  assert.equal(tree.base_tree_sha, null);
  assert.deepEqual(tree.tree_elements, h.manifest.entries.map(({path, sha}) => ({path, sha, mode: "100644", type: "blob"})));
  assert.equal(h.operations.find(x => x.op === "create_commit").args.parent_sha, initialHead);
  assert.deepEqual(h.operations.at(-1).args, { repository_full_name: repo, branch_name: branch, sha: nextCommit });
  assert.ok(!JSON.stringify(h.operations).includes("/private/"));
  assert.deepEqual(h.cleaned, [h.manifest.directory]);
});

test("acknowledges a successful write whose branch update response got lost", async () => {
  const h = mockHost();
  Object.assign(h.manifest, { exists: true, tree: currentTree });
  h.stages.push({ ...h.manifest, directory: undefined, status: "already_queued", head: nextCommit });
  h.implementations.update_ref = args => {
    assert.equal(args.force, false);
    assert.equal(args.expected_sha, initialHead);
    throw new Error("Simulated response loss");
  };
  const result = await publish(h.tools, options);
  assert.equal(result.status, "already_queued");
  assert.equal(result.commit, nextCommit);
  assert.equal(h.operations.filter(x => x.op === "update_ref").length, 1);
  assert.equal(h.operations.find(x => x.op === "create_tree").args.base_tree_sha, currentTree);
  assert.deepEqual(h.cleaned, [h.manifest.directory]);
});

test("rejects unexpected paths and oversized blobs before connector access", async () => {
  for (const change of [
    entry => { entry.path = "outside/secret-file"; },
    entry => { entry.bytes = 393217; },
    entry => { entry.sha = "incorrect"; },
  ]) {
    const h = mockHost();
    change(h.manifest.entries[0]);
    await assert.rejects(publish(h.tools, options), /Unexpected encrypted wardrobe blob/);
    assert.equal(h.operations.length, 0);
  }
});

test("denied write access or a blob integrity mismatch cannot update a branch", async () => {
  for (const fault of ["permissions", "digest"]) {
    const h = mockHost();
    if (fault === "permissions") h.implementations.get_repo = () => ({visibility: "public", permissions: {push: false}});
    else h.implementations.create_blob = () => ({sha: "0".repeat(40)});
    await assert.rejects(publish(h.tools, options), fault === "permissions" ? /can push/ : /different blob digest/);
    assert.deepEqual(h.operations.map(x => x.op), fault === "permissions" ? ["get_repo"] : ["get_repo", "create_blob"]);
    assert.deepEqual(h.cleaned, [h.manifest.directory]);
  }
});

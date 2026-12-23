// Approval mapping.
import test from "node:test";
import assert from "node:assert/strict";
import { approvalView, approvalReach, approvalResponse, itemForApproval, fileChangeDetails } from "./approvals.js";

const TURN = "01a1ee6d-a3fa-7841-940a-3997b4f35ef3";
const ITEM = "exec-73352160-4252-49c8-8076-f0813b7c9209";

// The protocol requires these four identifiers and timing fields even when reason and grantRoot are null.
const LIVE_PARAMS = { itemId: ITEM, threadId: "t", turnId: TURN, startedAtMs: 1795002100000, reason: null, grantRoot: null };

const LIVE_ITEM_TEXT = JSON.stringify(
  {
    type: "fileChange",
    id: ITEM,
    changes: [
      { path: "/r/Html.tsx", kind: { type: "update", move_path: null }, diff: "@@ -30,2 +30,3 @@\n import x\n+import y\n context" },
      { path: "/r/RoomShape.tsx", kind: { type: "update", move_path: null }, diff: "@@ -18,5 +18,4 @@\n- * gone\n kept" },
      { path: "/r/htmlDepth.test.ts", kind: { type: "add", move_path: null }, diff: "@@ -0,0 +1,2 @@\n+one\n+two" },
    ],
  },
  null,
  2,
);

const ITEMS = [{ id: `${TURN}:${ITEM}`, role: "tool", text: LIVE_ITEM_TEXT }];

test("a file-write request names its ITEM, and the item names three files", () => {
  const view = approvalView("item/fileChange/requestApproval", LIVE_PARAMS, ITEMS);
  assert.equal(view.command, undefined);
  assert.equal(view.reason, undefined);
  assert.equal(view.cwd, undefined);
  assert.ok(view.details, "the cure names the subject");
  const lines = view.details!.split("\n");
  assert.equal(lines.length, 3);
  assert.match(lines[0]!, /^update\s+\/r\/Html\.tsx\s+\(\+1 −0\)$/);
  assert.match(lines[1]!, /^update\s+\/r\/RoomShape\.tsx\s+\(\+0 −1\)$/);
  assert.match(lines[2]!, /^add\s+\/r\/htmlDepth\.test\.ts\s+\(\+2 −0\)$/);
});

test("no item in the transcript ⇒ no invented subject", () => {
  const view = approvalView("item/fileChange/requestApproval", LIVE_PARAMS, []);
  assert.deepEqual(view, { command: undefined, reason: undefined, cwd: undefined, details: undefined });
});

test('the id match is a SUFFIX on a ":" boundary, never a substring', () => {
  const items = [
    { id: `${TURN}:exec-11`, text: '{"changes":[{"path":"/r/eleven.ts"}]}' },
    { id: `${TURN}:exec-1`, text: '{"changes":[{"path":"/r/one.ts"}]}' },
  ];
  assert.equal(itemForApproval(items, { itemId: "exec-1" })?.id, `${TURN}:exec-1`);
  assert.equal(itemForApproval(items, { itemId: "exec-11" })?.id, `${TURN}:exec-11`);
  assert.equal(itemForApproval(items, { itemId: "exec-" }), undefined, "a prefix is not an item");
  assert.equal(itemForApproval(items, {}), undefined);
  assert.equal(itemForApproval([{ id: "exec-9" }], { itemId: "exec-9" })?.id, "exec-9");
});

test("diff headers are not additions or deletions", () => {
  const text = JSON.stringify({
    changes: [{ path: "/r/a.ts", diff: "--- a/a.ts\n+++ b/a.ts\n@@ -1,1 +1,1 @@\n-old\n+new\n" }],
  });
  assert.match(fileChangeDetails(text)!, /\(\+1 −1\)$/);
});

test("a long change list is capped by a COUNT, never by a truncated path", () => {
  const changes = Array.from({ length: 10 }, (_, i) => ({ path: `/r/f${i}.ts`, kind: { type: "update" } }));
  const out = fileChangeDetails(JSON.stringify({ changes }))!;
  const lines = out.split("\n");
  assert.equal(lines.length, 9);
  assert.match(lines[8]!, /… and 2 more file\(s\)/);
  assert.match(lines[0]!, /\/r\/f0\.ts/);
});

test("a command request still maps through its own fields (no regression)", () => {
  const params = { itemId: "exec-2", command: "/bin/zsh -lc git status", cwd: "/r", reason: "Check the tree." };
  const view = approvalView("item/commandExecution/requestApproval", params, ITEMS);
  assert.equal(view.command, "/bin/zsh -lc git status");
  assert.equal(view.cwd, "/r");
  assert.equal(view.reason, "Check the tree.");
  assert.equal(view.details, undefined, "a command request has no file-change item to read");
});

test("a permissions request keeps the permissions JSON it always had", () => {
  const params = { itemId: "i", permissions: { network: { enabled: true }, fileSystem: null } };
  const view = approvalView("item/permissions/requestApproval", params, ITEMS);
  assert.deepEqual(JSON.parse(view.details!), { network: { enabled: true }, fileSystem: null });
});

const EXEC = "item/commandExecution/requestApproval";
const FILE = "item/fileChange/requestApproval";
const PERMS = "item/permissions/requestApproval";

test('the reach of "always" is a fact about the REQUEST', () => {
  assert.equal(approvalReach(EXEC, { proposedExecpolicyAmendment: ["zsh", "-lc", "curl"] }), "persistent");
  assert.equal(approvalReach(EXEC, {}), "session");
  assert.equal(approvalReach(EXEC, { proposedExecpolicyAmendment: [] }), "session", "an empty proposal is not a rule");
  assert.equal(approvalReach(FILE, {}), "session");
  assert.equal(approvalReach(PERMS, {}), "session");
  assert.equal(approvalReach("item/unknown/requestApproval", {}), null, "an unknown request has no longer answer");
});

test("a standing rule is sent as the amendment codex PROPOSED, never as a scope", () => {
  const params = { proposedExecpolicyAmendment: ["zsh", "-lc", "curl"] };
  assert.deepEqual(approvalResponse(EXEC, true, true, params), {
    decision: { acceptWithExecpolicyAmendment: { execpolicy_amendment: ["zsh", "-lc", "curl"] } },
  });
});

test("with no proposed rule the longest answer is the session, and the words say so", () => {
  assert.deepEqual(approvalResponse(EXEC, true, true, {}), { decision: "acceptForSession" });
  assert.deepEqual(approvalResponse(FILE, true, true, {}), { decision: "acceptForSession" });
  assert.deepEqual(approvalResponse(EXEC, true, false, {}), { decision: "accept" }, "the once-arm is unchanged");
});

test("a permissions grant scopes to the turn or to the session, and filters codex's nulls", () => {
  const params = { permissions: { read: ["/a"], write: null, network: { enabled: true } } };
  assert.deepEqual(approvalResponse(PERMS, true, false, params), {
    permissions: { read: ["/a"], network: { enabled: true } },
    scope: "turn",
  });
  assert.deepEqual(approvalResponse(PERMS, true, true, params), {
    permissions: { read: ["/a"], network: { enabled: true } },
    scope: "session",
  });
});

test("decline is decline, and it grants nothing whatever the scope says", () => {
  assert.deepEqual(approvalResponse(EXEC, false, true, {}), { decision: "decline" });
  assert.deepEqual(approvalResponse(PERMS, false, true, { permissions: { read: ["/a"] } }), { permissions: {}, scope: "turn" });
});

test("an unknown request cannot be granted \"for the session\" by accident", () => {
  assert.deepEqual(approvalResponse("item/unknown/requestApproval", true, true, {}), { decision: "accept" });
});

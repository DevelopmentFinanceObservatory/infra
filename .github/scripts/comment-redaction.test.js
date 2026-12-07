// Drives plan-comment.js and apply-comment.js with stub github, core and
// context objects and a principals file in mask-principals.sh's format, and
// checks that neither the posted comment nor the job summary holds a listed
// value in any of its forms. checks.yml runs it on every pull request through
// scripts/run-tests.sh. To run it by hand:
//   node --test .github/scripts/comment-redaction.test.js
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

// The forms mask-principals.sh lists for `group:Data.Team@Example.org`.
const forms = [
  "Data.Team%40Example.org",
  "Data.Team@Example.org",
  "data.team%40example.org",
  "data.team@example.org",
  "group%3AData.Team%40Example.org",
  "group%3Adata.team%40example.org",
  "group%3adata.team%40example.org",
  "group:Data.Team@Example.org",
  "group:data.team@example.org",
];

// Terraform output as the provider prints it: the id lower-cased, the
// member as configured, and an error quoting it URL-encoded.
const output = [
  "google_project_iam_member.x: Refreshing state... [id=example-project/roles/viewer/group:data.team@example.org]",
  '      + member  = "group:Data.Team@Example.org"',
  "Error: Request failed for members/group%3Adata.team%40example.org",
  "Plan: 1 to add, 0 to change, 0 to destroy.",
].join("\n");

const run = async (script, prefixes, { extraEnv = {}, contextOverrides = {} } = {}) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "comment-"));
  const file = path.join(dir, "principal-addresses");
  fs.writeFileSync(file, forms.map((f) => `${f}\n`).join(""));
  // Each step's output in the files scripts/tf-capture.sh writes.
  const outputDir = path.join(dir, "tf-output");
  fs.mkdirSync(outputDir);
  const env = { STACK: "apis", PRINCIPALS_FILE: file, TF_OUTPUT_DIR: outputDir, ...extraEnv };
  for (const p of prefixes) {
    env[`${p}_OUTCOME`] = "success";
    fs.writeFileSync(path.join(outputDir, `${p.toLowerCase()}.stdout`), output);
    fs.writeFileSync(path.join(outputDir, `${p.toLowerCase()}.stderr`), output);
  }
  const saved = { ...process.env };
  Object.assign(process.env, env);
  const posted = [];
  const issues = [];
  let summary = "";
  const core = {
    summary: {
      addRaw(s) {
        summary += s;
        return this;
      },
      async write() {},
    },
    info() {},
  };
  const github = {
    paginate: async () => [],
    rest: {
      repos: { listPullRequestsAssociatedWithCommit: async () => ({ data: [{ number: 7 }] }) },
      issues: {
        listComments: async () => ({ data: [] }),
        createComment: async ({ body, issue_number }) => {
          posted.push(body);
          issues.push(issue_number);
        },
        updateComment: async ({ body }) => posted.push(body),
      },
    },
  };
  const context = {
    repo: { owner: "o", repo: "r" },
    issue: { number: 7 },
    payload: {},
    sha: "0123456789abcdef",
    serverUrl: "https://github.example",
    runId: 1,
    actor: "someone",
    ...contextOverrides,
  };
  try {
    await require(`./${script}`)({ github, context, core });
  } finally {
    for (const k of Object.keys(env)) delete process.env[k];
    Object.assign(process.env, saved);
  }
  return { posted, summary, issues };
};

for (const [script, prefixes] of [
  ["plan-comment.js", ["INIT", "VALIDATE", "PLAN"]],
  ["apply-comment.js", ["INIT", "VALIDATE", "PLAN", "APPLY"]],
]) {
  test(`${script} posts no listed value in any form`, async () => {
    const { posted, summary } = await run(script, prefixes);
    assert.equal(posted.length, 1);
    for (const [where, text] of [
      ["comment", posted[0]],
      ["summary", summary],
    ]) {
      assert.match(text, /Plan: 1 to add/, `${where} lost the plan`);
      for (const f of forms) {
        assert.ok(!text.toLowerCase().includes(f.toLowerCase()), `${where} holds ${f}`);
      }
    }
  });
}

// plan-prod.yml runs on workflow_dispatch, whose context names no pull
// request, so the step passes the PR number and head commit in env.
test("plan-comment.js posts a dispatched run's plan to PR_NUMBER and names HEAD_SHA", async () => {
  const { posted, issues } = await run("plan-comment.js", ["INIT", "VALIDATE", "PLAN"], {
    extraEnv: { PR_NUMBER: "42", HEAD_SHA: "fedcba9876543210fedcba9876543210fedcba98" },
    contextOverrides: { issue: { number: undefined } },
  });
  assert.deepEqual(issues, [42]);
  assert.match(posted[0], /`fedcba9`/);
});

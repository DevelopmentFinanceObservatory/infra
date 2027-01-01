// Posts one stack's plan to its pull request, and the full output to the job
// summary. PRINCIPALS_FILE lists the principal addresses that
// redact-principals.js strips from both. plan-prod.yml runs on
// workflow_dispatch, whose context names no pull request, so it also passes
// PR_NUMBER and HEAD_SHA.
const redactor = require("./redact-principals.js");
const tfOutput = require("./tf-output.js");

module.exports = async ({ github, context, core }) => {
  const stack = process.env.STACK;
  const prNumber = Number(process.env.PR_NUMBER) || context.issue.number;
  const headSha = process.env.HEAD_SHA || context.payload.pull_request?.head?.sha || context.sha;
  const marker = `<!-- tf-plan:${stack} -->`;

  const icon = (outcome) => {
    if (outcome === "success") return "pass";
    if (outcome === "skipped") return "skipped";
    return "fail";
  };

  // One backtick more than the longest run in `s`, so the content cannot close the fence.
  const fenceFor = (s) => "`".repeat(Math.max(3, ((s.match(/`+/g) || []).reduce((m, r) => Math.max(m, r.length), 0)) + 1));

  const initOutcome = process.env.INIT_OUTCOME || "skipped";
  const validateOutcome = process.env.VALIDATE_OUTCOME || "skipped";
  const planOutcome = process.env.PLAN_OUTCOME || "skipped";
  const guardOutcome = process.env.GUARD_OUTCOME || "skipped";
  // Only the website stack runs the secret pin check; elsewhere it is unset.
  const pinsOutcome = process.env.PINS_OUTCOME || "skipped";
  const liveOutcome = process.env.LIVE_OUTCOME || "skipped";
  // Redacted at the read, so neither the summary nor the comment can see an address.
  const redact = redactor(process.env.PRINCIPALS_FILE);
  const initStdout = redact(tfOutput("init").stdout);
  const initStderr = redact(tfOutput("init").stderr);
  const validateStdout = redact(tfOutput("validate").stdout);
  const validateStderr = redact(tfOutput("validate").stderr);
  const planStdout = redact(tfOutput("plan").stdout);
  const planStderr = redact(tfOutput("plan").stderr);

  const initText = [initStdout, initStderr].filter(Boolean).join("\n").trim();
  const validateText = [validateStdout, validateStderr].filter(Boolean).join("\n").trim();
  const planText = [planStdout, planStderr].filter(Boolean).join("\n").trim();

  // The summary gets the full output, since the comment can be truncated.
  let summaryMd = `## Terraform plan: ${stack}\n\n`;
  summaryMd += `- init: ${icon(initOutcome)}\n`;
  summaryMd += `- validate: ${icon(validateOutcome)}\n`;
  summaryMd += `- plan: ${icon(planOutcome)}\n\n`;
  if (initStdout || initStderr) {
    const f = fenceFor(initText);
    summaryMd += `### init output\n\n${f}terraform\n${initText}\n${f}\n\n`;
  }
  if (validateStdout || validateStderr) {
    const f = fenceFor(validateText);
    summaryMd += `### validate output\n\n${f}terraform\n${validateText}\n${f}\n\n`;
  }
  if (planStdout || planStderr) {
    const f = fenceFor(planText);
    summaryMd += `### plan output\n\n${f}terraform\n${planText}\n${f}\n\n`;
  }
  await core.summary.addRaw(summaryMd).write();

  const guardBlocked = guardOutcome !== "success" && guardOutcome !== "skipped";
  const pinsBlocked = pinsOutcome !== "success" && pinsOutcome !== "skipped";
  const liveBlocked = liveOutcome !== "success" && liveOutcome !== "skipped";
  // A successful plan can fail several checks, and the verdict names each.
  const blocks = [];
  if (guardBlocked) {
    blocks.push("**Blocked by the destroy guard.** This plan would destroy or replace protected resources. Add the `allow-destroy` label to override, or change the plan so it doesn't.");
  }
  if (pinsBlocked) {
    blocks.push("**Blocked by the secret pin check.** A pinned secret version is missing, disabled or destroyed, a required env var has no numeric pin, or the check could not run. The run's `Check pinned secret versions` step names the cause.");
  }
  if (liveBlocked) {
    blocks.push("**Blocked by the running image.** This plan removes a v2 setting that a running image still reads, or that image's source could not be read. Deploy the release that stops reading it first. The run's `Check settings the running image reads` step names the setting.");
  }
  let verdict;
  if (blocks.length > 0) {
    verdict = blocks.join("\n\n");
  } else if (planOutcome === "success") {
    if (/^No changes\./m.test(planText)) {
      verdict = "**No changes.** Infrastructure matches configuration.";
    } else {
      const summaryLine = planText.match(/^Plan: .*$/m);
      verdict = summaryLine ? `**${summaryLine[0].trim()}**` : "**Plan succeeded.**";
    }
  } else if (initOutcome !== "success" && initOutcome !== "skipped") {
    verdict = "**Init failed.** See details below.";
  } else if (validateOutcome !== "success" && validateOutcome !== "skipped") {
    verdict = "**Validation failed.** See details below.";
  } else {
    verdict = "**Plan failed.** See details below.";
  }

  const runUrl = `${context.serverUrl}/${context.repo.owner}/${context.repo.repo}/actions/runs/${context.runId}`;
  const shortSha = headSha.slice(0, 7);
  const title = `## Terraform Plan — \`${stack}\``;
  const statusTable =
    `| Init | Validate | Plan |\n` +
    `|:---:|:---:|:---:|\n` +
    `| ${icon(initOutcome)} | ${icon(validateOutcome)} | ${icon(planOutcome)} |`;
  const footer = `<sub>Stack \`${stack}\` · \`${shortSha}\` · @${context.actor} · [run](${runUrl})</sub>`;

  const detailText = planText || validateText || initText;
  const sectionKind = !detailText ? "none" : (planOutcome === "success" && blocks.length === 0) ? "collapsed" : "expanded";

  // Computed before truncation, which only removes content and so cannot lengthen a backtick run.
  const fence = fenceFor(detailText || "");

  function buildSection(content, truncationNotice) {
    if (sectionKind === "none") {
      return `_No plan output — see the [job summary](${runUrl})._`;
    }
    const fenced = `${fence}terraform\n${content}\n${fence}`;
    const notice = truncationNotice ? `\n\n${truncationNotice}` : "";
    if (sectionKind === "collapsed") {
      return `<details>\n<summary>Show plan</summary>\n\n${fenced}${notice}\n\n</details>`;
    }
    return `**Output:**\n\n${fenced}${notice}`;
  }

  function buildBody(content, truncationNotice) {
    return [marker, title, verdict, statusTable, buildSection(content, truncationNotice), footer].join("\n\n");
  }

  let body = buildBody(detailText, null);

  // GitHub caps comment bodies at 65,536 characters.
  const LIMIT = 65000;
  if (body.length > LIMIT) {
    const notice = `_… truncated — full plan in the [job summary](${runUrl})._`;
    const overhead = buildBody("", notice).length;
    const budget = Math.max(LIMIT - overhead, 0);
    body = buildBody(detailText.slice(0, budget), notice);
  }

  const comments = await github.paginate(github.rest.issues.listComments, {
    owner: context.repo.owner,
    repo: context.repo.repo,
    issue_number: prNumber,
    per_page: 100,
  });
  const existing = comments.find(
    (c) => c.user && c.user.login === "github-actions[bot]" && c.body && c.body.includes(marker)
  );

  if (existing) {
    await github.rest.issues.updateComment({
      owner: context.repo.owner,
      repo: context.repo.repo,
      comment_id: existing.id,
      body,
    });
  } else {
    await github.rest.issues.createComment({
      owner: context.repo.owner,
      repo: context.repo.repo,
      issue_number: prNumber,
      body,
    });
  }
};

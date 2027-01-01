// Posts one stack's apply result to the pull request of the pushed commit, and
// the full output to the job summary. PRINCIPALS_FILE lists the principal
// addresses that redact-principals.js strips from both.
const redactor = require("./redact-principals.js");
const tfOutput = require("./tf-output.js");

module.exports = async ({ github, context, core }) => {
  const stack = process.env.STACK;
  const marker = `<!-- tf-apply:${stack} -->`;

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
  // Only the website stack runs the secret pin check; elsewhere it is skipped.
  const pinsOutcome = process.env.PINS_OUTCOME || "skipped";
  const liveOutcome = process.env.LIVE_OUTCOME || "skipped";
  const applyOutcome = process.env.APPLY_OUTCOME || "skipped";
  // Redacted at the read, so neither the summary nor the comment can see an address.
  const redact = redactor(process.env.PRINCIPALS_FILE);
  const initStdout = redact(tfOutput("init").stdout);
  const initStderr = redact(tfOutput("init").stderr);
  const validateStdout = redact(tfOutput("validate").stdout);
  const validateStderr = redact(tfOutput("validate").stderr);
  const planStdout = redact(tfOutput("plan").stdout);
  const planStderr = redact(tfOutput("plan").stderr);
  const applyStdout = redact(tfOutput("apply").stdout);
  const applyStderr = redact(tfOutput("apply").stderr);

  const initText = [initStdout, initStderr].filter(Boolean).join("\n").trim();
  const validateText = [validateStdout, validateStderr].filter(Boolean).join("\n").trim();
  const planText = [planStdout, planStderr].filter(Boolean).join("\n").trim();
  const applyText = [applyStdout, applyStderr].filter(Boolean).join("\n").trim();

  // The summary gets the full output, since the comment can be truncated or skipped.
  let summaryMd = `## Terraform apply: ${stack}\n\n`;
  summaryMd += `- init: ${icon(initOutcome)}\n`;
  summaryMd += `- validate: ${icon(validateOutcome)}\n`;
  summaryMd += `- apply: ${icon(applyOutcome)}\n\n`;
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
  if (applyStdout || applyStderr) {
    const f = fenceFor(applyText);
    summaryMd += `### apply output\n\n${f}terraform\n${applyText}\n${f}\n\n`;
  }
  await core.summary.addRaw(summaryMd).write();

  let verdict;
  if (applyOutcome === "success") {
    if (/^No changes\./m.test(applyText)) {
      verdict = "**No changes.** Infrastructure matches configuration.";
    } else {
      const summaryLine = applyText.match(/^Apply complete! Resources: .*$/m);
      verdict = summaryLine ? `**${summaryLine[0].trim()}**` : "**Apply succeeded.**";
    }
  } else if (initOutcome !== "success" && initOutcome !== "skipped") {
    verdict = "**Init failed.** See details below.";
  } else if (validateOutcome !== "success" && validateOutcome !== "skipped") {
    verdict = "**Validation failed.** See details below.";
  } else if (planOutcome !== "success" && planOutcome !== "skipped") {
    verdict = "**Plan failed.** See details below.";
  } else if (guardOutcome !== "success" && guardOutcome !== "skipped") {
    verdict = "**Blocked by the destroy guard.** The plan would destroy or replace protected resources without the `allow-destroy` label; apply was skipped.";
  } else if (pinsOutcome !== "success" && pinsOutcome !== "skipped") {
    verdict = "**Blocked by the secret pin check.** A pinned secret version is missing, disabled or destroyed, a required env var has no numeric pin, or the check could not run; apply was skipped. The run's `Check pinned secret versions` step names the cause.";
  } else if (liveOutcome !== "success" && liveOutcome !== "skipped") {
    verdict = "**Blocked by the running image.** The plan removes a v2 setting that a running image still reads, or that image's source could not be read; apply was skipped. The run's `Check settings the running image reads` step names the setting.";
  } else {
    verdict = "**Apply failed.** See details below.";
  }

  const runUrl = `${context.serverUrl}/${context.repo.owner}/${context.repo.repo}/actions/runs/${context.runId}`;
  const shortSha = context.sha.slice(0, 7);
  const title = `## Terraform Apply — \`${stack}\``;
  const statusTable =
    `| Init | Validate | Apply |\n` +
    `|:---:|:---:|:---:|\n` +
    `| ${icon(initOutcome)} | ${icon(validateOutcome)} | ${icon(applyOutcome)} |`;
  const footer = `<sub>Stack \`${stack}\` · \`${shortSha}\` · @${context.actor} · [run](${runUrl})</sub>`;

  const detailText = applyText || planText || validateText || initText;
  const sectionKind = !detailText ? "none" : applyOutcome === "success" ? "collapsed" : "expanded";

  // Computed before truncation, which only removes content and so cannot lengthen a backtick run.
  const fence = fenceFor(detailText || "");

  function buildSection(content, truncationNotice) {
    if (sectionKind === "none") {
      return `_No apply output — see the [job summary](${runUrl})._`;
    }
    const fenced = `${fence}terraform\n${content}\n${fence}`;
    const notice = truncationNotice ? `\n\n${truncationNotice}` : "";
    if (sectionKind === "collapsed") {
      return `<details>\n<summary>Show apply output</summary>\n\n${fenced}${notice}\n\n</details>`;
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
    const notice = `_… truncated — full apply output in the [job summary](${runUrl})._`;
    const overhead = buildBody("", notice).length;
    const budget = Math.max(LIMIT - overhead, 0);
    body = buildBody(detailText.slice(0, budget), notice);
  }

  // A push event has no pull request number, so look it up from the merge commit.
  const prs = await github.rest.repos.listPullRequestsAssociatedWithCommit({
    owner: context.repo.owner,
    repo: context.repo.repo,
    commit_sha: context.sha,
  });
  const prNumber = prs.data[0]?.number;

  if (!prNumber) {
    core.info("No PR associated with this commit; skipping comment.");
    return;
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

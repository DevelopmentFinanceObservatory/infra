// What a visitor can see and press on two sites, page by page, and what one has that the other lacks.
//   node scripts/compare-pages.mjs OUT PRODUCTION_URL OTHER_URL [PAGES.json]
// PAGES.json: [{"name","path","question"?,"wait"?,"open"?:["button name", ...]}]. `open` presses each control first and lists what it shows.
// A Cloud Run site behind IAM gets the identity token in ID_TOKEN_A or ID_TOKEN_B, or one from the metadata server that GCE_METADATA_HOST names (scripts/dfo-gcp).
// Analytics and consent are blocked, so a run adds no visit to the usage reports.
// Dates, numbers and ids are folded, so that only a missing control differs. OUT gets the pictures and report.md.
// Signed in: pass STATE_A and STATE_B, files saved with Playwright's context.storageState(). Exit 1 when the other site lacks something.
import { createRequire } from 'node:module';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
const { chromium } = createRequire(import.meta.url)('playwright');
const [out, a, b, file] = process.argv.slice(2);
mkdirSync(out, { recursive: true });
const pages = file ? JSON.parse(readFileSync(file, 'utf8')) : ['/', '/data', '/data/sources', '/data/roadmap', '/about', '/about/publications', '/ai-policy', '/docs', '/library', '/studio', '/login', '/graph-explorer', '/not-a-page'].map((path) => ({ name: path.slice(1).replaceAll('/', '-') || 'home', path }));
const sizes = [['desktop', 1440, 900], ['phone', 390, 844]];
const identity = async (base, which) => {
    const given = process.env[`ID_TOKEN_${which}`];
    if (given || !process.env.GCE_METADATA_HOST || !/\.run\.app$/.test(new URL(base).host)) return given;
    const answer = await fetch(`http://${process.env.GCE_METADATA_HOST}/computeMetadata/v1/instance/service-accounts/default/identity?audience=${new URL(base).origin}`, { headers: { 'Metadata-Flavor': 'Google' } });
    if (!answer.ok) throw new Error(`no identity token for ${base}: ${answer.status}`);
    return answer.text();
};
const fold = (s) => s.replace(/\s+/g, ' ').trim().replace(/\d[\d,.]*/g, '#').slice(0, 90);
const roles = ['heading', 'button', 'link', 'menuitem', 'tab', 'textbox', 'searchbox', 'combobox', 'checkbox', 'radio', 'switch', 'columnheader', 'dialog', 'slider'];
const list = async (page) => {
    const seen = new Set();
    const tree = await page.locator('body').ariaSnapshot();
    for (const line of tree.split('\n')) {
        const m = line.match(/^\s*- '?([a-z]+)(?: "((?:[^"\\]|\\.)*)")?/);
        if (m && roles.includes(m[1])) seen.add(`${m[1]}: ${fold(m[2] ?? '(no name)')}`);
    }
    return seen;
};
const browser = await chromium.launch();
const read = async (base, which, [size, width, height], p) => {
    const token = await identity(base, which), host = new URL(base).host;
    const context = await browser.newContext({ viewport: { width, height }, isMobile: size === 'phone', hasTouch: size === 'phone', storageState: process.env[`STATE_${which}`] });
    await context.route(/usercentrics|googletagmanager|google-analytics|posthog|\/api\/events/, (r) => r.abort());
    if (token) await context.route((u) => u.host === host, (r) => r.continue({ headers: { ...r.request().headers(), 'x-serverless-authorization': `Bearer ${token}` } }));
    const page = await context.newPage(), faults = [];
    page.on('pageerror', (e) => faults.push(`page error: ${e.message.slice(0, 120)}`));
    page.on('response', (r) => r.status() >= 500 && faults.push(`${r.status()} ${new URL(r.url()).pathname}`));
    const answer = await page.goto(base + p.path, { waitUntil: 'load', timeout: 60000 });
    await page.waitForTimeout(p.wait ?? 2500);
    if (p.question) {
        const box = page.getByRole('textbox').first();
        await box.fill(p.question); await box.press('Enter'); await page.waitForTimeout(p.answer ?? 20000);
    }
    const found = await list(page);
    for (const name of p.open ?? []) {
        const control = page.getByRole('button', { name }).first();
        if (!(await control.count())) { found.add(`cannot open: ${name}`); continue; }
        await control.click(); await page.waitForTimeout(800);
        for (const item of await list(page)) found.add(item);
        await page.keyboard.press('Escape'); await page.waitForTimeout(300);
    }
    const wide = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
    if (wide > 0) faults.push(`page ${wide} px wider than the window`);
    await page.screenshot({ path: `${out}/${p.name}-${size}-${which}.png`, fullPage: true });
    await context.close();
    return { status: answer?.status(), found, faults };
};
const lines = [`# What ${b} lacks beside ${a}`, ''];
let missing = 0;
for (const p of pages) for (const size of sizes) {
    try {
        const [A, B] = await Promise.all([read(a, 'A', size, p), read(b, 'B', size, p)]);
        const gone = [...A.found].filter((x) => !B.found.has(x)), added = [...B.found].filter((x) => !A.found.has(x));
        missing += gone.length;
        lines.push(`## ${p.name}, ${size[0]}: ${A.status} and ${B.status}, ${A.found.size} and ${B.found.size} controls`, '', ...gone.map((x) => `- missing: ${x}`), ...added.map((x) => `- new: ${x}`), ...A.faults.map((x) => `- fault on the first: ${x}`), ...B.faults.map((x) => `- fault on the second: ${x}`), '');
    } catch (e) { missing++; lines.push(`## ${p.name}, ${size[0]}: not read: ${String(e.message).split('\n')[0]}`, ''); }
}
await browser.close();
writeFileSync(`${out}/report.md`, lines.join('\n'));
console.log(`${missing} missing. ${out}/report.md`);
process.exit(missing ? 1 : 0);

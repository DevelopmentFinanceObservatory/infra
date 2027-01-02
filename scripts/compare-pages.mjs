// What a visitor sees and can press on two sites, page by page, and what the second one lacks.
//   node scripts/compare-pages.mjs OUT PRODUCTION_URL OTHER_URL [PAGES.json]
// PAGES.json is a list of pages:
//   name, path   the page, and the name of its pictures
//   question     typed into the first text field and sent
//   until        text that shows the page is ready, as a regular expression. After a question: "Download"
//   open         controls to open one by one, by exact name. ["Menu", "Data"] opens one inside the
//                other, and "hover:Data" points at a label. {"desktop": [...], "phone": [...]}
//                where the two differ
// ID_TOKEN_A and ID_TOKEN_B are identity tokens for a Cloud Run site behind IAM. Without them the
// metadata server that GCE_METADATA_HOST names gives one (scripts/dfo-gcp). STATE_A and STATE_B are
// sessions saved with Playwright's context.storageState(). Analytics and consent are blocked on both
// sites, and the site's own events on the first alone, so that the second one's can be read back.
// BROWSER is chromium, firefox or webkit. Exit 1 when the second site fails on a page.
import { createRequire } from 'node:module';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';

const [out, first, second, file] = process.argv.slice(2);
if (!second) {
    console.error('usage: compare-pages.mjs OUT PRODUCTION_URL OTHER_URL [PAGES.json]');
    process.exit(2);
}
mkdirSync(out, { recursive: true });

const PATHS = ['/', '/data', '/data/sources', '/data/roadmap', '/about', '/about/publications', '/ai-policy', '/docs', '/library', '/login', '/not-a-page'];
const pages = file
    ? JSON.parse(readFileSync(file, 'utf8'))
    : PATHS.map((path) => ({ name: path.slice(1).replaceAll('/', '-') || 'home', path }));
const SIZES = { desktop: [1440, 900], phone: [390, 844] };
const BLOCKED = /usercentrics|googletagmanager|google-analytics|posthog/;
const ROLES = new Set(['heading', 'button', 'link', 'menuitem', 'menuitemradio', 'menuitemcheckbox', 'tab', 'textbox', 'searchbox', 'combobox', 'option', 'checkbox', 'radio', 'switch', 'columnheader', 'dialog', 'slider', 'img']);

const identity = async (base, side) => {
    const given = process.env[`ID_TOKEN_${side}`];
    const { host, origin } = new URL(base);
    if (given || !process.env.GCE_METADATA_HOST || !host.endsWith('.run.app')) return given;
    const answer = await fetch(
        `http://${process.env.GCE_METADATA_HOST}/computeMetadata/v1/instance/service-accounts/default/identity?audience=${origin}`,
        { headers: { 'Metadata-Flavor': 'Google' } },
    );
    if (!answer.ok) throw new Error(`no identity token for ${base}: ${answer.status}`);
    return answer.text();
};

// Numbers are folded in a control's name and compared apart, so that a new date is no lost control.
const NUMBER = /\d[\d,.]*\d|\d/g;
const fold = (text) => text.replace(/\s+/g, ' ').trim().replace(NUMBER, '#').slice(0, 90);
const addUp = (into, item) => into.set(item, (into.get(item) ?? 0) + 1);
// The entries of `a` that `b` has fewer times.
const lacks = (a, b) =>
    [...a].filter(([item, times]) => times > (b.get(item) ?? 0)).map(([item, times]) => (times > 1 || b.has(item) ? `${item} (${times}, here ${b.get(item) ?? 0})` : item));

const read = async (page) => {
    const controls = new Map();
    const figures = new Map();
    for (const line of (await page.locator('body').ariaSnapshot()).split('\n')) {
        const entry = line.match(/^\s*- '?([a-z]+)(?: "((?:[^"\\]|\\.)*)")?/);
        if (/^\s*- \/url:/.test(line)) continue;
        if (entry && ROLES.has(entry[1]) && (entry[2] || entry[1] !== 'img')) addUp(controls, `${entry[1]}: ${fold(entry[2] ?? '(no name)')}`);
        for (const number of (entry?.[2] ?? line).match(NUMBER) ?? []) figures.set(number, 1);
    }
    return { controls, figures };
};

// A page is ready when it shows `until` and then stays the same for two seconds.
const settle = async (page, until) => {
    if (until) await page.getByText(new RegExp(until)).or(page.getByRole('button', { name: new RegExp(until) })).filter({ visible: true }).first().waitFor({ timeout: 90_000 });
    const end = Date.now() + 30_000;
    let before;
    for (let same = 0; same < 4 && Date.now() < end; ) {
        const now = await page.locator('body').ariaSnapshot();
        same = now === before ? same + 1 : 0;
        before = now;
        await page.waitForTimeout(500);
    }
};

const press = async (page, step) => {
    const hover = step.startsWith('hover:');
    const name = hover ? step.slice(6) : step;
    const control = hover
        ? page.getByText(name, { exact: true }).filter({ visible: true }).first()
        : page.getByRole('button', { name, exact: true }).or(page.getByRole('menuitem', { name, exact: true })).or(page.getByRole('tab', { name, exact: true })).filter({ visible: true }).first();
    await (hover ? control.hover({ timeout: 5000 }) : control.click({ timeout: 5000 }));
    await page.waitForTimeout(800);
};

const { [process.env.BROWSER ?? 'chromium']: engine } = createRequire(import.meta.url)('playwright');
const browser = await engine.launch();

const visit = async (base, side, size, entry) => {
    const [width, height] = SIZES[size];
    const phone = size === 'phone';
    const context = await browser.newContext({
        viewport: { width, height },
        hasTouch: phone,
        ...(engine.name() !== 'firefox' && { isMobile: phone }),
        // The site hides what has not scrolled into view, unless motion is reduced.
        reducedMotion: 'reduce',
        storageState: process.env[`STATE_${side}`],
    });
    try {
        const token = await identity(base, side);
        const { host } = new URL(base);
        if (token) {
            await context.route((url) => url.host === host, (route) => route.continue({ headers: { ...route.request().headers(), 'x-serverless-authorization': `Bearer ${token}` } }));
        }
        await context.route(BLOCKED, (route) => route.abort());
        if (side === 'A') await context.route('**/api/events', (route) => route.abort());

        const page = await context.newPage();
        const faults = new Map();
        const fault = (text) => addUp(faults, fold(text));
        page.on('pageerror', (error) => fault(`page error: ${error.message}`));
        page.on('console', (message) => {
            const from = message.location().url;
            if (message.type() === 'error' && !BLOCKED.test(from) && !from.endsWith('/api/events') && !from.endsWith(entry.path)) fault(`console: ${message.text()}`);
        });
        page.on('response', (answer) => {
            if (answer.status() >= 500) fault(`${answer.status()} ${new URL(answer.url()).pathname}`);
        });

        const shot = (part) => page.screenshot({ path: `${out}/${entry.name}-${size}${part}-${side}.png`, fullPage: true });
        const answer = await page.goto(base + entry.path, { waitUntil: 'load', timeout: 60_000 });
        if (entry.question) {
            await settle(page);
            const field = page.getByRole('textbox').first();
            await field.fill(entry.question);
            await field.press('Enter');
        }
        await settle(page, entry.until ?? (entry.question && 'Download'));
        const { controls, figures } = await read(page);
        const wide = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
        if (wide > 0) faults.set(`page ${wide} px wider than the window`, 1);
        await shot('');

        const closed = new Map(controls);
        for (const path of (Array.isArray(entry.open) ? entry.open : entry.open?.[size]) ?? []) {
            const steps = [path].flat();
            const name = steps.join(' > ');
            try {
                for (const step of steps) await press(page, step);
                for (const [item, times] of (await read(page)).controls) {
                    if (times > (closed.get(item) ?? 0)) controls.set(`in ${name}: ${item}`, times);
                }
                await shot(`-${name.replace(/[^A-Za-z0-9]+/g, '-')}`);
            } catch {
                faults.set(`did not open: ${name}`, 1);
            }
            for (const _ of steps) await page.keyboard.press('Escape');
            await page.mouse.move(0, height - 1);
            await page.waitForTimeout(400);
        }
        return { status: answer?.status(), controls, figures, faults };
    } finally {
        await context.close();
    }
};

const lines = [`# ${second} beside ${first}`, ''];
let failed = 0;
for (const entry of pages) {
    for (const size of Object.keys(SIZES)) {
        const both = await Promise.allSettled([visit(first, 'A', size, entry), visit(second, 'B', size, entry)]);
        const unread = both.flatMap(({ reason }, side) => (reason ? [`- not read on ${side ? second : first}: ${String(reason.message).split('\n')[0]}`] : []));
        if (unread.length) {
            failed++;
            lines.push(`## FAIL ${entry.name}, ${size}`, '', ...unread, '');
            continue;
        }
        const [a, b] = both.map(({ value }) => value);
        const faults = [
            ...(a.status === b.status ? [] : [`- status ${b.status}, on the first site ${a.status}`]),
            ...lacks(a.controls, b.controls)
                .filter((item) => ![...b.faults.keys()].some((text) => text.startsWith('did not open: ') && item.startsWith(`in ${text.slice(14)}: `)))
                .map((item) => `- missing: ${item}`),
            ...[...b.faults.keys()].map((item) => `- fault: ${item}`),
            ...[...a.faults.keys()].filter((item) => item.startsWith('did not open')).map((item) => `- on the first site: ${item}`),
        ];
        const figures = [...a.figures.keys()].filter((number) => !b.figures.has(number));
        if (faults.length) failed++;
        lines.push(
            `## ${faults.length ? 'FAIL' : 'pass'} ${entry.name}, ${size}`,
            '',
            ...faults,
            ...(figures.length ? [`- read these figures, which the first site alone shows: ${figures.slice(0, 30).join(' ')}`] : []),
            ...lacks(b.controls, a.controls).map((item) => `- new: ${item}`),
            '',
        );
    }
}
await browser.close();
writeFileSync(`${out}/report.md`, lines.join('\n'));
console.log(`${failed} of ${pages.length * 2} pages failed: ${out}/report.md`);
process.exit(failed ? 1 : 0);

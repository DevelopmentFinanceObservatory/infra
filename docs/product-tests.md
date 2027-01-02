# Product tests

What people do with each product, as steps with a result that can be seen. [The switch](switch-to-v2.md#test-dev) starts in production only when every line has passed on dev. The API tests cannot stand in for these lines: a page can lose a control while every call behind it answers.

## How to run it

**Where.** Dev, after its step 20, on the commits that production will end with. Before dev starts, walk the lines that the v2 environment can run. The last column says which:

| Mark | Meaning |
| --- | --- |
| yes | Runs on the v2 environment's own site |
| local | Needs a guest, an account or the Library, which the v2 environment lacks (`infra/dfo-v2/website/README.md`). Run it on a local copy of the services with a stand-in for the bot check and the mail |
| no | Runs on dev alone |

**How.** Each line names one way:

| Mark | Meaning |
| --- | --- |
| B | In a browser, by script, at 1440 and 390 px wide, beside production |
| S | By script, without a browser |
| H | By a person |

**Beside production.** For each B line, do the same steps on production and on the site under test, and keep a picture of both at both widths. `scripts/compare-pages.mjs` opens the pages of both, asks the same question, opens the menus it is given, and lists each heading, button, link, field and column that production alone has, the figures that production alone shows, each page wider than its window, and each error. Its head says how to call it. The longer journeys need steps of their own, and compare their pages in the same way. A line passes when:

- Nothing that production shows is missing, or the line's **Production** column names the change.
- The steps end in the stated result at both widths, by mouse, by touch, and for menus and dialogs by keyboard.
- The figures are equal, or the difference has a written reason.
- The page logs no error, no request answers 5xx, and the page is no wider than its window.

Then look at both pictures. The script does not see a cut label, an overlap, a wrong order, a figure in the wrong place, or a chart that is drawn badly.

**Browsers.** Chromium runs every B line. Run lines W1, G1, G4, G7, S1, S4, S7 and P2 in Firefox and WebKit too, and once by hand on an iPhone and an Android phone.

**What is made on production.** Signed out, only pages and questions. Where a line saves something, use one test account that holds nothing else, and delete the account at the end, which is line A7. Put its address in `INTERNAL_ENG_EMAILS` first, so that the usage reports leave it out. They count the opening of a share on the server, so open there only shares of the test account, and read those of L3 from the saved list. Lines W3 (the vote and the request), A5 (the second account), A6, B1, B3 and L5 run on dev alone. For those, compare with the recorded pages of version 1 on dev from before its step 8. Keep addresses of shares out of pull requests.

**Signing in.** Dev and production have a real bot check, which refuses automated browsers. Studio asks it of each guest too. A person signs in once for each account, passes the check once as a guest, in a browser that Playwright opens, and saves each session (`context.storageState`). The scripts use them from then on.

**A fault.** It fails the line, whoever finds it. Mend it in `v2`, then follow "A line that fails" in the switch plan, and run the line's whole product again.

**Result.** Write beside each line the commit, the date, pass or fail, and the address of the pictures.

## Website

| # | Steps | What should be seen | Production | How | v2 |
| --- | --- | --- | --- | --- | --- |
| W1 | Open `/`. Use each header menu, the phone menu, the hero tabs, each example, the prompt, and every footer link | Each leads to its page, and an example opens the product with the question asked | Same | B | yes |
| W2 | Open `/data/sources`. Filter, search, open five sources, follow "Get Data" from one | The list, the counts and the dates of a source are those of production | Same, with sources that are new | B | yes |
| W3 | Open `/data/roadmap`. Filter and open a release. Signed in, send a vote and a request | The vote is kept after a reload, and the request arrives | Same | B | yes, without the vote |
| W4 | Open `/about`, `/about/publications`, `/ai-policy`, `/privacy`, `/terms`, a page that does not exist | Each opens, and the missing one says so and leads back | Same | B | yes |
| W5 | Read `/robots.txt`, `/sitemap.xml`, `/llms.txt`, `/openapi.json`, and the link preview of `/`, a source and a share | Each answers. Every address in the sitemap opens | `/openapi.json` describes `/v2` | S | yes |
| W6 | Refuse cookies, then accept them, then send feedback from a page | No analytics before consent. The feedback arrives | Same | H | no |

## Get Data

| # | Steps | What should be seen | Production | How | v2 |
| --- | --- | --- | --- | --- | --- |
| G1 | On `/data`, ask "ODA from Germany to Kenya from 2015 to 2023" | One answer, its source, its row count and its rows, without another press | Same | B | yes |
| G2 | In the sentence, change in turn the provider, recipient, measure, kind of payment, years, source, unit and prices. Go back with the browser | The sentence, the rows and the address follow each change. Back returns the earlier answer | Same | B | yes |
| G3 | Open "About this answer" and each warning. Copy the citation | What was assumed, the source with its licence, and the citation on the clipboard | Same | B | yes |
| G4 | Download as zip, CSV, CSV with chosen columns, Excel and Parquet. Open each file | The rows are those on the page. The zip holds the citation and the sources | Chosen columns are new | B | yes |
| G5 | Ask an unclear question ("aid to Congo"), one with two parts, one with no data, one that is no data question, and one with over 50,000 rows | A choice that can be picked, both parts, the nearest data, a plain refusal, and a button in place of rows | Same kinds of answer | B | yes |
| G6 | Ask for a ranking, a share, a growth rate and a sum over places | The figure, and a sentence that says how it was calculated | New | B | yes |
| G7 | Press Share. Open the live link and the snapshot in another browser. Press "Studio" | Both show the same answer. Studio opens with the data on its canvas | Same | B | Share yes, Studio local |
| G8 | Ask more questions in a minute than the limit | A message that says when to try again. A minute later the page answers | The limits differ | B | yes |

## Studio as a guest

A guest has five prompts a day for each network, and each width spends its own. As a guest run S1, S2 and S10, S3 at one width, and S9 last. A2 runs S3 to S8 with an account, which has 75 a day. On a local copy the allowance can be raised, so run all of them there as a guest.

| # | Steps | What should be seen | Production | How | v2 |
| --- | --- | --- | --- | --- | --- |
| S1 | Open `/studio` in a fresh browser, and again with `challenges.cloudflare.com` blocked | The start page with its examples. When the check cannot run, the page says so and offers sign-in | Shows its start page without a check | B, H | local |
| S2 | Open "What data is available?" and an example | The counts, and an answer on the canvas | Same | B | local |
| S3 | Ask a question, read the plan, change a step, approve it | The steps run one by one, then a card, a reply and next questions | Same | B | local |
| S4 | Ask for a line, a bar, a table, a key number and a text card. Add a country, change years, unit and prices, and ask for a calculation | Each card has a title, unit, years, source and the right figures. Each change touches the card it names | Same | B | local |
| S5 | From a card: pin, view as another type, add a note, edit the title, more info, ask about it, copy, download the image and the data, remove, and restore | Each works, and the file has the card's figures | Same | B | local |
| S6 | On the canvas: move and resize cards, customise, download all data, clear it, start anew | The layout holds. Clearing asks first | Same | B | local |
| S7 | Share the canvas and one card: live link, snapshot, embed code | Each opens in another browser | Same | B | local |
| S8 | Give one question whose part fails, stop a running answer, and send a second question while the first runs | The failed part is named, the stop holds, and both questions are answered in order | Same | B | local |
| S9 | Spend the day's guest prompts | The message names the allowance and offers sign-in | Same allowance | B | local |
| S10 | Sign in with the guest canvas open | The canvas and its cards are in the account's history | Same | H | local |

## Studio signed in, and accounts

| # | Steps | What should be seen | Production | How | v2 |
| --- | --- | --- | --- | --- | --- |
| A1 | Sign in with Google, GitHub, Microsoft and an e-mailed code. Sign out | Each returns to the page that asked. After sign-out no private page opens | Same | H | no |
| A2 | Run S3 to S8 signed in, at both widths | As above | Same | B | local |
| A3 | Open "My History": search, open and delete a conversation. Open one in two tabs and ask in both | Both tabs show both answers. The deleted one is gone in both | Same | B | local |
| A4 | Open a conversation and a canvas that version 1 made, and continue each | The cards have their old figures, and a new question is answered | Same | B | no |
| A5 | Edit, share, withdraw and restore a page, and read its history. Turn a live link into a snapshot. List and remove earlier links | Each holds after a reload. A second account can do none of it | Page history and the list of links are new | B | local |
| A6 | Make an API key, name it, use it in line P1, read its usage, delete it. As an administrator, open `/admin/api-keys` and change a limit | The key is shown once. A deleted key is refused within a minute, and a changed limit applies | Same | B | local |
| A7 | Delete an account that has a page, a live share, a conversation and a key | All four stop, and those of other accounts stay | Same | H | local |

## Shares, embeds and old links

| # | Steps | What should be seen | Production | How | v2 |
| --- | --- | --- | --- | --- | --- |
| L1 | Open a share of each kind: line, bar, table, key number, text, canvas, conversation and search, live and snapshot | The same figures as in Studio, a date, sources, and the data as a file | Same | B | local, searches yes |
| L2 | Put each embed code in a plain page of another site, at 343, 700 and 1100 px, with and without its script | The card fills its frame, follows the page's width, and shows its fallback without the script | Same | B | local |
| L3 | Open the saved list of version 1 addresses: every live share, twenty cards, a snapshot, `/s/`, `/embed/`, `/v/`, `data.csv`, and a Library page | Each opens with its old figures | Same | B | no |
| L4 | Open a withdrawn share, a removed link, an address that never existed, and a share whose data was taken down | Each says what happened, and shows no figure | Same | B | local |
| L5 | Change a source figure behind a live share, run the daily Job, and open it | The live page moves and the snapshot does not | Same | S | local |

## Library and graph explorer

| # | Steps | What should be seen | Production | How | v2 |
| --- | --- | --- | --- | --- | --- |
| B1 | As an administrator, publish from Studio. Edit, set topics, replace and withdraw it. Search and filter the Library | The page, its chart, its data, its citation and its embed work. A withdrawn page leads to its replacement | Same, for administrators alone | B | local |
| B2 | Signed out, open `/library` and a Library page | 404, since the Library is closed to the public in both | Same | B | yes |
| B3 | With an account of an admitted domain, open `/graph-explorer`: search, follow links, open the value tree and the check sheet | The counts and names are those of production for the same data release | Same | B | local |

## Public API, keys and libraries

| # | Steps | What should be seen | Production | How | v2 |
| --- | --- | --- | --- | --- | --- |
| P1 | With a key and without, call each `/v2` route once from the contract: ask, define, build, rows, files, components, shares, the graph, and jobs | Each answers as the contract says | New | S | Without a key yes, with one local |
| P2 | Follow the documentation's quickstart by copying each block. Use "Try it" on three routes | Each block runs as printed | The blocks call `/v2` | B | yes |
| P3 | Send a wrong, repeated, foreign and deleted key, an unknown parameter, and more calls than the limit | 401 or 400 with the reason, and 429 with the time to wait | An unknown parameter was ignored | S | yes, a deleted key local |
| P4 | Call the version 1 routes that people use, from the request log | The same answers as before the switch, with `Deprecation` and `Sunset` | Same answers | S | yes |
| P5 | Install the Python release in an empty project. Run every recipe of its README, the command line, and the live tests. Open a dataset saved by the version people have today | Every recipe prints what the README shows | New names, in its changelog | S | yes |
| P6 | The same for the TypeScript release, in Node and in a browser page | As P5 | New names, in its changelog | S | yes |
| P7 | Run the library versions that people have today against the site | They work as before the switch | Same | S | yes |

## Assistants

| # | Steps | What should be seen | Production | How | v2 |
| --- | --- | --- | --- | --- | --- |
| M1 | Connect Claude, ChatGPT and Claude Code to `/mcp` by following the documentation | Each lists the tools. A connection made before the switch works after it, or the notice says to reconnect | The tools have new names | H | no |
| M2 | In each, ask for a figure, a ranking, a comparison, a chart and a file | The right figure with its source, a chart that opens, and a file that downloads | Same | H | no |
| M3 | Call each tool once by script, with a wrong argument too, and load each skill | An answer, or a refusal that says how to correct the call | Same kinds of answer | S | yes |

## Documentation

| # | Steps | What should be seen | Production | How | v2 |
| --- | --- | --- | --- | --- | --- |
| D1 | Open every page of `/docs`, its tabs and menu, the search, the copy buttons, the figures, the status page and the blog feed | Each opens, and each link leads to a page that exists | The pages describe `/v2` | B | yes |
| D2 | Open every documentation address that production has | It opens or redirects to the page that replaced it | Same addresses | S | yes |
| D3 | Read each page that names a button, a limit, a file or a tool beside the product | The words are those on the screen | Same | H | yes |

## Jobs and usage reports behind the products

| # | Steps | What should be seen | Production | How | v2 |
| --- | --- | --- | --- | --- | --- |
| J1 | Start every scheduled Job of `apis`, `ai` and `website` by hand, then run L1 and A3 again | Each succeeds, and nothing that people made has stopped | Same | S | Those that exist there |
| J2 | Publish a data release, and wait for the search catalogue | Get Data, a live share and the sources page show the new figures, and the site answers all the while | Same | S | yes |
| J3 | After the other lines, read the site's events and the request log of the run. Compare their names and fields with those that the models of `analytics` read | Each question, download, share, key call, Studio turn and assistant call is there once, in a form that a model reads | The usage reports read production alone, so watch each one there after the release | S | Request log only |

## What the owner or a colleague does

About two and a half hours, in one sitting, with W6, S1, S10, A1, A7, M1 and M2 on dev:

- Sign in with three test accounts on separate inboxes, pass the bot check once as a guest, and save the sessions. An account of an admitted domain for B3 and an administrator for B1 are among them.
- Allow one test account on production, and add its address to `INTERNAL_ENG_EMAILS` there.
- Connect the assistants, which needs accounts with Claude and OpenAI.
- Open the lines under "Browsers" on two phones.
- Look through the pictures of both sites, and accept in writing each difference that is meant.

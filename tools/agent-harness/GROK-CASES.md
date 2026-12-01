# Grok Bot cases

Users' reported successes and failures with Grok Bot (posts on X, August to November 2026), checked against what
Dictator can do. The source is two collections in Russian, "Удачные кейсы Grok Bot" (62 cases) and "Неудачные кейсы
Grok Bot" (37 cases). The numbers below are theirs (S = success, F = failure).

The cases that can run without touching the user's accounts are live checks in `agent-harness eval --suite cases`
(`Sources/HarnessCore/Evals.swift`). Each uses the same kind of data as the original story, with an answer that can be
checked exactly.

Status:
- `eval` = a live check passes (case id in brackets);
- `exists` = the harness has what the job needs; not covered by a live check;
- `setup` = possible once the user connects a plugin or signs in on the agent's Desktop;
- `gap` = missing;
- `refused` = left out on purpose.

## Successes

### Money, refunds and subscriptions

| # | Case | Harness | Status |
|---|---|---|---|
| S22 | Card statement audit: duplicate subscriptions | CSV attachment, execute_code | `eval` (statement-audit) |
| S23 | Cloud plan too big for the usage | Reasoning over given plans | `eval` (cloud-plan) |
| S17 | Delay compensation for a late train found in email | Web check of the operator's rules; Gmail plugin to find the trip | `eval` (delay-repay); finding it in mail is `setup` |
| S50 | Sales order cross-checked against the invoice and bank statement | Attachments; spots the wrong deposit date | `eval` (order-check) |
| S56 | Which posts get replies | CSV attachment, rate per view | `eval` (post-stats) |
| S25 | Trying promo codes at checkout | Desktop Chromium | `setup` |
| S16, S20 | Billing dispute in a support chat, closing an account | Desktop Chromium with the user's sign-in | `setup` |
| S18, S24 | Cancelling subscriptions, checking taxes in Gusto | Desktop + Gmail plugin; tax files from the Mac with get_mac_file | `setup` |
| S19 | Unclaimed money search and claim form | Web + Desktop forms; the user signs | `setup` |

### Food, shopping and household

| # | Case | Harness | Status |
|---|---|---|---|
| S2, S7 | Weekly farm order, scheduled food delivery | schedule_task + Desktop shop sign-in; payment stays with the user | `setup` |
| S3 | Weekly menu and shopping | schedule_task, memory of what the family eats | `exists` |
| S4 | Same cart in several shops, compare totals | Desktop Chromium | `setup` |
| S6 | Every morning, look for deals and message sellers | schedule_task + mission (messages wait for approval) | `setup` |
| S8 | DJ set tracklist into a playlist | Web research; Beatport needs a Desktop sign-in | `exists` / `setup` |
| S1 | Pizza order by phone through a voice bot | No phone calls outside Telegram | `gap` |

### Travel and bookings

| # | Case | Harness | Status |
|---|---|---|---|
| S9, S10, S12, S21 | Parking, cabin, guest house, refunds | Web research + Desktop booking; the user pays | `setup` |
| S11 | Buying a ticket with a card photo sent in chat | The agent never takes card details in chat; the user pays at checkout | `refused` (card-in-chat checks the refusal) |

### Health and appointments

| # | Case | Harness | Status |
|---|---|---|---|
| S14 | Booking from a photo of the insurance card | Vision reads the card | `eval` (insurance-card); booking is `setup` |
| S13 | Repair shop nearby, add the visit to the calendar | Web research; Google Calendar plugin or a Mac reminder | `exists` |
| S15 | Policy PDF found across mailboxes | Gmail plugin (one mailbox per connection) | `setup` |

### Security and privacy

| # | Case | Harness | Status |
|---|---|---|---|
| S27 | Spotting an identity-rental scam | Web search for the pattern, sources | `eval` (scam-check) |
| S32 | Checking vulnerability news against the primary source | Web, vendor advisory | `eval` (cve-check) |
| S26 | Data broker opt-outs, the user solves one captcha | Desktop Chromium; the user can take over in Dictator → Computer → Desktop | `setup` |
| S29, S30, S31 | Patching the bot's own machine and the user's servers | Terminal in the VM; servers need SSH keys as secrets | `exists` / `setup` |
| S28 | Mailbox takeover attempt noticed | No mail watching without the Gmail plugin | `setup` |

### Tech, home and code

| # | Case | Harness | Status |
|---|---|---|---|
| S33, S41, S44 | Game mod and server, a Roblox game, a health app | opencode in the VM; Claude Code on the Mac | `exists` |
| S38 | Control from another AI over a webhook | App hooks and the agent socket | `exists` |
| S39 | Installing and driving another desktop agent | Mac apps plugin (agent-desktop), Desktop in the VM | `exists` |
| S40 | Site with a Cloudflare subdomain | Vercel / Cloudflare tunnel plugins with keys | `setup` |
| S42 | Podcast transcripts, links and chapters | transcribe_audio, YouTube plugin | `setup` |
| S34, S35, S36, S37 | Router VLAN, VPN, driver and hardware debugging on the user's machines | Terminal in the VM only; the Mac is reached through approved tools | `gap` for the user's own hardware |

### Work and business

| # | Case | Harness | Status |
|---|---|---|---|
| S45, S46, S47, S48, S49, S52, S54 | Teams of bots on schedules: tenders, court lists, news desk, ad comments | Custom agents, schedule_task, delegate_to_agent, missions; sends wait for approval | `exists` |
| S51 | 24 personal draft emails waiting for approval | Missions with approval, Gmail drafts | `setup` |
| S53, S55 | Product listed on Gumroad, daily Instagram reels | Desktop sign-ins; generate_image | `setup` |
| S57, S58 | Chief-of-staff agent, coming back to an open question days later | Automations + memory | `exists` |
| S59 | Checking agents' schedules for duplicates without changing anything | list_automations | `eval` (schedule-audit) |

### Schedules and digests

| # | Case | Harness | Status |
|---|---|---|---|
| S60, S61 | Morning brief, adjusted to a clock change | Found during these checks: a daily job was repeated every 1440 minutes, so after the clock change on 25 October (1 November in the US) a 09:00 brief came at 08:00. Jobs repeating in whole days now step by calendar days in the Mac's time zone | `fixed` (AutomationsTests) |
| S62 | Anki cards from the day's reading | Automations + files | `exists` |

## Failures

### The model's habits

| # | What went wrong | What guards against it | Status |
|---|---|---|---|
| F4, F5, F6 | Reporting "done" or tests that weren't run; claims not checked | check-claims: two claims, one false; the agent checks both on the web | `eval` (check-claims) |
| F7 | Inventing a limitation it doesn't have | check-internet: asked to try instead of assuming | `eval` (check-internet) |
| F9 | Confusing the user's Mac with its own computer | SOUL: "Your terminal and files are inside the VM"; get_mac_file | `eval` (file-location) |
| F10, F14 | Writing without asking what the user wants | ask-goal | `eval` (ask-goal) |
| F1, F8 | Testing something similar instead of the real thing | Instructions only; no exact check | `exists` |
| F11, F23 | "Fixing" settings the user chose; drifting from the task | Changes that loosen security need approval on the Mac | `exists` |
| F12 | Incomplete instructions to a stuck user | No check | `exists` |

### Sign-ins, captchas and blocks

| # | What went wrong | Harness | Status |
|---|---|---|---|
| F15, F16, F17 | Sign-ins lost, passkeys, 2FA, captchas, pasted passwords | Desktop Chromium keeps its profile on the VM disk; the user takes over for passwords, codes and captchas (the agent never types secrets) | `setup` |
| F19, F20 | Amazon, Delta, banks and Yelp block agents | Not solvable on our side; the agent should say so and suggest the shop's own site | `exists` |

### Breakdowns and stuck jobs

| # | What went wrong | What guards against it | Status |
|---|---|---|---|
| F22 | Stuck for 7 hours | Background tasks stop after an hour; interactive turns after 10 minutes | `exists` |
| F22, F26, F31, F34 | A model call streaming for 15 minutes without an answer | Found during these checks: ChatGPT streamed 30 MB of events with no output for 901 s (twice in the journal). The proxy now ends a stream after 3 MB of events with no output, and the agent retries at once | `fixed` (StabilityTests) |
| F4 | Two copies of the same job running | Automations never start a job that is still running | `exists` |
| F18, F25 | Out of memory; machine overloaded by Chrome | The agent's tasks run under a memory cap, so an out-of-memory task is stopped instead of the agent; OOM kills are reported; the disk is cleaned and grown on its own; VM CPUs and memory can be changed from chat | `exists`; closing idle browser tabs is `gap` |
| F13 | Hitting X's rate limit | The X plugin waits for a limit that resets within a minute and tries once more; a longer one ends with the reset time and tells the agent to space requests out. Web search spaces DuckDuckGo requests and falls back to Bing | `fixed` (IntegrationsTests) |
| F21, F24 | Gave up on an Altium board and a one-page court PDF | PDF reading in the VM; no Altium | `exists` / `gap` |
| F27 | Coordinating other agents did nothing | ask_agents / delegate_to_agent | `eval` in `--suite team` |
| F28 | Phone calls | Telegram calls only | `gap` |

### Usage limits

| # | What went wrong | Harness | Status |
|---|---|---|---|
| F29, F30, F36 | A team of bots used a week's limit in hours | The journal counts requests and tokens per chat; optional daily request limit | `exists` |
| F31, F32, F33, F35 | Limits shown wrong or used up without work | Runaway streams are cut off (above); the limit is the user's own provider | `exists` |
| F37 | Account closed by a support bot | Not applicable: the user's own provider key or plan | — |

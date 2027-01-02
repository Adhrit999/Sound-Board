# Sound Board: handoff

## START HERE: V1.0 Gold Master (2 January 2027)
Code is feature complete. Do not add features before real studios are using it. Where older sections below disagree with this one, this one is right.

### Launch checklist (in order)
- [ ] Phone, live site: apply with a second Google account, approve as founder, claim from the prompt. Generate a link for an unowned studio and claim it while signed out.
- [ ] Phone: book, accept, PIN check-in, chat, review. Open the Receipt; try Copy summary and Print / Save PDF.
- [ ] Phone: Workspace > Reports as founder and as a studio owner (four insight cards). Confirm staff do not see them.
- [ ] Turn off coupon `TEST10` before real customers (it is active, 10% off).
- [ ] Decide on the sample owner of "Analog Attic" and the demo bookings.
- [ ] Replace the 18 placeholder photos with real ones; then turn off the sample banner and remove unsigned samples.
- [ ] Set the support email (Workspace > Settings).
- [ ] Supabase: take a database backup; turn on leaked password protection (or disable email sign-up).
- [ ] 2-step verification: Supabase, GitHub, Vercel, founder Google account.
- [ ] Agree with studios who pays the 5% referral / loyalty discount.
- [ ] Have someone qualified read Privacy and Terms.

### Architecture
- Static front end in `index.html` (plus `sw.js`, `manifest.webmanifest`), built by `node build.js` into `public/`, hosted on Vercel. Env: `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`, `VITE_GOOGLE_MAPS_API_KEY`.
- `api/studio-preview.js` serves `/s/:slug` link previews (rewrite in `vercel.json`). `api/create-order.mjs` and `api/payment-webhook.mjs` are Razorpay, switched off.
- Supabase project `jolbbqojlfbfkehvvana` (Singapore): Postgres, Google sign-in, storage, realtime. Edge Functions `moderate`, `help`, `send-push` live only in Supabase, not in this repo.

### Security model
- Rules are enforced in the database (row access rules, triggers, checked functions), not in the page.
- One founder (`founder_lock`). Studio owner = `studios.owner_id`. Staff: manager, editor, view only. Platform team: limited roles.
- `guard_studio`: only the founder changes owner, publish, pause or cover. The one exception is a valid claim.
- Banned users and replaced logins are refused.

### Since Phase 90
Vacation mode; unowned-studio alerts; anti-bypass chat; WhatsApp previews and share links; friend referrals (at most 2 referrer rewards); push notifications; studio claim links; session receipts; IST slot lock, past and midnight guards; saved base rate; owner 30-day insights. Phase 98 skipped (`sw.js` already network only).

Rules for builders: read this section and the last 10 entries; grep `index.html`; run `node build.js`; apply SQL with Supabase MCP; ZIP only changed files.

## Working agreement
- One builder holds the code at a time.
- Each task ends with an upload to GitHub and an updated `HANDOFF.md`.
- The next builder starts from a fresh ZIP of GitHub (`Code → Download ZIP`), never from files kept from an earlier turn.

## Project
Studio booking for musicians in Bengaluru. Repo `Adhrit999/Sound-Board`. Static front end, Supabase (project `Sound-Board`, ref `jolbbqojlfbfkehvvana`, Singapore), hosted on Vercel. The six studios are samples. The owner will not contact studio owners until the build is finished.

## Folder structure (flat)
A `src/` restructure was built and then **dropped** at the owner's request. Do not apply it.

| Path | What it is |
|---|---|
| `index.html` | The whole front end (about 7,800 lines) |
| `build.js`, `vercel.json` | Build into `public/`, fill `__VITE_...__` placeholders, security headers |
| `manifest.webmanifest`, `sw.js`, `icon-*.png` | Installable app |
| `api/create-order.mjs`, `api/payment-webhook.mjs` | Razorpay, switched off |
| `phase4…15_*.sql` | Database history. All already applied |
| `ROADMAP.md`, `PHASE4_DEPLOY.md` | Plan (partly out of date) and old deploy notes |

Vercel variables (names only): `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`, `VITE_GOOGLE_MAPS_API_KEY`. For payments: `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`.

`index.html` has one large main script, then smaller scripts near the end: dashboard overview and payments, listings/search/applications, workspace, session length, email-form hiding, and Back-button navigation (keep it last). Some wrap earlier functions (`confirmBooking`, `openBookingConfirmation`).

## What has changed
- Bookings: date fix for India, availability and double-booking checks, 1 to 4 hours, breakdown, policy, reference, customer note.
- Accounts: Google sign-in only on the live site (the email form never checked passwords).
- Reviews (completed bookings only), favourites, notifications, announcements, bug reports.
- Auto-complete, request expiry, 12-hour cutoff on confirmed bookings.
- Listings load from the database, availability search, studio applications (approval makes a draft studio at ₹500; verifying publishes it).
- Founder and studio workspaces (sidebar), with an Activity log for founder.
- Fixed: booking totals shown as "/hr", calendar export ignoring session length, Back stepping through every workspace section (sections are now deliberately not history entries).
- Stage 3, part 1: per-time prices, coupon codes (1 to 50 percent), monthly reports with CSV, in the workspace. `quote_booking()` is the only place a price is worked out.
- Privacy, Help, About, Terms, Licenses rewritten; Back button works.
- Escaping and security fixes; payment groundwork.

## Database (live)
- Tables used: `profiles`, `studios`, `bookings`, `studio_blocked_slots`, `studio_photos`, `reviews`, `favorites`, `notifications`, `feedback`, `studio_applications`, `audit_log`, plus an owner whitelist and page views.
- `bookings` added: `payment_status`, `payment_order_id`, `payment_id`, `paid_at`, `hours`, `customer_note`; `time_slot` must be `HH:MM`.
- `studios` added: `phone`, `hours`, `capacity`, `slots`, `slot_prices`. New table `coupons`; `bookings.coupon_code`.
- Triggers enforce price, allowed status changes, payment fields, slot overlap, cutoff, notifications, audit.
- `booking-housekeeping` runs every 15 minutes (pg_cron). Times are Asia/Kolkata.
- **`schema.sql` and phases 2 and 3 were never committed**, so the database cannot be rebuilt from the repo.
- Free plan: the project can pause when idle, and then bookings fail.

## Tested
- Database rules, in rolled-back transactions: booking, overlap, price, cutoff, roles, payment fields, reviews, applications, audit, anonymous and ordinary-user access.
- Browser, with a **stubbed** Supabase: Back button, founder workspace sections, escaping, reschedule date, session total and reference.
- The owner reported earlier versions working on the live site.

## Untested or unfinished
- Stages 2 and 3 on the live site: a real multi-hour booking, saving prices, creating and using a code.
- Studio cards still show the base rate only. Rescheduling keeps the originally quoted price. Coupons have no usage limit.
- Studio-owner workspace, workspace action buttons, owner editing, application approval in the UI, installing on a phone.
- Payment code has never run against Razorpay.
- Slot greying checks one hour only, so a longer booking or a reschedule can be rejected at confirm time.
- A founder or owner cancelling a booking does not notify the customer. Rescheduling does not notify the owner.
- Not built: add-ons, QR check-in, email or WhatsApp messages, AI help, account deletion, rate limits, automated tests, separate test database, backups.
- Support email not yet provided. Terms and Privacy need legal review.

## Next: rest of stage 3
Opening hours per weekday, staff accounts with limited access (design the permissions first), coupon usage limits.

## Rules to follow
**Code**
- Keep the single `index.html` unless the owner asks otherwise.
- Escape all user data: `esc()` for HTML, `escJs()` inside inline handlers, `clean()` for studio listing text.
- Use `localDate()` for calendar dates, never `toISOString().slice(0,10)`.
- Supabase returns `{ error }`: use `must()` or check it, and use `.select().single()` when exactly one row must change. Show success only after the server agrees.
- No invented data in live mode. Demo data only when `!BACKEND_ENABLED`.
- Never paste keys into the code. Pin external script versions.

**Database**
- The database enforces permissions and prices, never the browser.
- New tables need RLS, policies **and** explicit grants.
- `security definer` functions: set `search_path`, check the caller, revoke from `public` and `anon` unless meant to be public.
- Test rules inside `begin … rollback`. Changes go straight to the live database, so add rather than destroy, and tell the owner first about anything risky.
- Add each change as the next `phaseN_name.sql`.

**Design**
- Use the existing CSS variables (dark theme, teal and amber), existing classes and plain wording.
- Check phone (390px) and desktop widths.
- New screens and popups must work with the browser's Back button.

**With the owner**
- Short, plain answers. They upload through the GitHub website: give a ZIP of only the changed files and say whether to run any SQL.
- Say what was and wasn't tested.

## 30 December 2026: weekly repeat bookings
- `phase23_weekly_repeat.sql` is applied. `book_series()` makes 2 or 4 bookings in one transaction; `studios.recurring_discount_pct` (0 to 25) is set in the workspace under Pricing. A series counts as one toward the 3-booking limit; one active series per user; discount and coupon never stack.
- Database self-test passed (rolled back). Screen not tested in a browser.
- Known gap: cancelling weeks keeps the discount on the remaining ones.
- Next: add-ons, then VIP and loyalty, then Part B (gear filters, audio, "From ₹X/hr", achievements). Owner also wants: premium checkboxes and alignment, calendar clean-up, filter/sort, fuller List Your Studio page, search suggestions and history, phone menu for dashboards. Check which the earlier batches already fixed.

## 30 December 2026: add-ons, studio loyalty, discount gap
- `phase24_addons_loyalty.sql` is applied and its database self-test passed (rolled back).
- Add-ons and the loyalty switch are set in the workspace under Pricing. Loyalty: 5% after 5 completed sessions at that studio, 10% after 15; discounts never stack; add-ons are not discounted.
- A series cut below 2 weeks by the customer loses its repeat discount (unpaid bookings only).
- Cards show "From ₹X" when a time is cheaper than the base rate. Premium checkbox styling added.
- Not browser tested. Next: VIP, check-in PIN, WhatsApp button, then Part B and the UI list.

## 30 December 2026: PIN, WhatsApp, gear, achievements
- `phase25_pin_gear.sql` is applied. Confirmed bookings get a 4-digit PIN. Gear is set under Pricing and filtered by chips on Studios. 15 badges on Profile. Not browser tested.
- Left: VIP (grant/revoke, 15% off, limit 8, 8-week series), audio previews, then the owner's UI list: calendar, filter/sort and custom shortcuts, search suggestions and history with remove, List Your Studio details, blank-input checks on every button, phone menu for dashboards, logo and favicon match, logo goes home, spacing, black-and-gold everywhere, dropdown arrows, pointer cursor on text fields. Check which earlier batches already fixed.

## 30 December 2026: VIP and room samples
- `phase26_vip_audio.sql` is applied (VIP protection test passed). VIP is granted in the founder workspace under Settings, by email: 15% off, 8 upcoming bookings, 8-week series. Audio samples are uploaded under Pricing (bucket `studio-audio`). Upload and playback not tested.
- Removing a sample leaves the file in storage.
- UI list checked in code only: logo to Home, search history removal, custom filters, phone menu are present. Spacing, arrows, cursors and logo/favicon match need a look on screen.
- All of Part A and Part B is now built. Next: browser testing on phone and laptop.

## 30 December 2026: screenshot fixes and badges
- Live migration `phase27_badges_reviews` (SQL in `phase27_badges_reviews.sql`): featured_badges, public_badges(), studio_reviews_v2(), review text required, one blank review deleted.
- PIN pass on Home and Profile, medal badges with unlock animation, up to 2 shown on reviews, tap for member badges. Gear chips behind a Gear button. Not browser tested.
- Confirmations (cancel, decline, delete account, remove sample, revoke VIP) use one Yes/No popup, `askYesNo()`. Use it for any new confirmation.

## 30 December 2026: screenshot fixes, check-in, security
- `phase28_seen_badges.sql`: achievement popup on Home only, once per account. PIN strip, Studios search dropdown, Clear all in shortcuts.
- `phase29_check_in.sql` then `phase30_security.sql`: PINs in `booking_pins` (customer only), studio types the PIN (`check_in_v2`, 5 tries), owners cannot edit customer booking details, no self-reviews, founder-only studio delete, staff notices.
- Owner guard and staff notices not tested with real owner or staff accounts.

## 30 December 2026: whole-site audit
- `phase31_hardening.sql` applied: booking time, horizon and published checks; page view limits; reviews readable only by writer and founder; founder check-in unlock; search paths and trigger grants. Webhook checks the amount.
- Checked: database policies and Supabase advisors, escaping, API files, headless load in demo mode at 390 and 1366 px (no script errors or overflow). Signed-in screens not browser tested.
- Open: no backups or test database (cost/plan), payments never run, PostGIS sits in `public`, leaked password protection off (Google sign-in only).

## 30 December 2026: commission tracking
- `phase33_commission.sql` applied. Workspace > Commission: 10% of completed sessions per half month, founder marks received and sets a free period; owners read only. Studios cannot cancel a started session. PIN card never shows "null".
- Not tested signed in. Vercel Hobby does not allow commercial use: move hosting or go Pro before launch.

## 30 December 2026: stage 1 fixes (branch `fix/stage-1`)
- `phase34_stage1_fixes.sql` is applied to the live database: empty-PIN check-in closed, blank announcements rejected, gear limited to the app's list.
- Front end, on the branch until merged: wrong-PIN lock reset shows only when locked, all of today's PINs listed, undo for manual "paid", Studio Dashboard hidden from customers, blank username and announcement rejected, picture and gear escaped, workspace alignment. Webhook checks currency and captured status.
- Checked: build, headless load at 390 and 1366 px in demo mode (no script errors). Signed-in screens not tested.
- Reviewed, no change: PIN race (the booking row lock already makes attempts run one at a time).
- Next, stage 2: advance payment by UPI QR, booking-limited chat. Stage 3: verification and public profiles (includes reviewer IDs exposed by `studio_reviews_v2`), moderation. Stage 4: staff permissions, one session per account.
- Open: partial series pricing, founder email auto-role. Hosting stays on Vercel (owner decision).

## 30 December 2026: stage 2, advance and chat (branch `fix/stage-2`)
- `phase35_advance_chat.sql` is applied: `studio_upi`, `booking_advances`, `booking_messages` and their functions.
- Advance is 50% to the studio's own UPI ID (set under Pricing). Customer enters the UTR; the owner or founder confirms. The app cannot verify the payment, and unpaid advances do not cancel a booking. Refunds are between studio and customer.
- Chat per booking, text only, closes 24 hours after the session. Blocks phone numbers, links, UPI IDs, app names and a short abuse list. A determined user can still get round a word filter.
- QR uses qrcodejs 1.0.0 from cdnjs, loaded only when needed.
- Checked: database rules in a rolled-back transaction; popups and Back button at 390 and 1366 px with a stubbed backend. Not tested: signed in on the live site, real QR scan, owner and staff screens.

## 30 December 2026: stage 3, verification and profiles (branch `fix/stage-3`)
- `phase36a` (`profiles.profile_public`) and `phase36_verification_profiles.sql` are applied.
- Verified = at least one PIN check-in. Unverified: 1 upcoming booking, no weekly repeat. Verified: 3, a series counts as one, 2 or 4 weeks.
- VIP is off by owner decision: `is_vip()` returns false, grant panel removed, columns kept.
- Usernames are now stored in the database and unique ignoring capitals. Member profiles for signed-in users, with a hide switch.
- Word filter on reviews, usernames and studio text. Studio photos need founder approval (Workspace > Settings). Audio samples are not moderated; pictures are not scanned automatically.
- Checked: booking limits, weekly booking, usernames and profile in rolled-back transactions; popups with a stubbed backend. Not tested signed in on the live site, photo upload or approval.
- Next, stage 4: staff permissions (view, editor), one session per account, studio owner account protection (2FA, alerts).

## 30 December 2026: stage 3 fixes, part 1 (Messages and Profiles tabs)
- `phase37_inbox_search.sql` is applied: `search_members()`, `my_chats()`.
- New sidebar tabs: Messages (open/closed, NEW marker stored per browser) and Profiles (search as you type). Member search removed from Settings.
- Still open from the owner's list, before stage 4: chat reports with screenshots, chat on the studio side as a full view, personal coupons in chat, QR opening the chat automatically without a UTR step, unpaid-booking expiry, founder and studio calendar rebrand, spacing pass, series pricing, founder email role.

## 30 December 2026: stage 3 fixes, part 2 (reports, QR without UTR)
- `phase38_reports_advance.sql` is applied: `chat_reports`, `file_report()`, private bucket `report-proof`; `confirm_advance` no longer needs a UTR (`claim_advance` is now unused).
- A live booking sends a first chat message and opens the QR. Report button in each chat; Messages > Reports.
- Not tested signed in. Open: unpaid-booking expiry, personal coupons in chat, calendar rebrand, spacing, series pricing, founder email role.

## 30 December 2026: workspace calendar redesign
- Founder and studio workspace Calendar: week agenda and month grid (front end only, no SQL). Tested with sample rows at 390, 820 and 1366 px.
- Not changed: classic studio dashboard calendar, wider spacing pass.
- Open: spacing pass, personal coupons in chat, unpaid-booking reminder, series pricing, founder email role.

## 30 December 2026: full-screen chat, profiles off, sessions (stage 4 started)
- `phase39_chat_header_sessions.sql` is applied: `chat_header()`, `claim_session()`, `session_current()`; execute revoked on `public_profile` and `search_members`.
- Owner decision: no member profiles until the community phase. Studios see a customer's verified status and attended/cancelled counts in chat and on the booking.
- Latest login wins: checked every 15 s by the app. This is not enforced by database policies yet, so it is not a security boundary.
- Chat tested with stubbed data at 390 and 1366 px. Not tested signed in.
- Stage 3 still open: personal coupons in chat, unpaid-booking reminder, series cancellation pricing, founder email role, wider spacing pass, signed-in testing.
- Stage 4 still open: staff permissions, server-side session enforcement, owner account protection.

## 30 December 2026: stage 3 code items closed
- `phase40_stage3_close.sql` is applied: stronger word filter, founder no longer auto-assigned by email, series cut below two loses `series_id`, read receipts, one-use personal codes from chat, 30-minute advance reminder (pg_cron).
- Chat: back arrow, search, date dividers, Sent/Read, quick replies, booking strip with Pay advance or Send discount code.
- Filter tested on sample words. Coupons, receipts, reminder and series change not tested end to end. Nothing tested signed in.
- Still needs: signed-in testing, spacing check from screenshots, automatic picture scanning (needs a moderation service).

## 30 December 2026: stage 4, staff roles
- Owner confirmed stage 3 works. The one abusive chat message was deleted.
- `phase41_staff_roles.sql` applied: viewer / editor / manager, enforced in the database; set under Team.
- `phase42` (live only, fold into the next SQL file): `confirm_advance` failed with "title is ambiguous" since phase38; variable renamed to `v_title`.
- Role rules tested in rolled-back transactions. Team screen not tested signed in.
- Stage 4 still open: server-side single-session enforcement, owner account protection (2FA, login alerts).

## 30 December 2026: chat input and hidden popup messages
- Fixed: the chat's message box variable pointed at the "Search chats" field, so quick replies landed in search and Send/Enter did nothing useful (since phase37 UI).
- Fixed: toast messages (including send errors) were hidden behind full-screen popups. The toast now moves into the open popup; use `rescueToast(d)` when removing a dialog.
- A half-typed message is cleared when switching chats.
- `phase42_confirm_advance_title.sql` added to the repo. Already live, do not rerun.
- Checked: stubbed-backend browser test at 390, 820 and 1366 px; no duplicate IDs or missing click handlers. Not tested signed in on the live site.
- Rule: inside a popup with several inputs, select by class or container, never `querySelector('input')`.

## 30 December 2026: one login at a time, server side
- `phase43_session_enforcement.sql` is applied: a PostgREST pre-request check refuses a session older than the one that last claimed the account. Storage upload and delete are covered too. Realtime and `api/` are not.
- Rule tests passed in a rolled-back transaction. No live request had been seen after applying when this was written: open the site signed in and confirm it loads.
- If everything fails to load, run the UNDO lines at the top of the SQL file.
- Stage 4 still open: owner account protection (2FA, login alerts).

## 30 December 2026: owner account protection (stage 4 closed in code)
- `phase44_login_alerts.sql` is applied: a new login by the founder, a studio owner or staff adds a "New sign-in" notification. It only sees logins made through the site, and it is an in-app notice, not email.
- Workspace Today shows an optional 2-Step Verification suggestion with "Don't show again". Owner decision: suggest only, never force.
- Checked: alert rules in a rolled-back transaction; tip shows and hides at 390, 820 and 1366 px. After phase43, 17 live API requests all returned 200. Not tested signed in with two real devices.

## 30 December 2026: spacing and landing view
- Front end: one spacing rhythm for both workspaces, curved amber card borders removed, tables become cards on phones, classic dashboards restyled, a scrolling public homepage (`#intro`) before sign-in (replaces `#landingView`).
- No musician or member profiles until the community feature (owner decision).
- `phase45_security_audit.sql` is already live; added to the repo for the record. Phases 43 and 44 are in the repo and live.
- Open: phone filter apply button, setup note timing and privacy text error noted by the previous builder.

## 30 December 2026: tight spacing pass
- Fixed headings touching buttons and cards on the homepage, stacked buttons on Privacy, and cramped title/subtitle pairs. Front end only.
- Checked by measuring neighbour gaps on the main screens, both workspaces and some popups at phone, tablet and laptop widths with a fake backend. Booking review/confirmation and booking popups were not covered.

## 30 December 2026: homepage depth, info pages, contrast
- Homepage: nav links, gear strip, studio band, FAQ, footer with About, Help, Terms and Privacy (same text as inside the app, shown in a popup).
- About and Terms rewritten; privacy text no longer says members can open profiles. Terms and Privacy still need legal review. No support email yet.
- Faint text darkened or lightened for readability; Daylight accent text darkened.
- Database: `plpgsql_check` run in a rolled-back transaction. The only reports were from the shared triggers `limit_rows` and `write_audit` (branched by table, so false positives). All 59 functions the app calls exist and signed-in users can run them. Nothing changed in the database.
- Checked by DOM measurement (spacing, contrast, sideways scroll) at phone and laptop widths, both themes, fake backend. Not covered: booking flow popups, signed-in live testing.


## 30 December 2026: outside debugger review
- `phase46_review_fixes.sql` is applied: `staff_decide` checks the editor role itself (viewers were already blocked by `guard_booking`); `claim_session` takes a per-account lock before comparing session age.
- Front end: on the live site, Switch account now goes through Google sign-in; Google always asks which account; account list values are escaped.
- Owner decision: payments are taken in person. Razorpay stays off and its two findings were not changed. CSP and offline-page findings skipped. The "missing" admin and studio functions exist in the live database.
- Checked: role and claim rules in a rolled-back transaction (the simultaneous-login race itself was not reproduced); account switch with a stubbed backend; build and demo-mode load at 390 and 1366 px. Not tested signed in.

## 30 December 2026: phone welcome page and wording
- Front end only, no SQL. Phones now use the laptop layout for the scrolling story (preview left, text right), show the menu links and use two-column cards. Welcome, sign-in and page title wording rewritten for all musicians, not only bands.
- Menu links no longer add history entries. Form fields are 16px on touch screens (stops iPhone zoom). Studios filter button no longer cut off.
- Checked in Chromium (demo mode) at 360, 375, 393, 820 and 1366 px. NOT tested in Safari, on a real iPhone or signed in.
- Sample studio descriptions stored in the database may still mention bands only; not checked.

## 31 December 2026: phone and tablet layout
- Fixed: founder dashboard overlap, check-in PIN card, chat quick replies, welcome story on phones, Exit button in the workspace (goes Home; "Open classic dashboard" still opens it).
- Tested in headless Chromium at 360, 393, 820 and 1440 px with a stubbed Supabase. Not tested in Safari or on real devices. Pricing, workspace Settings, booking detail screens and a live chat were not covered by the stub.

- Studios filters on phone/iPad are now one bottom sheet (desktop unchanged, pending owner approval). phase47 applied: customer is notified when "paid" is undone or the studio cancels a confirmed booking.

## 31 December 2026: advance refunds
- phase48 and phase49 are applied. A studio cannot cancel a booking with a recorded advance without a refund reference (or "never arrived", which files a report). Customer confirms the refund on Home > Advances and refunds, or reports it. The founder is not blocked.
- Flow tested in a rolled-back transaction. Screens checked once at 393 px with a fake backend. Not tested signed in.
- Limit: a customer who pays and never enters the reference, and whose studio never presses received, is not protected.

## 31 December 2026: refund follow-up
- `phase50_refund_followup.sql` is applied. Customers can add a missed advance reference for 7 days after a confirmed booking is cancelled. Hourly job: reminder after 1 day, founder report after 3 days (no answer, or not refunded). Report when a studio says "never arrived" twice in 90 days. A refund reference cannot be reused.
- Database tested in a rolled-back transaction (not the twice-in-90-days report). 24-hour rule rechecked. Screen checked only with a stubbed backend. Not tested signed in.
- Still impossible without a payment gateway: forcing a refund, or checking that a UPI reference is real.

## 31 December 2026: advance loopholes
- `phase51_advance_loopholes.sql` and a column grant (last line below) are applied. Closed: received/undo then "never arrived"; confirmed moved back to pending; studio deleted with advances open; late reference blocked by removing UPI or marking paid; automatic reports visible to customers. Every advance change is logged in `advance_events`. Founder report view shows booking details, history and a required resolution note.
- Database tested as studio, customer and founder in a rolled-back transaction. Report screen tested with a stub only. Not tested signed in on the live site.
- Open: a studio that keeps the booking but turns the customer away (customer must report within the chat window); UPI references cannot be verified; a late reference after 7 days is not accepted.

## 31 December 2026: permanent receipt history
- Applied live: `phase52_advance_history` and `phase52b` (summary in `phase52_advance_history.sql`). Full SQL is in the Supabase migration list, not in the repo.
- Home shows "Report a problem" for sessions with no PIN check-in (30 days). Not tested signed in.

## 31 December 2026: Refunds tab
- `phase53` applied: refund cases (studio cancel with reason, proof upload, customer confirm or dispute with statement, founder decision, studios overdue by 48h cannot take bookings). PDF allowed in `report-proof`.
- Database flow tested rolled back; tab tested with stub data. File upload, proof viewing and signed-in use not tested.

## 31 December 2026: refund fixes and statement privacy
- `phase54_proof_privacy.sql` and `phase55_refund_fixes.sql` are applied. Do not rerun. (phase53 SQL exists only in the Supabase migration list.)
- Fixed: a studio could open the customer's bank statement. There were 0 advances and 0 proof files when it was closed.
- Statement optional. New outcomes: Inconclusive, No refund due. Turned-away cases (Home > Advances and refunds). PDF uploads now allowed by the bucket.
- Block on new bookings: no proof 48h after the case opened; proof sent late; a dispute with a statement; or founder says the studio must pay. Lifted only by customer confirm or founder decision.
- Deletion: founder presses a button in Refunds for files settled more than 90 days ago (unused uploads after 7 days). No automatic job.
- Tested: database rules as founder, studio and customer in a rolled-back transaction. Screens with a fake backend at 390 and 1366 px. NOT tested: real file upload, opening or deleting a file, signed-in live use.
- Open: advances stay off until the signed-in test passes and a lawyer has reviewed. A turned-away session still counts for commission until handled by hand.

## 31 December 2026: case hardening (replaces parts of the entry above)
- `phase56_case_hardening.sql` is applied. `phase53_refund_cases.sql` now holds the real SQL.
- Inconclusive keeps the case open and the block as it was. Either side can add up to 5 pieces of evidence, private to that side and the founder.
- Closed: an unconfirmed customer payment claim could block a studio; replaced files could be deleted during an open case; a receipt could be reused across cases; unlimited uploads (now 10 a day); profile email could differ from the sign-in email.
- Deletions are recorded. Signed-in users can no longer read `booking_advances` directly; TRUNCATE revoked.
- The Analog Attic UPI ID was removed. No studio has UPI, so advances are off.
- Still open: a studio can keep trading by uploading a junk receipt on time until the founder decides; a studio that never presses received is not blocked automatically; storage reads do not check the one-login rule; anon can run some older functions (Supabase advisor); not tested signed in.

## 31 December 2026: payments off in the app
- `phase57_no_payments` is applied live (another builder; SQL is in the Supabase migration list, not the repo). Do not rerun.
- `phase58_search_path` applied: privileged functions now use `search_path = public, pg_temp`.
- Front end: Refunds tab, UPI setting, advance screens and wording removed; "Studio phone" button added; Terms say Sound Board is a directory.
- Direct UPI advance is not built. Not tested signed in.
- Next: trial consent, commission statements, frozen booking terms, attendance rules.

## 31 December 2026: direct UPI advance
- `phase59_direct_upi` applied: founder-only `set_direct_upi`, frozen `bookings.payment_snapshot`, `advance_ack_at`. UPI is off for every studio.
- No payment confirmation anywhere: "Mark paid" buttons removed. Old `advances_off` trigger remains on `booking_advances`.
- Database tested in a rolled-back transaction. Screens not tested signed in.

## 31 December 2026: screenshot fixes
- Book Now bar is sticky at the bottom; loading cover (`#boot`) hides the page until sign-in is restored; clearer phone messages; spacing for UPI fields and tick boxes. Front end only. Checked in demo mode at 627px, not signed in.

## 31 December 2026: wording and loading screen
- Tab title is "Sound Board". "Contact & payment" replaces "Studio phone". New animated loading screen. Demo-mode check only.

## 31 December 2026: live updates, phone, attendance prompt, UI
- `phase60_live_phone_attend` applied live: `notifications.booking_id`, `studio_phone()`, more tables in realtime.
- Open views refresh on database events and every 20 seconds (not while typing or with a popup open).
- Founder sets the studio phone in the UPI card. Attendance popup, full loading bar, time-button and booking-review spacing fixed.
- Checked in demo mode only. Signed-in live updates NOT tested.

## 31 December 2026: second screenshot round
- `phase61_phone_slots` applied live: 10-digit mobiles enforced, junk number removed, `slot_changes` live signal.
- Fixed: studio page shown unfilled after reload (blank calendar, empty Similar studios, dead photos button); gallery shows real images; times re-checked on return; recently viewed lasts 30 days and includes booked studios.
- Checked in demo mode only. Signed-in live times NOT tested. Sample studio pictures are random stock images.

## 31 December 2026: Home tidy-up
- Featured Studios is a sliding banner (verified first, then rating, up to 5).
- Report a problem moved to the laptop sidebar and Settings. PIN hides when the session ends; Home shows the PIN card only on the day. Demo-mode check only.

## 31 December 2026: banner, slider, studio page
- Festival banner is date-based. Lunar dates are listed for 2027 only: add 2028 in `seasonMessage`.
- Featured Studios: mouse drag, photo beside text on wide screens. Studio page: Back button, Studios tab highlighted. Demo-mode check only.

## 31 December 2026: banner rebuilt as cards
- Featured Studios is now a looping card row (3 / 2 / 1 per view) with arrows, mouse drag, pause on hover, and catch-up after a hidden tab. Photo viewer: mouse swipe no longer closes it.
- Test data: 18 rows in `studio_photos` (`picsum.photos/seed/sbtest-…`). Remove before launch: `delete from studio_photos where url like 'https://picsum.photos/seed/sbtest-%';`
- Checked in headless Chromium, demo mode, 393 and 1440 px. Not tested signed in or on real devices.

## 31 December 2026: photo speed, dots, touch, quick audit
- Viewer preloads photos and shows a spinner; uploads are shrunk to 1600px; banner does not re-centre under a finger; banner arrows hidden on touch; dot styles reset (underline cause not confirmed).
- Static check only (no browser run). Not tested on iPhone or iPad.
- Correction: `studio_reviews_v2` gives reviewer IDs only to signed-in users (public profiles), not anonymous ones.

## 31 December 2026: security audit
- `phase62_evidence_list.sql` applied: any signed-in user could list expired proof file names; now founder only. Not tested signed in.
- Reviewed: write policies, profile role guard, definer functions without a caller check, payment endpoints. No other change.

## 31 December 2026: studio page photo
- The hero shows the whole photo over a blurred copy (CSS only). Not tested in a browser.

## 31 December 2026: accessibility fixes
- Enter opens role=link menu items; both sliders have labels; darker accent text for active menu and sort items in light theme. Not tested in a browser. Other amber text in light theme not audited.

## 31 December 2026: keyboard pass
- Enter/Space now works on radio options; clickable divs/spans are made focusable buttons automatically. Static checks: no missing handlers, IDs, RPCs or tables. Not tested in a browser.

## 1 January 2027: notifications, push, loophole fixes, bans
Standing rule from the owner: update this file every time something is done.

**Live in Supabase (project jolbbqojlfbfkehvvana). Do not re-run.**
- 65: notifications for founders/owners/editor+manager staff; nightly cleanup (read 7 days, all 30 days).
- 66: booking lists not capped at 1000; `commission_summary()`.
- 67-69: web push (`send-push` edge function, cron every minute; reminders 24h and 1h, cron every 5 min; server grants). The function source is NOT in the repo.
- 70: only founder deletes studios; phone/link filter on booking notes; 3 reschedules max; studios cannot decline a confirmed booking, late cancel alerts founders; unpublish notifies booked customers.
- 71-72: ban with full lockout (`banned_users`, check inside `enforce_session`), one appeal, upcoming bookings cancelled, studios unlisted and relisted on unban.

**Website (index.html, sw.js):** Push alerts switch, 50-row "Show more", unknown distance hidden, price-change warning, Ban/Unban and appeals in Classic dashboard > Users, ban screen.
SQL records for the repo: phase66_to_69, phase70, phase71, phase72.

**Tested:** build check; on the database: note filter, ban block, unban, appeal, signed-out access; push sender returns 200.
**Not tested:** anything by clicking in a browser or on a phone, including push delivery, ban screen, reschedule limit, late-cancel and unpublish alerts.

**Deferred by owner:** Supabase Pro (realtime 200 limit), account-deletion history. IP banning not done on purpose.
**Open ideas:** server-side paging once bookings reach thousands; add-on price changes not covered by the checkout warning.

## 1 January 2027: crash fix, replies, missing notices
- Fixed: `allBookings()` called itself, so Today, Bookings, Calendar, Customers, Reports, both dashboards and Activity failed to load.
- Unpublished or deleted studios now leave the list, including the built-in sample entries. Ban screen restyled.
- `phase73_replies_and_notices.sql` is applied. Do not rerun. Support and reports: optional reply, reporter is notified. New notices: application approved/rejected, photo approved/rejected, studio verified, commission received, unban.
- Tested: database notices in a rolled-back transaction; screens with a fake backend at 390 and 1366 px. NOT tested: signed in live, push on a device, a real iPhone or Safari 12.

## 1 January 2027: suspend and restore
- `phase74_suspend_restore.sql` and phase75 (block bookings on unlisted studios) are applied. Do not rerun.
- Unban restores bookings the ban cancelled if still in the future and the time is free. Founder can Pause/Resume one studio (workspace > Studios); founder and owner still see it, marked "(not listed)".
- Tested: database ban, unban, pause, resume in rolled-back transactions; Studios screen with a fake backend. Not tested signed in.

## 1 January 2027: studio blocks, clickable notifications, Users tab, text and buttons
Branch `feat/blocks-notifications`. Live only after it is merged into the default branch.
- `phase76_studio_blocks.sql` is APPLIED to the live database. Do not rerun.
- Studio owner/founder can block a customer from one studio (workspace > Reviews, or a booking). Stops new bookings, reschedules, waitlist and chat outside a confirmed booking; declines pending requests. Confirmed bookings and reviews stay.
- One review per person per studio. Owner can report a review; founder removes it (Reviews or Support).
- Notifications (in-app and tapped push) open the related screen. A database trigger fills `notifications.booking_id`.
- Founder workspace has a Users tab (ban, unban, roles, appeals first). Classic dashboard still works.
- Small text raised to at least 11px (most to 12.5 to 14px). Action buttons are centred rounded rectangles.
- Tested: block, unblock, self-unblock refused, pending declined and notification linking in a rolled-back transaction; screens with a fake backend at 390 and 1366 px. NOT tested: review report/removal functions, signed in live, push tap on a device, Safari, tablet width.
- Not changed: classic studio dashboard has no block button. Users list shows 50 until searched, so an older account's appeal needs a search.

## 1 January 2027: single founder, platform team
Branch `feat/blocks-notifications`.
- `phase77_founder_lock_team.sql` is APPLIED live. Do not rerun. One founder, locked by a database trigger (`founder_lock`); "Make Founder" removed.
- Platform team: cofounder / moderator / support. Founder manages it (workspace > Platform team). Limits are enforced in `team_act`; founder ban/unban/pause/verify decisions cannot be reversed by the team for 30 days; `team_log` is append-only.
- `team_act` runs the existing founder function under the founder's identity for the one checked action. Never add an action without its own permission and target checks.
- "Change owner" label. Basement 9 test UPI (`meow@hdfc`) deleted at the owner's request.
- Tested: 16 permission and override checks in a rolled-back transaction; founder and co-founder screens with a fake backend at 390 and 1366 px. NOT tested: signed in live, two real people at once, moderator/support screens.
- Limit: whoever controls the Supabase, GitHub, Vercel or founder Google account can bypass app rules. Keep 2-step verification on all four.

## NEXT TASK (1 January 2027, 14:07 IST): owner's open request, not built yet
PRs #4 and #5 are merged. phase76 and phase77 are live. Do not rerun.

Owner's message, word for word:
> and bro i dont remember if it fixed and put limit to phone numbers, text and doesnt allow anywhere to click any button wthout something being filled, and what if someone types bs in their description? not necesarily a bad word, but like in studio description "meow" then what the hell happens? will i be notified every time someone maeks a change? i mean even if i am, they can still change it themselves too idk what is going on, i found so many problems
> can u check all this?  im kinda worried

Quick check only (database constraints and two functions in the front end; nothing clicked):
- Studio phone: database requires a 10-digit mobile starting 6 to 9. The edit form only asks for 8+ digits, and a rejection shows "Could not save the listing".
- Application phone: any 7 to 20 characters, letters included. `set_studio_phone` accepts 8 to 20; check it against the trigger on `studio_contacts`.
- Description: "meow" is accepted. Only an abuse-word list is checked. No minimum, and no database maximum.
- Owner edits to text, price and address go live at once. No founder notification (no trigger for it). `studios_audit` exists; check what it records.
- Edit form: a blank title or price silently keeps the old value.

To do:
1. Audit every form and button for blank, junk and over-length input. Enforce in the database too, and show the real error.
2. Add length limits (description, address, hours, capacity, names) and one phone rule everywhere. Check existing rows before adding constraints.
3. Listing text review. Suggested, ask the owner first: changes to title, description and address wait for founder approval while the old text stays live (like photos), with one notification and old/new view. Minimum description length helps but cannot detect nonsense.
4. Keep answers short and plain. The owner is worried; say what is and is not checked.

Still untested from earlier: signed-in live use of the team roles, studio blocks, review removal, push tap.

## 1 January 2027: input checks (branch `feat/input-checks`)
- `phase78_input_checks` is APPLIED live. Do not rerun. Listing length and price limits, one 10-digit phone rule, founder notified of owner edits (old and new text in Activity), duplicate `studio_phone(text)` removed.
- Edit form: shows the real error, loads the saved phone, no silent fallback for blank name or price.
- Tested: database refusals and one notification in a rolled-back transaction; build syntax check. NOT tested by clicking in a browser or signed in.
- Waiting on the owner: should name, description and address edits wait for founder approval? Not built.
- Not audited: every other form in the app.

## 1 January 2027: AI text checks and help assistant
- APPLIED live, do not rerun: `phase79_ai_checks`, `phase80_ai_schedule`, `phase81_help_assistant`. SQL for 79 and 81 is in `supabase_migrations.schema_migrations`, not in the repo.
- Edge functions live: `moderate` (cron every 15s; code only in Supabase) and `help` (10 questions per user per day, 300 total).
- Checked: help messages, chat reports, ban appeals, reviews, booking notes, studio title/description/address (held until passed). Usernames and application studio names get the random-typing rule only.
- NOT checked by AI: chat, replies, report answers, dispute/case notes, announcements, phone/UPI fields.
- Typos are only mentioned in the checker's note on flagged items; users get no suggested fix.
- OWNER MUST: add secret `GROQ_API_KEY` in Supabase (Edge Functions > Secrets), then upload index.html. Until the key is set, only the random-typing rule works and listing edits go live at once.
- Tested: hold, queue, founder publish and junk-name refusal in a rolled-back transaction; build syntax check. NOT tested: real AI replies, help function call, any screen in a browser.

## 1 January 2027: Phase 81, nonsense refused + AI Help button
- APPLIED live, do not rerun: migrations `phase81_reject_nonsense` and `phase81_reject_nonsense_gate_fix` (both in `phase81_reject_nonsense.sql`). `moderate` v3 deployed (code only in Supabase). `phase81_help_assistant` is an older, separate migration.
- Front end asks `moderate` before sending help messages, chat reports, ban appeals and reviews. Refused text is not saved. Database gate checks the same. Refused appeal is not used up.
- Only studio listing edits are held for the founder. Old flagged items were marked dismissed. Booking notes: random-typing rule, AI result no longer sent to Support.
- `ai_config.strict` turns on at the first check from the new front end. Until then, unchecked text is still accepted (then checked quietly). After it, old cached pages are told to refresh.
- If the AI service is down, text is accepted (random-typing rule still applies). Limit: 60 checks per user per day.
- Floating "AI Help" button on signed-in screens; Help page opens the same popup.
- OWNER MUST: upload `index.html`.
- Tested: rolled-back SQL (junk refused, rejected hash refused, unchecked refused when strict, passed text saved, appeal unused); build syntax check. NOT tested: real AI replies, the new `moderate` user check, the button in a browser.

## 2 January 2027: Phase 82, AI Help chat rebuilt + starter questions
- APPLIED live, do not rerun: `phase82_help_chat_faq`. Deployed: `help` v3, `moderate` v4 (code only in Supabase).
- Docked chat widget: bubbles, typing dots, single-line input with send arrow, "Send to the team" link, last 6 messages as context, Back closes it.
- 4 starter chips. A new question shows only after 3 different accounts asked it (90 days); only the AI's cleaned wording is stored.
- Help limit is now 25 questions per user per day (300 total). Refusal messages reworded.
- OWNER MUST: upload `index.html`.
- Tested: screenshots at 390 and 1200 px with a fake backend, Back closes; rolled-back SQL (junk not stored, chip appears at 3 people). NOT tested: real AI replies, signed-in live use, real phone keyboard.
- Follow-up: fixed AI button vanishing after Back (it checked #intro.hidden); button sits above overlays (not above open popups); Enter sends reports and replies on computers (Shift+Enter new line; appeals excluded). `moderate` v5 also refuses real words that are not a problem/question (4 live test strings judged correctly).
- `moderate` v6: temperature 0, one retry, and if the AI still fails the text is NOT sent (user is asked to try again). This replaces 'AI down = accepted'. Insult-only reports refused (3 live strings judged correctly).
- Repeated bottom messages now pop up again instead of only staying longer.

## 2 January 2027: Phase 83, customer booking and reschedule test
- Live signed-in browser test NOT done: the builder's session cannot connect to Supabase. Still needs a person (or a builder with network access).
- Passed in the live database as a temporary customer, fully rolled back: available studios, 1-4 h prices (5 h refused), coupon and bad coupon, client price ignored, reschedule once, price edit and self-confirm refused, other user cannot see or cancel, overlap refused, loyalty 5% after 5 visits, weekly x2 with repeat discount (needs one attended session; one series at a time).
- Passed on screen with a fake backend at 390 and 1280 px: search, 1-4 h, coupon line, add-ons, advance tick, confirm, weekly send, reschedule send.
- One change: reschedule now shows an error if no booking was actually updated. No SQL.

## 2 January 2027: Phase 84, PIN, check-in, reviews, badges, chat
- APPLIED live, do not rerun: `phase84_phone_filter` (checked in the live migration list). Times, dates and round price ranges were blocked as phone numbers; comma and slash numbers got through. Both fixed.
- Front end: on phones the AI button covered the "Today's PIN" strip; it now sits above it.
- Live database, temporary users, rolled back: owner accepts, only customer reads PIN, wrong/right/repeat PIN, self check-in refused, chat phone/link/split-number blocked, chat report filed, review with phone refused, one review per booking, badges awarded.
- Fake backend at 390 and 1280 px: PIN card and strip, owner PIN entry, review post, chat warning.
- NOT tested: live signed-in browser (no network access), real push, founder answering a chat report.

## 2 January 2027: Phase 85, studio workspace and staff roles
- APPLIED live, do not rerun: `phase85_staff_workspace`. Suspended staff lose all staff access; only the founder changes `paused`; audio links must be the studio's own uploads; storage read rule added so removing a sample can delete the file.
- Front end: View only staff no longer see the Block time tab.
- Live database, temporary users, rolled back: owner slot price, closed day, block, uploads rows, unapproved photo hidden; viewer/editor/manager cannot edit price, text or customer bookings; editor/manager accept and block; only manager sends codes; removed staff lose access. "meow meow meow" title is held and old text stays live; as a description it is refused (30 character rule).
- Fake backend at 390 and 1280 px: staff tabs and booking buttons per role, pricing buttons.
- NOT tested: signed in live, real file upload/removal through Storage, founder approving the held edit.
- Owner decided: new staff start as View only (`phase85_staff_default_viewer`, applied live; included in the phase85 SQL file). No staff rows existed at the time.

## 2 January 2027: Phase 86, founder moderation, bans, platform team
- APPLIED live, do not rerun: `phase86_held_edit_notice`. The studio owner is now told when a held edit is approved or rejected; acting on an already handled edit shows an error.
- Front end: moderators no longer get a Ban button on studio owners.
- Live database, temporary users, rolled back: held edit approve/reject (founder only), junk/unchecked/refused appeal keeps the one try, second appeal refused, studio block/unblock (booking and waitlist), support/moderator/co-founder limits, founder decisions not reversible, 5 a day limit. Team members and ordinary users refused on founder actions.
- Fake backend at 390 and 1280 px: ban screen and appeal, founder Support, team workspace tabs and user buttons.
- NOT tested: signed in live, real AI verdicts, real push.

## 2 January 2027: Phase 87, mobile/tablet layout sweep (partial)
- CSS only, in `index.html`, no SQL: extra bottom room under the AI button (screens and workspace, below 900px); long emails and names wrap on Profile and user rows.
- Profile badges: an empty `featured` list from the server no longer throws (guard added; the SQL normally returns []).
- Earlier fake-backend sweep ran at 390 px only. Checked after the fix at 390 and 820: Profile no sideways scroll, no page errors on load (backend off).
- NOT done: 820 px sweep of all screens, popups, filter drawer, Studio detail Book Now bar, Chat, Back-button states. NOT tested: signed in live.
- OWNER MUST: upload `index.html`.

## 2 January 2027: Phase 88, security audit part 1 (privilege escalation, RLS)
- APPLIED live, do not rerun: `phase88_security_rls` (limits on profile badge lists; old `studio_reviews` v1 closed).
- Attacks as anon, ordinary customer and View only staff, all rolled back, were refused or returned nothing: price, status, payment and check-in changes, founder/team functions, other studios' data, report-proof reads, booking past the first-session limit. A client price of 1 was stored as 500.
- Only loose spot: own `featured_badges`/`seen_badges` accepted any text (unearned badges were never shown).
- Anon can still run public listing functions and the helpers that access rules need. That is intended.
- NOT tested: real Storage API delete/upload, Edge Functions, `api/`, co-founder/moderator/support attacks, signed-in live use. Supabase "leaked password protection" is off (dashboard setting).

## 2 January 2027: Phase 89, sessions, storage, rate limits, Edge Functions
- APPLIED live, do not rerun: `phase89_session_storage_limits`. Deployed: `moderate` v7, `help` v4 (code only in Supabase).
- Closed: a signed-out (revoked) login passed `session_ok()` until its token expired; an older login could read report proofs; `help` and `moderate` accepted older logins and suspended users (appeals still allowed); the 60-a-day check limit missed failed and parallel calls. New global cap: 1000 checks a day.
- `send-push` unchanged: refuses anyone without the database's secret. `studio-audio` is a public bucket (previews), so anyone with a file link can play it.
- Tested in a rolled-back transaction: new, old and revoked login on report proofs; 65 calls allow 60. Live: `moderate` answers 401 without a login.
- NOT tested: signed-in calls to `help` or `moderate`, real Storage API reads. Already issued signed links work until they expire. The 10 proof uploads a day limit may be beaten by simultaneous uploads.

## 2 January 2027: Phase 90, test cleanup and launch readiness
- Deleted at the owner's request: 3 test reports, 2 support messages, 5 chat messages, 1 old AI check, 9 notifications about them. Copies are in the private schema `phase90_backup`.
- Owner decided: KEEP the 6 sample studios, their photos (18 `sbtest` placeholders, the only photos), descriptions and listings for pitching. 12 trial bookings and coupon `TEST10` were also kept.
- `build.js`: a Vercel production build now stops if the Supabase variables are missing (before, it deployed in demo mode).
- Migrations: 94 recorded. In the database but with no `.sql` file in the repo: phases 32, 57, 58, 59, 75, 79, and `phase81_help_assistant`. In the repo but not recorded: 4 and 62 (phase 62's function exists). Do not rerun either.

## V1 Launch Checklist
- [ ] Sign in live: book, accept, PIN check-in, chat, report, review, AI Help (never tested signed in since phase 89).
- [ ] Replace placeholder photos with real studio photos.
- [ ] Once studios are real: turn off the "sample studios" banner (Workspace > Settings) and remove unsigned samples.
- [ ] Set the support email (Workspace > Settings; currently empty).
- [ ] Decide on the 12 trial bookings (including one confirmed, 6 January) and `TEST10`.
- [ ] Have someone qualified read Privacy and Terms.
- [ ] Supabase: back up the database; turn on leaked password protection, or disable email sign-up if unused.
- [ ] 2-step verification on Supabase, GitHub, Vercel and the founder Google account.
- [ ] Finish the phase 87 sweep (820 px, popups, Back button) and test push on a real phone.
- [ ] Save the missing migration SQL into the repo.

## 2 January 2027: Phase 91, owner's screenshot fixes and role-aware AI Help
- APPLIED live, do not rerun: `phase91_reschedule_notice_help_limit`. `help` v5 deployed (code only in Supabase).
- AI Help knows the customer features; owners, managers, editors and View only staff get their own guidance (role read from the database). Daily limit 25 customers, 50 studio users, 600 total. No founder or revenue data.
- Reschedule now notifies the owner, or the founder for a studio with no owner (before: editor/manager staff only).
- Front end: paired buttons equal size; upcoming PIN card on Home; studios see when PIN entry opens; professional empty-chat text; one-time review popup after a completed session.
- NOT tested: anything in a browser or signed in, real AI answers, the new reschedule notice.
- OWNER MUST: upload `index.html`.

## 2 January 2027: Phase 92, vacation mode, unowned-studio alerts, chat anti-bypass
- APPLIED live, do not rerun: `phase92_vacation_and_unowned_alerts` and `phase92_digit_words_fix` (the SQL file includes the fix).
- Vacation: owner or founder picks dates in Workspace > Pricing (max 180 days). `slot_busy()` refuses new bookings and reschedules on those days. Existing bookings stay and are listed for the owner. Studio stays listed; studio page shows the dates. Founder is told when an owner sets or ends it. Ownership transfer stays founder only.
- Unowned studios: founder now gets new request, cancellation and chat message alerts (reschedule already worked).
- Chat (`send_message` only): hidden characters, fullwidth/fancy/Indian digits, number words, "double", emoji separators, split numbers, social apps, off-platform booking, OTP/card requests, threats, drugs. Reviews and booking notes still use the older `message_problem()`.
- Trade-off: two 4 to 6 digit numbers from one person within 2 minutes are refused, even if innocent.
- Not caught: numbers spelled in other ways, hidden in sentences over many messages, or sent as images.
- Tested in the live database (rolled back): 17 filter samples, split number, unowned alert, customer cannot set vacation, vacation booking refused. NOT tested: signed in on the site.
- OWNER MUST: upload `index.html`.

## 2 January 2027: Phase 93, share links and friend referrals
- APPLIED live, do not rerun: `phase93_share_and_referrals`. Studios now get slugs.
- `/s/<slug>` (preview tags, `api/studio-preview.js`) and `?studio=<slug>` open the studio. Share button on studio page, invite button on Profile.
- 5% for a first booking with a friend's code; the friend's PIN check-in gives the referrer one 5% reward. Never stacks. No referral discount on weekly repeats.
- Open: who absorbs the 5% (studio or Sound Board). Payments are in person; the owner has not agreed this with studios.
- Tested in rolled-back SQL: self-referral, friend price, coupon beats referral, reward after check-in and its use. Loyalty against referral not tested. NOT tested: any screen in a browser, the preview on Vercel, WhatsApp.
- NOT built: phone push wiring, favourite-studio discount alerts, booking reminders, iOS tip. The studio address bar URL does not change while browsing.

## 2 January 2027: Phase 94, phone alerts
- APPLIED live, do not rerun: `phase94_push_notifications`.
- Already working before: `send-push` every minute, reminders, tap opens the booking or chat (`sw.js` unchanged).
- Added: three switches in Settings > Notifications, favourite-studio offer alerts (one a day per studio), PIN line in the 1-hour reminder, alert prompt with iPhone tip at the top of Profile, referral discount in the price preview.
- Offers with no studio (all-studio codes) send no alert. Weekly series preview has no referral discount, matching the server.
- Owner's pitch decision: Sound Board absorbs the 5% (referral and loyalty) from its commission, or studios opt in. No settlement code yet.
- NOT built: studio claim invite links. NOT changed: referral rules (band-member account rotation still possible).
- Tested: rolled-back SQL only. NOT tested: a real phone, any screen in a browser.

## 2 January 2027: Phase 95, studio claim links
- APPLIED live, do not rerun: `phase95_claim_links` (`phase95_claim_links.sql`).
- Founder: "Claim link" on ownerless studios (Workspace > Studios and classic dashboard): generate, copy, revoke. Single use, 7 days.
- CHANGED: approving an application now creates an ownerless draft reserved for the applicant. They get a notification and a claim prompt; only their account can claim it. Before, they became owner immediately.
- Claiming sets `owner_id`, adds the whitelist entry, sets role `studio_owner`, tells the founder, opens the Studio Workspace. The founder account cannot claim. `guard_studio` allows it only with a claim row used in the same transaction.
- Tested: rolled-back SQL (founder, wrong account, direct update, replay, revoke, expiry, manual assign); stub browser at 390x844 and 820x1180. NOT tested: real Google sign-in round trip, live signed-in claim, clipboard on a real phone.
- No referral cap was built: the earlier SQL file name mentioned one, but nothing specified it.
- OWNER MUST: upload `index.html`.

## 2 January 2027: Phase 96, cancellation summary and receipts
- Front end only, no SQL. Checkout shows the enforced rules: free while pending, 24 h lock once confirmed, 3 reschedules, pay at studio.
- "Receipt" on confirmed and completed bookings (history and detail): Copy summary for band, Print / Save PDF. Owner decided: no split-bill calculator.
- Base rate uses the studio's current prices; total and add-ons come from the booking. Loyalty is not stored, so it shows as "Loyalty or other discount".
- Tested: `node --check` and `node build.js` only. NOT tested: any screen, printing, copy.
- OWNER MUST: upload `index.html`.

## 2 January 2027: Phase 97, base rate and IST slot greying
- APPLIED live, do not rerun: `phase97_slot_concurrency`.
- Already in place before: per studio+day lock, IST past check, midnight guard, release on cancel/decline, grey past slots.
- New: `bookings.base_rate` (list price for the whole session, set by the database; old rows backfilled from current prices). Receipt uses it. Slot greying now uses IST even if the phone is on another time zone.
- Tested: rolled-back SQL (past, midnight, overlap, cancel release, base_rate not editable), `node --check`, `node build.js`. NOT tested: two truly simultaneous requests, any screen.
- OWNER MUST: upload `index.html` (includes Phase 96).

## 2 January 2027: Phase 99, 30-day studio insights (Phase 98 skipped)
- APPLIED live, do not rerun: `phase99_studio_insights`.
- Workspace > Reports: four cards (booked hours, repeat musicians, peak slot, cancellations) for the owner; founder picks a studio. Staff and platform team see nothing and the database refuses them. Repeat rate counts only the 30-day window.
- Phase 98 skipped: `sw.js` is already network only and offline/online messages exist.
- Tested: rolled-back SQL roles and numbers, `node --check`, `node build.js`. NOT tested: any screen.
- OWNER MUST: upload `index.html`.

## 2 January 2027: Phase 100, V1.0 audit (no code or schema changes)
- Data: 6 studios (Analog Attic has an owner), 18 photos, 13 bookings (2 confirmed, 2 completed, 4 cancelled, 5 declined), `TEST10` active, 1 founder, 3 Google accounts, no test users. 1 feedback message and 1 chat message exist.
- Rolled-back attacks as anon, customer, view-only staff and banned manager (insights, claim link, claims table, owner change, approve, team_act, ban, role, become founder, take studio, price, confirm booking, read others' bookings): all refused. Platform team roles not retested (see Phase 86).
- `node build.js` clean, scripts pass `node --check`, `vercel.json` valid, no secret keys or debug output found.
- OPEN, cannot fix from here: PostGIS table `spatial_ref_sys` can be changed by anyone holding the public key (owned by `supabase_admin`; revoke has no effect). It holds no user data; it is map reference data, and the app does not call the `studios_near` distance search. Ask Supabase support to lock it.
- Advisor warnings left as is: signed-in functions (they check roles inside), tables with no access rules (closed on purpose), `postgis` and `pg_net` in public, leaked password protection off.
- NOT tested: live signed-in use, real phone, live `/s/:slug` preview, Edge Functions, `api/`.

## 2 January 2027: Phase 101, 13-item polish pass (front end)
- SQL already live, do not rerun: `phase101_upgrades`, `phase101_application_check_fix`, `phase101_application_check_fix2`.
- All 13 items wired in `index.html`. Vacation card removed. Founder delete: Workspace > Settings. Rooms: Workspace > Pricing. Setup checklist: Workspace > Today.
- Tested: `node --check`, `node build.js` only. NOT tested: any screen.
- `phase101_upgrades.sql` now in repo (upgrades part checksum matches live). Export: `select array_to_string(statements, E';\n') from supabase_migrations.schema_migrations where name like 'phase101%' order by version;`
- OWNER MUST: upload `index.html` and `phase101_upgrades.sql`.

## 2 January 2027: Phase 102, Workspace spotlight tour
- Front end only. `dialog.tour`: gold ring, step card, Back/Skip/Next. Steps built from the tabs the role has; owners also get listing and photo steps. Replay: "Take the tour" in the side menu.
- "Seen" is stored in localStorage per user, role and studio, so a new device shows it again.
- Time slot editor and CSV exports are now 12-hour.
- Tested: `node --check`, `node build.js` only. NOT tested: any screen.

- Phase 102 fix: the pinned Exit button covered bottom tabs during the tour. Unpinned while touring; each tab is scrolled to the middle. Not tested on screen. OWNER MUST: upload `index.html`.
- Tour text rewritten with how-to points per tab. Wording is from headings and buttons in the code, not checked on screen. OWNER MUST: upload `index.html`.
- Tour rebuilt: after each tab it spotlights the sections inside (read from the live page, text in HELP). Calmer motion; background refresh paused during tour. Not tested on screen. OWNER MUST: upload `index.html`.
- Tour shortened to about 5 steps. Section-by-section detail is now optional: 'Explain this page' in the side menu. Not tested on screen. OWNER MUST: upload `index.html`.
- 'Explain this page' moved beside each page title; 'Take the tour' sits above Exit. Not tested on screen. OWNER MUST: upload `index.html`.
- Studios screen filters aligned on wide screens (CSS only, before </head>). Not tested on screen. OWNER MUST: upload `index.html`.

## 2 January 2027: Phase 103, phone polish and referrals
- APPLIED live, do not rerun: `phase103_referral_notices` (trigger tells the referrer on a friend's booking and check-in). Not tested with a real booking.
- Removed: floating Share studio button, Community section, text size. Invite button explains the offer; Home banner offers referral on even dates.
- Compact PIN card, even detail buttons, no overscroll bounce, custom pull to refresh.
- Tested: `node --check`, `node build.js`. NOT tested: any screen or touch. OWNER MUST: upload `index.html`.
- Phase 104, APPLIED live: `phase104_referrer_only_discount` (friend gets no discount; referrer keeps 5%, max 2). Wording updated. Untested with a booking. OWNER MUST: upload `index.html`.
- Copy pass (2 Jan 2027): tutorial, "Explain this page" and awkward user-facing text rewritten in plain professional English; "Inside" label removed. Tested: `node --check`, `node build.js`. Not checked on screen. OWNER MUST: upload `index.html`.
- iOS 12 recheck (2 Jan 2027): newer code used `?.`, which stopped three script blocks from loading on iOS 12; replaced. Added Promise.allSettled fallback in legacy.js. Do not use `?.` or `??` in this app. Flex gap / inset / dvh layout NOT rechecked; not tested on a device. OWNER MUST: upload `index.html`, `legacy.js`.
- Phase 105 recheck (2 Jan 2027), APPLIED live, do not rerun: a studio block now covers every room; listing title, description, address, room name, gear and add-ons refuse phone numbers, links and UPI/email IDs. Checked old-vs-new: ban/session hook covers new RPCs, RLS on all app tables, search_path set. Not tested with a real block or edit. NOT rechecked: older phone layout fixes against newer screens.
- Phase 106, APPLIED live: owners can no longer edit id, parent_id, room_name, created_at or vacation dates (parent_id let an owner attach their listing as a room of another studio). Tested refused in a rolled-back block. Correction to phase 105: studio blocks were already copied to rooms by zz_rooms; that part was redundant. Not reviewed: Edge Functions, push delivery, new client screens.
- Phase 107, APPLIED live: owners can no longer change a studio's slug. Reviewed Edge Functions moderate/help/send-push, push save and sign-out handling, share preview and invite links: no other change made. Not tested: anything on a device or on screen.
- UI fix (2 Jan 2027): text selectable again (controls excluded), larger touch areas on small icon buttons, developer note removed from sign-in. Not tested on screen. OWNER MUST: upload `index.html`.
- Phase 108, APPLIED live: listing filter now also runs when only services or genres change. Not tested with a real edit. Before turning Razorpay on: webhook must handle cancelled/declined bookings; create-order must prevent duplicate orders.
- Home cards now refresh after listing changes; edited studio text is sanitised like loaded listings. Not tested on screen. OWNER MUST: upload `index.html`.
- Landing page no longer says bookings are limited to four hours. Help assistant (Edge Function) still says 1 to 4 hours. OWNER MUST: upload `index.html`.
- Booking fixes: referral reward no longer rejected at confirm; add-on prices rechecked before booking; Confirm disabled when price check fails. Not tested with real bookings. OWNER MUST: upload `index.html`.

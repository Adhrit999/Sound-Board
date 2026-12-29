# Sound Board: handoff

Last updated: 29 December 2026, after the first part of stage 3 (built on commit `5e5db51`).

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

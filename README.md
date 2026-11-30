# Mingle — never run out of things to say

A conversation-starter app for the rooms you actually walk into: school pickup, the tennis
courtside, Saturday basketball, Indian friends in Melbourne, the office, and a stranger at a party.

Swipe cards like Netflix. Each card is one short line you can say out loud, plus two follow-ups.

---

## What's in the box

```
mingle/
├── index.html                        the whole app — open it in a browser, no build step
├── supabase/
│   ├── schema.sql                    tables, indexes, RLS policies, the 6 categories
│   ├── seed.sql                      the 60 built-in cards (10 per deck)
│   └── functions/generate-cards/     edge function: LLM writes new cards for a deck
└── README.md
```

## Run it right now

Double-click `index.html`. That's it — it runs on the built-in deck of 60 cards with no
account, no key, no internet. Saved cards are kept in your browser.

## The six decks

| Deck | Who it's for |
|---|---|
| School Parents | Drop-off, pickup, class WhatsApp |
| Tennis Parents | Squad, pennant, 7am courts |
| Basketball Parents | Stadium mornings, rep teams |
| Indian Friends | The Melbourne crew, and back home too |
| Office & Aussie Friends | Work mates, neighbours, BBQ |
| Someone New | No background, no clue |

Every deck is written across five themes: **economy** (everyday money — groceries, rates, fees,
commute), **fun**, **sports**, **local** (what's on around you), and **other**.

Each card is tagged `any`, `men` or `women`. The chips at the top of a deck filter for who you're
talking to; `any` cards always show.

## Who you're meeting

Every deck has a **“Add who you’re meeting”** pill under the title. Tap it and tell Mingle four
things about the person in front of you:

| Field | Example |
|---|---|
| Their name | Ravi |
| Their background | works in IT, moved from Kerala |
| Where you last met | school pickup |
| What you last spoke about | his daughter’s swimming lessons |

What happens next, with no AI and no network:

1. Three new cards are built from your own words and pinned to the top of the deck —
   *Where you left off*, *Their world*, *Warm re-open* — each tagged with their name.
2. The rest of the deck is **re-ordered** so cards that touch on what you typed come first
   (mention “pickup” and the 3:15-gate card moves up; mention “Kerala” and the India cards surface).
3. They are remembered per deck, so you can keep several people in the same deck (Ravi, Priya, the
   dad from basketball) and switch between them from the chips at the top of the sheet.

With Supabase configured, the person is saved to the `people` table and **Update with AI** sends their
context to the LLM, which writes 8 cards that pick the last conversation back up — stored with
`person_id` so they stay attached to that person.

**Forget this person** removes them and their cards and returns the deck to its normal order.
Everything above works offline; the AI button is the only part that needs Supabase.

## Connect Supabase (sync + AI cards)

1. Create a project at [supabase.com](https://supabase.com).
2. **SQL Editor → New query** → paste `supabase/setup.sql` → Run.
   That one file creates the tables, policies and the 60 cards. It is safe to run twice.
   (Prefer it in two steps? `schema.sql` first, then `seed.sql` — in that order.)
4. **Project Settings → API**: copy the **Project URL** and the **anon public** key.
5. In the app: **Settings** → paste both → **Save** → **Test connection**.

The app now reads its decks from the database and mirrors saved cards to the `saves` table.
If Supabase can't be reached it falls back to the built-in deck and says so — it never goes blank.

### Deploy the LLM function

The "Generate 10 more with AI" button (shown when a deck runs out) calls a Supabase Edge Function.

```bash
npm install -g supabase
supabase login
supabase link --project-ref <your-project-ref>
supabase functions deploy generate-cards --no-verify-jwt
supabase secrets set LLM_API_KEY=<your key>
# optional — defaults shown:
# supabase secrets set LLM_BASE_URL=https://api.sarvam.ai/v1
# supabase secrets set LLM_MODEL=sarvam-m
```

`--no-verify-jwt` matters: the publishable key is not a JWT, so the function's default
JWT check would reject the call with a 401.

`LLM_BASE_URL` + `LLM_MODEL` are just an OpenAI-compatible `/chat/completions` endpoint, so any
provider works. **If the function returns a model error, the fix is on your provider account** —
the app shows the provider's exact message in a toast so you can see it. Set `LLM_MODEL` to a model
your account actually lists.

What the prompt does: it gives the model the deck's setting (who these people are, where you meet
them), the audience, your city and today's date, and asks for cards across all five themes. Cards
come back as strict JSON, get de-duplicated against existing hooks, are written to `cards` with
`source = 'llm'`, and appear at the front of your deck on every device.

## Data model

- `categories` — the six decks (slug, name, blurb, sort)
- `cards` — `theme`, `audience`, `hook` (label), `opener` (the line you say), `followups` (jsonb), `source`, `person_id`
- `people` — who you're meeting: `name`, `background`, `last_met`, `last_topic`, `category_slug`
- `saves` — cards you swiped right on
- `swipes` — keep/skip signal, unused in v1, there for tuning the prompt later

A card with `person_id` belongs to that person; `person_id` null means it's a deck-wide card.
The unique index on `(category_slug, hook)` applies only to deck-wide cards, so two people in the
same deck can both have a “Warm re-open” card.

RLS is on for all four. `anon` can read decks and write/read saves. `cards` writes only happen
through the edge function with the service role.

**Before real users:** add Supabase Auth and change the `saves`/`swipes` policies from open access
to `user_id = auth.uid()`. Right now `saves` is readable by anyone with the anon key, which is fine
for a personal app and not fine for a public one.

## Editing the decks

- In the app: the `SEED_RAW` array near the top of `index.html` — `[category, theme, audience, hook, opener, [followups]]`.
- In the database: edit rows in `cards`, or add a category row in `categories` and cards that point at its slug.

To add a deck, add it to `CATEGORIES` in `index.html` **and** to `categories` in the database.

## Hosting it

Any static host works, since it's one HTML file: drag `index.html` onto Cloudflare Pages, Netlify
Drop, GitHub Pages or Vercel. On a hosted https URL the Supabase calls work the same.

> Note: opening the file directly from disk (`file://`) works for the built-in deck and for the
> who-you're-meeting cards. Some browsers restrict network calls from `file://`, so for Supabase
> and AI, serve it — `python3 -m http.server` in this folder, or any of the hosts above.

**Upgrading from v1.0:** re-run `supabase/schema.sql` — it is idempotent and adds the `people`
table plus `cards.person_id`. Then redeploy the function.

## Known limits

- No login yet — saves are per-browser (and per-device in Supabase).
- The AI needs the edge function deployed and a provider key; without it you get the 60 built-in cards.
- "Local" cards are evergreen prompts, not a live events feed. Point the prompt at an events API if
  you want real listings.

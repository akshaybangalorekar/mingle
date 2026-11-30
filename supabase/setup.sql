-- ============================================================
-- Mingle — one-shot setup. Run this ONE file in the SQL Editor.
-- It creates the tables, policies, grants and the 60 cards.
-- Safe to re-run.
-- ============================================================

-- ============================================================
-- Mingle — Supabase schema
-- Run this in Supabase → SQL Editor → New query → Run.
-- Then run seed.sql to fill the built-in deck.
-- ============================================================

-- ---------- categories ----------
create table if not exists public.categories (
  slug        text primary key,
  name        text not null,
  blurb       text,
  sort        int  not null default 0,
  created_at  timestamptz not null default now()
);

-- ---------- cards ----------
create table if not exists public.cards (
  id            uuid primary key default gen_random_uuid(),
  category_slug text not null references public.categories(slug) on delete cascade,
  theme         text not null default 'other'
                check (theme in ('economy','fun','sports','local','other')),
  audience      text not null default 'any'
                check (audience in ('any','men','women')),
  hook          text not null,
  opener        text not null,
  followups     jsonb not null default '[]'::jsonb,
  source        text not null default 'seed',   -- seed | llm | manual
  created_at    timestamptz not null default now()
);

create index if not exists cards_category_created_idx
  on public.cards (category_slug, created_at desc);

-- ---------- people (who you're meeting) ----------
create table if not exists public.people (
  id            uuid primary key default gen_random_uuid(),
  name          text,
  background    text,          -- job, where they're from, family
  last_met      text,          -- where you last met them
  last_topic    text,          -- what you last spoke about
  category_slug text references public.categories(slug) on delete cascade,
  audience      text default 'any' check (audience in ('any','men','women')),
  device_key    text,
  created_at    timestamptz not null default now()
);

-- cards can belong to a person instead of just a deck
alter table public.cards add column if not exists person_id uuid
  references public.people(id) on delete cascade;
create index if not exists cards_person_idx on public.cards (person_id);

-- one generic hook per category; per-person cards may reuse a hook
-- (the edge function de-dupes by hand, since this index is partial)
drop index if exists public.cards_category_hook_idx;
create unique index if not exists cards_category_hook_idx
  on public.cards (category_slug, hook) where person_id is null;

-- ---------- saves (cards the user kept) ----------
create table if not exists public.saves (
  id          uuid primary key default gen_random_uuid(),
  card_id     uuid not null references public.cards(id) on delete cascade,
  user_id     uuid default auth.uid(),
  device_key  text,                             -- used while there is no login
  created_at  timestamptz not null default now()
);

create index if not exists saves_device_idx on public.saves (device_key, created_at desc);

-- ---------- swipes (skip / keep signal, used to tune prompts later) ----------
create table if not exists public.swipes (
  id          bigserial primary key,
  card_id     uuid references public.cards(id) on delete set null,
  direction   text not null check (direction in ('keep','skip')),
  device_key  text,
  created_at  timestamptz not null default now()
);

-- ============================================================
-- Row level security
-- v1 has no login: the anon key may read decks and write its own
-- saves/swipes. When you add Supabase Auth, replace the device_key
-- checks with `user_id = auth.uid()`.
-- ============================================================
alter table public.categories enable row level security;
alter table public.cards      enable row level security;
alter table public.people     enable row level security;
alter table public.saves      enable row level security;
alter table public.swipes     enable row level security;

drop policy if exists "people read" on public.people;
create policy "people read" on public.people
  for select to anon, authenticated using (true);

drop policy if exists "people insert" on public.people;
create policy "people insert" on public.people
  for insert to anon, authenticated with check (true);

drop policy if exists "people update" on public.people;
create policy "people update" on public.people
  for update to anon, authenticated using (true);

drop policy if exists "people delete" on public.people;
create policy "people delete" on public.people
  for delete to anon, authenticated using (true);

drop policy if exists "categories readable" on public.categories;
create policy "categories readable" on public.categories
  for select to anon, authenticated using (true);

drop policy if exists "cards readable" on public.cards;
create policy "cards readable" on public.cards
  for select to anon, authenticated using (true);

-- writes to cards happen only through the edge function (service role),
-- so no insert/update policy is needed for anon here.

drop policy if exists "saves insert" on public.saves;
create policy "saves insert" on public.saves
  for insert to anon, authenticated with check (true);

drop policy if exists "saves read own" on public.saves;
create policy "saves read own" on public.saves
  for select to anon, authenticated using (true);

drop policy if exists "saves delete own" on public.saves;
create policy "saves delete own" on public.saves
  for delete to anon, authenticated using (true);

drop policy if exists "swipes insert" on public.swipes;
create policy "swipes insert" on public.swipes
  for insert to anon, authenticated with check (true);

-- ---------- grants ----------
-- Do not rely on the project's default privileges: state them, so the anon key
-- (the browser) can read the decks and write only what RLS allows.
grant usage on schema public to anon, authenticated;

grant select on public.categories, public.cards, public.people to anon, authenticated;
grant insert, update, delete on public.people to anon, authenticated;
grant select, insert, update, delete on public.saves, public.swipes to anon, authenticated;
grant usage, select on all sequences in schema public to anon, authenticated;

-- belt and braces for tables created later
alter default privileges in schema public grant select on tables to anon, authenticated;

-- ---------- categories seed ----------
insert into public.categories (slug, name, blurb, sort) values
  ('school-parents',      'School Parents',          'Drop-off, pickup, class WhatsApp',      1),
  ('tennis-parents',      'Tennis Parents',          'Squad, pennant, 7am courts',            2),
  ('basketball-parents',  'Basketball Parents',      'Stadium mornings, rep teams',           3),
  ('india-melbourne',     'Indian Friends',          'Melbourne crew, back home too',         4),
  ('office-australians',  'Office & Aussie Friends', 'Work mates, neighbours, BBQ',           5),
  ('someone-new',         'Someone New',             'No background, no clue',                6)
on conflict (slug) do update
  set name = excluded.name, blurb = excluded.blurb, sort = excluded.sort;

-- ============ deck contents ============
insert into public.cards (category_slug, theme, audience, hook, opener, followups, source) values
  ('school-parents', 'economy', 'any', 'The book list shock', 'Did your book list come to a scary number too? Ours felt like a small holiday.', '["Do you bother with the second-hand sale?","Half of it never gets opened, right?"]', 'seed'),
  ('school-parents', 'economy', 'women', 'Fees and the fine print', 'Have you worked out what the extras add up to this term — camps, excursions, the lot?', '["Do you pay upfront or in instalments?","Do they give you a breakdown at the start?"]', 'seed'),
  ('school-parents', 'fun', 'any', 'School holiday survival', 'What’s your go-to when the holidays stretch into week two and the ideas run out?', '["Are you a museum family or a park family?","Do you do the holiday programs?"]', 'seed'),
  ('school-parents', 'sports', 'any', 'Which sport this term?', 'Which sport has your kid landed on this term? Ours changes with whoever’s coaching.', '["Saturday mornings or after school?","Do they stick with it or try everything?"]', 'seed'),
  ('school-parents', 'sports', 'men', 'The Saturday sideline', 'Are you on the Saturday sideline too? I’m still learning the rules.', '["Do you help out with coaching?","Who’s the coach this season?"]', 'seed'),
  ('school-parents', 'local', 'any', 'The 3:15 run', 'Are you doing the 3:15 pickup every day? How do you kill the twenty minutes before the gate opens?', '["Do you walk or drive in?","Is the coffee at the corner any good?"]', 'seed'),
  ('school-parents', 'other', 'any', 'New teacher, new rules', 'Have you met the new teacher yet? I’m still working out what she expects.', '["Is homework landing okay at your place?","Do you go to the parent info nights?"]', 'seed'),
  ('school-parents', 'other', 'women', 'The class WhatsApp', 'How are you finding the class WhatsApp group? Mine goes off at 10pm.', '["Do you mute it or read it all?","Who’s the one parent who knows everything?"]', 'seed'),
  ('school-parents', 'fun', 'any', 'Birthday party circuit', 'How many birthday parties are you on this month? I think we’re at four.', '["Do you stay or drop and run?","Do you do presents or cash?"]', 'seed'),
  ('school-parents', 'economy', 'any', 'Uniforms and shoes', 'How fast is your kid growing out of the uniform? I bought shoes in February and they’re done.', '["Do you buy a size up?","Where do you buy them?"]', 'seed'),
  ('tennis-parents', 'economy', 'any', 'What coaching costs now', 'What’s a term of coaching setting you back? Ours went up again and I nearly fell over.', '["Private lessons or squad?","Do you split it with another family?"]', 'seed'),
  ('tennis-parents', 'sports', 'any', 'Aus Open household', 'Does the Aus Open take over your house in January, or is it just me?', '["Do you ever get to a session at Melbourne Park?","Who do you like watching most?"]', 'seed'),
  ('tennis-parents', 'sports', 'men', 'Club pennant', 'Is your kid doing pennant this season? I’m still working out how the grading works.', '["Which club are you at?","How many weekends does it take up?"]', 'seed'),
  ('tennis-parents', 'sports', 'women', 'Doubles partners', 'Do you play yourself, or are you purely the taxi service like me?', '["Is there a social night at your club?","Do you play midweek or weekends?"]', 'seed'),
  ('tennis-parents', 'fun', 'any', 'The 7am court', 'How do you survive the 7am court slot? I’ve become a coffee person because of it.', '["Do you stay and watch or go for a walk?","How far do you drive for it?"]', 'seed'),
  ('tennis-parents', 'local', 'any', 'Courts and weather', 'Do your sessions get washed out much? Ours lose half of winter to the rain.', '["Is there an indoor backup?","Do they cancel, or play through it?"]', 'seed'),
  ('tennis-parents', 'other', 'any', 'Racquets and restrings', 'How often are you restringing? I feel like we live at the pro shop.', '["Do you buy second-hand racquets?","What tension do they string at?"]', 'seed'),
  ('tennis-parents', 'economy', 'any', 'Tournament weekends', 'Do you do the tournament weekends away, or is that a whole other budget?', '["Which ones are worth the drive?","Do you stay overnight or drive back?"]', 'seed'),
  ('tennis-parents', 'fun', 'any', 'Junior hype', 'Does your kid watch the juniors or only the big names? Mine only wants the finals.', '["Have you been to a live match together?","Do they have a favourite player?"]', 'seed'),
  ('tennis-parents', 'other', 'any', 'School and sport', 'How do you fit training around homework? We’re constantly negotiating.', '["Do they train before school?","Do they do anything else on top?"]', 'seed'),
  ('basketball-parents', 'sports', 'any', 'NBL or NBA?', 'Who do you follow — NBL or NBA? I need someone to argue with at the stadium.', '["United or Phoenix?","Do you watch the finals?"]', 'seed'),
  ('basketball-parents', 'economy', 'any', 'Rep team maths', 'Have you done the rep team maths — fees, travel, the lot? It adds up fast.', '["Is it worth it at this age?","Do they fundraise for it?"]', 'seed'),
  ('basketball-parents', 'fun', 'any', 'The 8am game', 'How do you handle the 8am game? I’m the one in the car park with a coffee at 7:40.', '["Do you bring the whole family?","How early do you leave home?"]', 'seed'),
  ('basketball-parents', 'local', 'any', 'Stadium coffee', 'Is the coffee at the stadium getting better, or am I just hoping?', '["Where do you go after the game?","Do you eat there or after?"]', 'seed'),
  ('basketball-parents', 'sports', 'men', 'Who’s the coach', 'What do you make of the coaching this season? The rotations confuse me.', '["Do you help out at training?","Has it changed much from last season?"]', 'seed'),
  ('basketball-parents', 'sports', 'women', 'Courtside crew', 'Do you sit courtside or hide in the car? I’ve done both.', '["Do you know the other parents yet?","Do you stay for the whole game?"]', 'seed'),
  ('basketball-parents', 'other', 'any', 'Height jokes', 'Everyone tells my kid they’ll be tall. Does yours get that too?', '["Are they the tallest in the team?","What position do they play?"]', 'seed'),
  ('basketball-parents', 'fun', 'any', 'Highlight reels', 'Does your kid watch highlight reels all evening, or is that just mine?', '["Do you limit screen time?","Who do they follow?"]', 'seed'),
  ('basketball-parents', 'economy', 'any', 'Shoes every term', 'How many pairs of shoes a season? Ours burn through them.', '["Do you buy the expensive ones?","Do they wear out or outgrow them first?"]', 'seed'),
  ('basketball-parents', 'other', 'any', 'Season length', 'Does your season run into the school holidays too? I lose track.', '["Summer comp as well?","When does it actually finish?"]', 'seed'),
  ('india-melbourne', 'economy', 'any', 'The rate question', 'Have you refinanced lately? We’re comparing rates and everyone’s got an opinion.', '["Fixed or variable?","Did your repayments move much this year?"]', 'seed'),
  ('india-melbourne', 'fun', 'any', 'Diwali at home', 'What are you doing for Diwali this year? We’re deciding between hosting and hiding.', '["Do you do the full sweets spread?","Are you going to any temple events?"]', 'seed'),
  ('india-melbourne', 'fun', 'any', 'Dosa hunt', 'Where’s your go-to for dosa in the west? I’m still looking.', '["Any place doing good filter coffee?","Have you tried the new place on the highway?"]', 'seed'),
  ('india-melbourne', 'sports', 'any', 'India in Australia', 'Are you going to any of the India matches this summer? I keep refreshing the ticket page.', '["Who’s your favourite in the current side?","Test or T20 for you?"]', 'seed'),
  ('india-melbourne', 'economy', 'any', 'Groceries and the Indian store', 'Has your Indian grocery bill gone up as much as mine? I nearly put the paneer back.', '["Which store do you use?","Do you order online?"]', 'seed'),
  ('india-melbourne', 'local', 'any', 'Winter survival', 'How are you handling the Melbourne winter? I’ve started wearing two jackets.', '["Do you go away in July?","Any indoor things you do with the kids?"]', 'seed'),
  ('india-melbourne', 'other', 'any', 'Language at home', 'Do your kids speak Hindi at home, or has it gone full English?', '["Do you send them to language school?","Do they understand but not speak?"]', 'seed'),
  ('india-melbourne', 'fun', 'women', 'Festive shopping', 'Where are you getting your festive outfits this year? I’m tired of ordering and returning.', '["Any local tailors you trust?","Full outfit or just something small?"]', 'seed'),
  ('india-melbourne', 'fun', 'men', 'Weekend cricket', 'Are you still playing weekend cricket, or have you retired like me?', '["Any social games around here?","Do you still bowl, or just field?"]', 'seed'),
  ('india-melbourne', 'other', 'any', 'Visiting parents', 'Are your parents visiting this year? Ours are already planning what to bring.', '["Do they stay long?","How do you handle the jet lag?"]', 'seed'),
  ('office-australians', 'economy', 'any', 'Groceries, honestly', 'Have you noticed the grocery bill lately? I’m buying less and paying more.', '["Have you switched to Aldi?","Do you meal plan?"]', 'seed'),
  ('office-australians', 'economy', 'any', 'The commute', 'How’s your commute these days — are you back in the office most days?', '["Do you drive or take the train?","Is parking still a nightmare?"]', 'seed'),
  ('office-australians', 'sports', 'any', 'Footy tipping', 'Are you in the office footy tipping? I need to know who to copy.', '["Which team do you follow?","Do you get to any games?"]', 'seed'),
  ('office-australians', 'sports', 'men', 'Finals talk', 'Who are you backing this finals season? I’m still learning the rules.', '["Do you go to the MCG much?","Do you get down to a game?"]', 'seed'),
  ('office-australians', 'sports', 'women', 'Cricket summer', 'Are you a cricket person? I’m told the Boxing Day Test is a bucket list thing.', '["Have you been to the MCG?","Do you follow the BBL too?"]', 'seed'),
  ('office-australians', 'fun', 'any', 'Long weekend plans', 'Any plans for the long weekend? I’m taking suggestions.', '["Do you head to the coast?","Any good day trips from here?"]', 'seed'),
  ('office-australians', 'local', 'any', 'Something on this weekend', 'Is there anything good on this weekend? I’ve stopped trusting my feed.', '["Have you been to any of the markets?","Any live music worth going to?"]', 'seed'),
  ('office-australians', 'other', 'any', 'Leave plans', 'Have you booked your leave for the year yet? I always leave it too late.', '["Where are you headed?","One long break or a few short ones?"]', 'seed'),
  ('office-australians', 'fun', 'any', 'Coffee snobbery', 'Where do you get your coffee? I’m still being judged for my order.', '["Do you have a machine at home?","Flat white or long black?"]', 'seed'),
  ('office-australians', 'other', 'any', 'Weekend routine', 'What does your ideal Saturday look like? I’m rebuilding mine.', '["Do you do the parkrun thing?","Any hobbies you’ve picked up?"]', 'seed'),
  ('someone-new', 'other', 'any', 'How do you know the host?', 'So how do you know the host? I’m the plus-one who knows nobody.', '["Do you work with them?","Have you been to one of these before?"]', 'seed'),
  ('someone-new', 'other', 'any', 'Best thing this week', 'What’s been the best part of your week so far? I need a good story.', '["Anything planned for the weekend?","What are you into at the moment?"]', 'seed'),
  ('someone-new', 'local', 'any', 'New to the area?', 'Have you lived around here long? I’m still finding the good spots.', '["What’s the best coffee nearby?","Any hidden gems I should know about?"]', 'seed'),
  ('someone-new', 'economy', 'any', 'What do you do?', 'What do you do when you’re not here? Work, study, or something better?', '["How did you end up in that?","Is it busy at the moment?"]', 'seed'),
  ('someone-new', 'sports', 'any', 'Team colours', 'Do you follow a team? I’m looking for someone to explain the rules to me.', '["Footy or cricket?","Do you play anything yourself?"]', 'seed'),
  ('someone-new', 'fun', 'any', 'Watched anything good?', 'Watched anything good lately? I’ve run out of things to stream.', '["Any podcasts?","Do you read much?"]', 'seed'),
  ('someone-new', 'local', 'any', 'One thing for a visitor', 'What’s the one thing you’d tell a visitor to do here?', '["Do you get out much on weekends?","What do you do on a free Sunday?"]', 'seed'),
  ('someone-new', 'fun', 'women', 'Book or show?', 'Are you a book person or a show person? I need a recommendation.', '["What are you into right now?","What was the last one you loved?"]', 'seed'),
  ('someone-new', 'fun', 'men', 'The weekend build', 'What are you working on at the moment — house, car, garden, all three?', '["Any projects on the go?","How long has it been going?"]', 'seed'),
  ('someone-new', 'other', 'any', 'The polite exit', 'I’ve got to find the host — but what’s the one thing I should know about you first?', '["Let’s swap numbers, we should continue this.","Do you know anyone here I should meet?"]', 'seed')
on conflict do nothing;

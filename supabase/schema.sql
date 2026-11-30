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

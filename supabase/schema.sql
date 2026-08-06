-- Cooper's Bar — Supabase schema, RLS policies, realtime, and seed data.
-- Run this once in your Supabase project: SQL Editor -> New query -> paste -> Run.

create extension if not exists pgcrypto;

create table drinks (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  category text not null check (category in ('fizzy_drinks','beers','juices','wine','water','combos','other')),
  description text,
  sold_out boolean not null default false,
  created_at timestamptz not null default now()
);

create table orders (
  id uuid primary key default gen_random_uuid(),
  customer_name text not null,
  priority text not null check (priority in ('immediate','casual','spanish_way')),
  items jsonb not null, -- snapshot: [{ name, category, quantity }]
  ice boolean not null default false,
  comment text,
  status text not null default 'pending' check (status in ('pending','completed')),
  created_at timestamptz not null default now(),
  completed_at timestamptz
);

alter table drinks enable row level security;
alter table orders enable row level security;

-- No accounts/login in this app — every visitor with the link reads and
-- writes freely. Fine for a private link shared with friends only.
create policy "open access" on drinks for all using (true) with check (true);
create policy "open access" on orders for all using (true) with check (true);

-- Realtime: add both tables to the publication so postgres_changes
-- subscriptions fire on insert/update/delete. If this errors with
-- "relation is already member of publication", Realtime is already on for
-- that table (some projects enable it for every table by default) — ignore
-- the error and move on.
alter publication supabase_realtime add table drinks;
alter publication supabase_realtime add table orders;

-- Seed drinks. "Other" is left empty — add extras later from the
-- bartender's Drinks admin screen.
insert into drinks (name, category, description) values
  ('Coke Zero', 'fizzy_drinks', null),
  ('Amstel Normal', 'beers', null),
  ('Alhambra', 'beers', null),
  ('Amstel Lemon', 'beers', null),
  ('El Aguila', 'beers', null),
  ('Apple juice', 'juices', null),
  ('Champagne', 'wine', null),
  ('Chardonnay', 'wine', null),
  ('Water', 'water', null),
  ('Fizzy water', 'water', null),
  ('Amaretto + Coke', 'combos', null),
  ('Emelia Special', 'combos', 'Strawberry gin, sprite and orange juice');

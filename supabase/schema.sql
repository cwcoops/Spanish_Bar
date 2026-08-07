-- Cooper's Bar — Supabase schema, RLS policies, realtime, and seed data.
-- Run this once in your Supabase project: SQL Editor -> New query -> paste -> Run.
--
-- (If you already ran an older version of this file and just want to add
-- tips/new categories/siesta mode to an existing project, use
-- 002_tips_categories_siesta.sql instead — this file is only for a
-- brand-new project.)

create extension if not exists pgcrypto;

create table drinks (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  category text not null check (category in ('fizzy_drinks','beers','juices','wine','water','combos','snacks','ice_cream','other')),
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
  tip numeric(10,2) not null default 0 check (tip >= 0), -- theoretical only, nobody is charged
  status text not null default 'pending' check (status in ('pending','completed')),
  created_at timestamptz not null default now(),
  -- confirmed_at is when the order actually starts counting toward wait
  -- time. Normally set the instant the order is placed. If placed during a
  -- siesta, it stays null until siesta ends (see bar_status below), so nap
  -- time is never counted as part of anyone's wait.
  confirmed_at timestamptz,
  completed_at timestamptz
);

-- Singleton row tracking whether the barman is currently on siesta.
create table bar_status (
  id int primary key default 1,
  siesta boolean not null default false,
  updated_at timestamptz not null default now(),
  constraint bar_status_singleton check (id = 1)
);

insert into bar_status (id, siesta) values (1, false);

alter table drinks enable row level security;
alter table orders enable row level security;
alter table bar_status enable row level security;

-- No accounts/login in this app — every visitor with the link reads and
-- writes freely. Fine for a private link shared with friends only.
create policy "open access" on drinks for all using (true) with check (true);
create policy "open access" on orders for all using (true) with check (true);
create policy "open access" on bar_status for all using (true) with check (true);

-- Realtime: add all three tables to the publication so postgres_changes
-- subscriptions fire on insert/update/delete. If this errors with
-- "relation is already member of publication", Realtime is already on for
-- that table (some projects enable it for every table by default) — ignore
-- the error and move on.
alter publication supabase_realtime add table drinks;
alter publication supabase_realtime add table orders;
alter publication supabase_realtime add table bar_status;

-- Sets confirmed_at on every new order based on the current siesta state.
create or replace function set_order_confirmed_at()
returns trigger as $$
begin
  if (select siesta from bar_status where id = 1) then
    new.confirmed_at := null;
  else
    new.confirmed_at := coalesce(new.created_at, now());
  end if;
  return new;
end;
$$ language plpgsql;

create trigger orders_set_confirmed_at
  before insert on orders
  for each row execute function set_order_confirmed_at();

-- When siesta ends, every order that queued up during it gets confirmed at
-- that exact moment, all at once.
create or replace function confirm_queued_orders()
returns trigger as $$
begin
  if old.siesta = true and new.siesta = false then
    update orders set confirmed_at = now() where confirmed_at is null;
  end if;
  return new;
end;
$$ language plpgsql;

create trigger bar_status_confirm_orders
  after update on bar_status
  for each row execute function confirm_queued_orders();

-- Seed drinks. "Other" (and the new Snacks / Ice Cream categories) are left
-- empty — add extras later from the bartender's Drinks admin screen.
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

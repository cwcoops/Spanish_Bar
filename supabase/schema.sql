-- Cooper's Bar — Supabase schema, RLS policies, realtime, and seed data.
-- Run this once in your Supabase project: SQL Editor -> New query -> paste -> Run.
--
-- (If you already ran an older version of this file, don't re-run this one
-- — it'll fail trying to recreate tables that already exist. Use the
-- matching numbered migration files instead, in order:
-- 002_tips_categories_siesta.sql, 003_custom_categories.sql,
-- 004_announcements.sql, 005_location.sql, 006_drink_options.sql,
-- 007_siri_orders.sql, 008_siri_smarter.sql. This file is only for a
-- brand-new project.)

create extension if not exists pgcrypto;

create table categories (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  emoji text not null default '🍹',
  created_at timestamptz not null default now()
);

create unique index categories_name_unique_ci on categories (lower(name));

create table drinks (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  category_id uuid not null references categories(id) on delete restrict,
  description text,
  sold_out boolean not null default false,
  -- If set, customers must pick one of option_choices (e.g. option_label
  -- 'flavour', option_choices '["Strawberry","Orange"]') before this drink
  -- can be added to an order. Both null means no dropdown is shown.
  option_label text,
  option_choices jsonb,
  created_at timestamptz not null default now()
);

create table orders (
  id uuid primary key default gen_random_uuid(),
  customer_name text not null,
  location text,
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

-- Singleton row tracking whether the barman is currently on siesta, plus
-- any announcement currently shown on the customer Home screen.
create table bar_status (
  id int primary key default 1,
  siesta boolean not null default false,
  announcement text,
  updated_at timestamptz not null default now(),
  constraint bar_status_singleton check (id = 1)
);

insert into bar_status (id, siesta) values (1, false);

alter table categories enable row level security;
alter table drinks enable row level security;
alter table orders enable row level security;
alter table bar_status enable row level security;

-- No accounts/login in this app — every visitor with the link reads and
-- writes freely. Fine for a private link shared with friends only.
create policy "open access" on categories for all using (true) with check (true);
create policy "open access" on drinks for all using (true) with check (true);
create policy "open access" on orders for all using (true) with check (true);
create policy "open access" on bar_status for all using (true) with check (true);

-- Realtime: add all tables to the publication so postgres_changes
-- subscriptions fire on insert/update/delete. If this errors with
-- "relation is already member of publication", Realtime is already on for
-- that table (some projects enable it for every table by default) — ignore
-- the error and move on.
alter publication supabase_realtime add table categories;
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

-- Seed categories, then seed drinks by looking up each category's id by
-- name. "Other" (and Snacks / Ice Cream) are left empty — add drinks to
-- them later from the bartender's Drinks admin screen. The bartender can
-- also add, rename, or delete categories entirely from that same screen.
insert into categories (name, emoji) values
  ('Fizzy Drinks', '🥤'),
  ('Beers', '🍺'),
  ('Juices', '🧃'),
  ('Wine', '🍷'),
  ('Water', '💧'),
  ('Combos', '🍹'),
  ('Snacks', '🍿'),
  ('Ice Cream', '🍦'),
  ('Other', '✨');

insert into drinks (name, category_id, description)
select v.name, c.id, v.description
from (values
  ('Coke Zero', 'Fizzy Drinks', null),
  ('Amstel Normal', 'Beers', null),
  ('Alhambra', 'Beers', null),
  ('Amstel Lemon', 'Beers', null),
  ('El Aguila', 'Beers', null),
  ('Apple juice', 'Juices', null),
  ('Champagne', 'Wine', null),
  ('Chardonnay', 'Wine', null),
  ('Water', 'Water', null),
  ('Fizzy water', 'Water', null),
  ('Amaretto + Coke', 'Combos', null),
  ('Emelia Special', 'Combos', 'Strawberry gin, sprite and orange juice')
) as v(name, category_name, description)
join categories c on c.name = v.category_name;

-- ---------------------------------------------------------------------
-- Ordering by voice with Siri (same as 007 + 008). The Apple Shortcut
-- calls siri_order() with whatever was said; see the README.
-- ---------------------------------------------------------------------

create schema if not exists extensions;
create extension if not exists fuzzystrmatch with schema extensions;

-- What each person last said to Siri that still needs an answer.
create table if not exists siri_pending (
  name_key text primary key,
  text text not null,
  suggestion text,
  updated_at timestamptz not null default now()
);

alter table siri_pending enable row level security;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'siri_pending' and policyname = 'open access'
  ) then
    create policy "open access" on siri_pending for all using (true) with check (true);
  end if;
end $$;

grant select, insert, update, delete on siri_pending to anon, authenticated;

-- Lowercase, strip accents, and turn everything that isn't a letter or a
-- digit into single spaces: "¡Dos Águilas, por favor!" -> "dos aguilas por favor".
create or replace function public.siri_normalize(p_text text)
returns text
language sql
immutable
set search_path = public
as $$
  select trim(regexp_replace(
    lower(translate(
      coalesce(p_text, ''),
      'áàâäãéèêëíìîïóòôöõúùûüñçÁÀÂÄÃÉÈÊËÍÌÎÏÓÒÔÖÕÚÙÛÜÑÇ',
      'aaaaaeeeeiiiiooooouuuuncAAAAAEEEEIIIIOOOOOUUUUNC'
    )),
    '[^a-z0-9]+', ' ', 'g'
  ))
$$;

-- Scores every drink on the menu against the words that were said.
-- hits = how many words of the drink's name were said, total = how many
-- words its name has, first_hit = whether its first word was said (so
-- "coke" prefers "Coke Zero" over "Amaretto + Coke"). Plurals count, so
-- "cokes" matches "Coke" and "beer" matches "Beers". With p_fuzzy, a word
-- also counts if it sounds the same ("cook" ~ "coke") or is one or two
-- letters off.
create or replace function public.siri_drink_scores(p_words text[], p_fuzzy boolean default false)
returns table (
  id uuid,
  name text,
  sold_out boolean,
  option_label text,
  option_choices jsonb,
  category_id uuid,
  category_name text,
  created_at timestamptz,
  hits int,
  total int,
  first_hit boolean
)
language sql
stable
set search_path = public, extensions
as $$
  select d.id, d.name, d.sold_out, d.option_label, d.option_choices,
         d.category_id, c.name, d.created_at, s.hits, s.total, s.first_hit
  from drinks d
  join categories c on c.id = d.category_id
  cross join lateral (
    select count(*) filter (where z.matched)::int as hits,
           count(*)::int as total,
           coalesce((array_agg(z.matched order by z.ord))[1], false) as first_hit
    from (
      select t.ord,
             (t.tok = any(p_words)
              or (length(t.tok) > 3 and right(t.tok, 1) = 's'
                  and left(t.tok, length(t.tok) - 1) = any(p_words))
              or (p_fuzzy and length(t.tok) >= 3 and exists (
                    select 1 from unnest(p_words) as w
                    where length(w) >= 3
                      and (dmetaphone(w) = dmetaphone(t.tok)
                           or levenshtein(w, t.tok) <= case when length(t.tok) >= 6 then 2 else 1 end)
                 ))) as matched
      from regexp_split_to_table(public.siri_normalize(d.name), ' ')
           with ordinality as t(tok, ord)
      where t.tok <> ''
        and t.tok not in ('a','an','the','and','of','with','to','for','in','on','me','my','some')
    ) z
  ) s
  where s.total > 0
$$;

-- Works out what was asked for, without placing anything. Returns
-- ok = true plus the order's details, or ok = false plus what Siri should
-- say. stage: 0 = no drink worked out yet, 1 = drink known but something's
-- missing (flavour, location) or sold out, 2 = complete.
create or replace function public.siri_parse(p_text text)
returns jsonb
language plpgsql
stable
set search_path = public, extensions
as $$
declare
  v_raw text := left(trim(coalesce(p_text, '')), 400);
  v_fuzzy_words text[];
  v_text text;
  v_match text;
  v_ice boolean := false;
  v_words text[];
  v_digits text[];
  v_qty int := 1;
  v_qty_words text[] := array['One','Two','Three','Four','Five','Six','Seven','Eight','Nine','Ten'];
  v_priority text := 'spanish_way';
  v_location text;
  v_place text[];
  v_spoken_place text;
  -- the chosen drink
  v_have_drink boolean := false;
  v_drink_name text;
  v_drink_sold_out boolean;
  v_option_label text;
  v_choices jsonb;
  v_category_name text;
  -- best drink overall
  v_best_found boolean;
  v_best_name text;
  v_best_sold_out boolean;
  v_best_option_label text;
  v_best_choices jsonb;
  v_best_category text;
  v_best_hits int;
  v_best_total int;
  v_best_first boolean;
  -- category that was named in full (e.g. "a beer")
  v_cat_found boolean;
  v_cat_id uuid;
  v_cat_name text;
  v_count int;
  v_list text;
  v_first text;
  v_choice text;
  v_choice_list text;
  v_item_name text;
  v_say_item text;
  v_choice_is_none boolean := false;
begin
  v_text := public.siri_normalize(v_raw);
  if v_text = '' then
    return jsonb_build_object('ok', false, 'stage', 0, 'message',
      'Sorry, I didn''t catch that. Try something like: a Coke Zero to the pool.');
  end if;

  -- Ice. "ice pop" / "ice cream" / "ice lolly" are things, not ice.
  v_match := ' ' || v_text || ' ';
  if v_match ~ '\m(no|without) ice\M' then
    v_ice := false;
  elsif v_match ~ '\mice\M(?! (pop|pops|cream|creams|lolly|lollies)\M)'
        or v_match ~ '\mon the rocks\M' then
    v_ice := true;
  end if;
  v_match := regexp_replace(v_match, '\m(no|without) ice\M', ' ', 'g');
  v_match := regexp_replace(v_match, '\mice\M(?! (pop|pops|cream|creams|lolly|lollies)\M)', ' ', 'g');
  v_match := regexp_replace(v_match, '\mon the rocks\M', ' ', 'g');

  -- Urgency. Default matches the checkout screen's default.
  if v_match ~ '\m(urgent|urgently|asap|emergency|immediately|immediate|dying|desperate|quick|quickly|hurry|right now)\M' then
    v_priority := 'immediate';
  elsif v_match ~ '\m(casual|casually)\M' then
    v_priority := 'casual';
  end if;

  -- Location, most specific first. The matched words are removed so they
  -- can't be mistaken for part of a drink's name.
  if v_match ~ '\m(pool ?side|sun ?loungers?|loungers?|sun ?beds?)\M' then
    v_location := 'Poolside / sun loungers';
    v_match := regexp_replace(v_match, '\m(pool ?side|sun ?loungers?|loungers?|sun ?beds?)\M', ' ', 'g');
  elsif v_match ~ '\m(dart ?boards?|darts|outdoor table|outside table)\M' then
    v_location := 'Dart board / outdoor table';
    v_match := regexp_replace(v_match, '\m(dart ?boards?|darts|outdoor table|outside table)\M', ' ', 'g');
  elsif v_match ~ '\mkitchen\M' then
    if v_match ~ '\m(upstairs|up stairs)\M' then
      v_location := 'Kitchen upstairs';
    elsif v_match ~ '\m(downstairs|down stairs)\M' then
      v_location := 'Kitchen downstairs';
    else
      v_location := 'Kitchen';
    end if;
    v_match := regexp_replace(v_match, '\m(kitchen|upstairs|up stairs|downstairs|down stairs)\M', ' ', 'g');
  elsif v_match ~ '\mbalcony\M' then
    v_location := 'Balcony upstairs';
    v_match := regexp_replace(v_match, '\m(balcony|upstairs|up stairs)\M', ' ', 'g');
  elsif v_match ~ '\m(lounge|living room|sofa|couch)\M' then
    v_location := 'Lounge upstairs';
    v_match := regexp_replace(v_match, '\m(lounge|living room|sofa|couch|upstairs|up stairs)\M', ' ', 'g');
  elsif v_match ~ '\m(downstairs|down stairs|indoors|inside)\M' then
    v_location := 'Downstairs indoors';
    v_match := regexp_replace(v_match, '\m(downstairs|down stairs|indoors|inside)\M', ' ', 'g');
  elsif v_match ~ '\m(swimming pool|pool)\M' then
    v_location := 'Pool';
    v_match := regexp_replace(v_match, '\m(swimming pool|pool)\M', ' ', 'g');
  else
    -- Somewhere not on the list, e.g. "... to the hot tub" -> "Hot Tub".
    v_place := regexp_match(v_match, '\m(to|at|by|in|on|near|over) the ([a-z]+( [a-z]+){0,2}) *$');
    if v_place is not null then
      v_location := initcap(v_place[2]);
      v_match := regexp_replace(v_match, '\m(to|at|by|in|on|near|over) the ([a-z]+( [a-z]+){0,2}) *$', ' ');
    end if;
  end if;

  -- How Siri says where it's going: "to the poolside", "downstairs", ...
  v_spoken_place := case v_location
    when 'Poolside / sun loungers' then 'to the poolside'
    when 'Dart board / outdoor table' then 'to the dart board'
    when 'Balcony upstairs' then 'to the balcony'
    when 'Lounge upstairs' then 'to the lounge'
    when 'Downstairs indoors' then 'downstairs'
    else 'to the ' || lower(coalesce(v_location, 'pool'))
  end;

  -- Quantity.
  v_digits := regexp_match(v_match, '\m(10|[1-9])\M');
  if v_digits is not null then
    v_qty := v_digits[1]::int;
  elsif v_match ~ '\mten\M' then v_qty := 10;
  elsif v_match ~ '\mnine\M' then v_qty := 9;
  elsif v_match ~ '\meight\M' then v_qty := 8;
  elsif v_match ~ '\mseven\M' then v_qty := 7;
  elsif v_match ~ '\msix\M' then v_qty := 6;
  elsif v_match ~ '\mfive\M' then v_qty := 5;
  elsif v_match ~ '\mfour\M' then v_qty := 4;
  elsif v_match ~ '\m(three|several)\M' then v_qty := 3;
  elsif v_match ~ '\m(two|couple|pair)\M' then v_qty := 2;
  end if;

  -- Words that were said, plus their singular forms ("cokes" -> "coke").
  select coalesce(array_agg(distinct x.w), '{}')
  into v_words
  from (
    select t.tok as w
    from regexp_split_to_table(trim(v_match), ' +') as t(tok)
    where t.tok <> ''
    union
    select left(t.tok, length(t.tok) - 1)
    from regexp_split_to_table(trim(v_match), ' +') as t(tok)
    where length(t.tok) > 3 and right(t.tok, 1) = 's'
  ) x;

  -- Best-matching drink overall.
  select s.name, s.sold_out, s.option_label, s.option_choices, s.category_name,
         s.hits, s.total, s.first_hit
  into v_best_name, v_best_sold_out, v_best_option_label, v_best_choices, v_best_category,
       v_best_hits, v_best_total, v_best_first
  from public.siri_drink_scores(v_words) s
  where s.hits > 0
  order by s.hits desc, s.hits::numeric / s.total desc, s.first_hit desc, s.created_at, s.name
  limit 1;
  v_best_found := found;

  -- A category named in full, e.g. "a beer" -> Beers, "a juice" -> Juices.
  select c.id, c.name
  into v_cat_id, v_cat_name
  from categories c
  cross join lateral (
    select count(*)::int as n,
           bool_and(t.tok = any(v_words)
                    or (length(t.tok) > 3 and right(t.tok, 1) = 's'
                        and left(t.tok, length(t.tok) - 1) = any(v_words))) as all_said
    from regexp_split_to_table(public.siri_normalize(c.name), ' ') as t(tok)
    where t.tok <> ''
      and t.tok not in ('a','an','the','and','of','with','to','for','in','on','me','my','some')
  ) s
  where s.n > 0 and s.all_said and lower(c.name) <> 'other'
  order by s.n desc, c.created_at
  limit 1;
  v_cat_found := found;

  if v_best_found and v_best_hits = v_best_total then
    -- Every word of a drink's name was said: that's the one.
    v_have_drink := true;
    v_drink_name := v_best_name;
    v_drink_sold_out := v_best_sold_out;
    v_option_label := v_best_option_label;
    v_choices := v_best_choices;
    v_category_name := v_best_category;
  elsif v_cat_found then
    -- A category was named. Prefer a drink in it that was partly named
    -- ("lemon beer" -> Amstel Lemon); otherwise, if there's only one
    -- available, it's that; otherwise ask which.
    select s.name, s.sold_out, s.option_label, s.option_choices, s.category_name
    into v_drink_name, v_drink_sold_out, v_option_label, v_choices, v_category_name
    from public.siri_drink_scores(v_words) s
    where s.category_id = v_cat_id and s.hits > 0
    order by s.hits desc, s.hits::numeric / s.total desc, s.first_hit desc, s.created_at, s.name
    limit 1;
    v_have_drink := found;

    if not v_have_drink then
      select count(*)::int,
             string_agg(d.name, ', ' order by d.created_at, d.name),
             (array_agg(d.name order by d.created_at, d.name))[1]
      into v_count, v_list, v_first
      from drinks d
      where d.category_id = v_cat_id and not d.sold_out;

      if v_count = 0 then
        return jsonb_build_object('ok', false, 'stage', 0, 'message',
          'Sorry, we''re all out of ' || v_cat_name || ' right now.');
      elsif v_count > 1 then
        return jsonb_build_object('ok', false, 'stage', 0, 'message',
          'Which one? In ' || v_cat_name || ' we''ve got '
          || regexp_replace(v_list, ', ([^,]*)$', ' or \1') || '.');
      end if;

      select d.name, d.sold_out, d.option_label, d.option_choices, v_cat_name
      into v_drink_name, v_drink_sold_out, v_option_label, v_choices, v_category_name
      from drinks d
      where d.category_id = v_cat_id and not d.sold_out
      limit 1;
      v_have_drink := true;
    end if;
  elsif v_best_found then
    -- Only part of a name was said. If several drinks fit equally well
    -- ("amstel"), ask; otherwise go with the best fit ("coke" -> Coke Zero).
    select count(*)::int,
           string_agg(s.name, ' or ' order by s.created_at, s.name)
    into v_count, v_list
    from public.siri_drink_scores(v_words) s
    where s.hits = v_best_hits
      and s.total = v_best_total
      and s.first_hit = v_best_first;

    if v_count > 1 then
      return jsonb_build_object('ok', false, 'stage', 0, 'message',
        'Did you mean ' || v_list || '?');
    end if;

    v_have_drink := true;
    v_drink_name := v_best_name;
    v_drink_sold_out := v_best_sold_out;
    v_option_label := v_best_option_label;
    v_choices := v_best_choices;
    v_category_name := v_best_category;
  end if;

  if not v_have_drink then
    -- Nothing on the menu matched exactly. Try words that sound alike or
    -- are spelt nearly the same (Siri hearing "cook" or "Coca-Cola" for
    -- "coke"), and if one fits, ask rather than guess. The caller
    -- remembers the suggestion so a plain "yes" next time orders it.
    select coalesce(array_agg(w), '{}')
    into v_fuzzy_words
    from unnest(v_words) as w
    where length(w) >= 3
      and w not in ('the','and','for','two','three','four','five','six','seven','eight',
                    'nine','ten','one','please','can','could','would','get','got','have',
                    'want','like','some','with','order','drink','drinks','give','bring',
                    'another','more','you','your','thanks','thank','mate','just','also',
                    'yes','yeah','yep','okay','couple','pair','several');

    select s.name
    into v_first
    from public.siri_drink_scores(v_fuzzy_words, true) s
    where s.hits > 0 and not s.sold_out
    order by s.hits desc, s.hits::numeric / s.total desc, s.first_hit desc, s.created_at, s.name
    limit 1;

    if found then
      return jsonb_build_object('ok', false, 'stage', 0,
        'message', 'Did you mean ' || v_first || '? Say yes to order it.',
        'suggestion', v_first);
    end if;

    select string_agg(x.name, ', ' order by x.created_at)
    into v_list
    from (
      select c.name, c.created_at
      from categories c
      where exists (select 1 from drinks d where d.category_id = c.id and not d.sold_out)
      order by c.created_at
      limit 6
    ) x;
    return jsonb_build_object('ok', false, 'stage', 0, 'message',
      'Sorry, I couldn''t find that on the menu. We''ve got '
      || coalesce(v_list, 'nothing at the moment')
      || '. Try again with a drink name, like: a Coke Zero to the pool.');
  end if;

  if v_drink_sold_out then
    return jsonb_build_object('ok', false, 'stage', 1, 'message',
      'Sorry, ' || v_drink_name || ' is sold out right now.');
  end if;

  -- Drinks with a customer choice (e.g. Ice Pop flavours) need one picked,
  -- just like the dropdown on the website.
  v_item_name := v_drink_name;
  if v_choices is not null and jsonb_typeof(v_choices) = 'array'
     and jsonb_array_length(v_choices) > 0 then
    select e.ch
    into v_choice
    from jsonb_array_elements_text(v_choices) with ordinality as e(ch, ord)
    cross join lateral (
      select count(*)::int as n,
             bool_and(t.tok = any(v_words)
                      or (length(t.tok) > 3 and right(t.tok, 1) = 's'
                          and left(t.tok, length(t.tok) - 1) = any(v_words))) as all_said
      from regexp_split_to_table(public.siri_normalize(e.ch), ' ') as t(tok)
      where t.tok <> ''
    ) s
    where s.n > 0 and s.all_said
    order by s.n desc, e.ord
    limit 1;

    -- Nothing said about it: if one of the choices means "none" (N/A,
    -- None, Plain, ...), use that rather than making them say it.
    if not found then
      select e.ch
      into v_choice
      from jsonb_array_elements_text(v_choices) with ordinality as e(ch, ord)
      where public.siri_normalize(e.ch) in
        ('n a', 'na', 'none', 'no', 'nothing', 'plain', 'normal', 'regular',
         'standard', 'no extra', 'no extras', 'without', 'neither', 'just plain')
      order by e.ord
      limit 1;
      v_choice_is_none := found;
    end if;

    if not found then
      select string_agg(e.ch, ', ' order by e.ord),
             (array_agg(e.ch order by e.ord))[1]
      into v_choice_list, v_first
      from jsonb_array_elements_text(v_choices) with ordinality as e(ch, ord);
      return jsonb_build_object('ok', false, 'stage', 1, 'message',
        'Which ' || coalesce(nullif(rtrim(trim(v_option_label), '?: '), ''), 'option')
        || ' for the ' || v_drink_name || '? '
        || regexp_replace(v_choice_list, ', ([^,]*)$', ' or \1') || '.');
    end if;

    v_item_name := v_drink_name || ' — ' || v_choice;
  end if;

  -- What Siri says: leave out a "none" choice ("Coke Zero", not "Coke Zero N/A").
  v_say_item := case when v_choice_is_none then v_drink_name else v_item_name end;

  -- Location is required, same as on the checkout screen.
  if v_location is null then
    return jsonb_build_object('ok', false, 'stage', 1, 'message',
      'Where should the ' || v_say_item || ' go?');
  end if;

  return jsonb_build_object(
    'ok', true,
    'stage', 2,
    'item_name', v_item_name,
    'say_item', v_say_item,
    'category', v_category_name,
    'quantity', v_qty,
    'quantity_word', v_qty_words[v_qty],
    'ice', v_ice,
    'priority', v_priority,
    'location', v_location,
    'spoken_place', v_spoken_place,
    'heard', v_raw
  );
end;
$$;

-- What the Apple Shortcut calls. Combines a follow-up answer with the
-- person's previous unfinished request, places the order when it's
-- complete, and returns the sentence for Siri to read back.
create or replace function public.siri_order(p_text text, p_name text default null)
returns json
language plpgsql
set search_path = public, extensions
as $$
declare
  v_name text := coalesce(nullif(left(trim(coalesce(p_name, '')), 40), ''), 'Someone via Siri');
  v_key text;
  v_said text := left(trim(coalesce(p_text, '')), 200);
  v_is_yes boolean;
  v_has_pending boolean;
  v_pending_text text;
  v_pending_suggestion text;
  v_new jsonb;
  v_combined jsonb;
  v_result jsonb;
  v_used text;
  v_siesta boolean;
  v_msg text;
begin
  v_key := lower(v_name);

  delete from siri_pending where updated_at < now() - interval '1 hour';

  select sp.text, sp.suggestion
  into v_pending_text, v_pending_suggestion
  from siri_pending sp
  where sp.name_key = v_key and sp.updated_at > now() - interval '5 minutes';
  v_has_pending := found;

  v_is_yes := public.siri_normalize(v_said)
    ~ '^(yes|yeah|yep|yup|ya|yea|yes yes|sure|correct|si|ok|okay|go on|thats it|that one|please)( (please|thanks|thank you|mate|go on|it is|that one))*$';

  if v_has_pending and v_is_yes and v_pending_suggestion is not null then
    -- "Did you mean Coke Zero?" -> "yes"
    v_used := v_pending_text || ' ' || v_pending_suggestion;
    v_result := public.siri_parse(v_used);
  else
    v_used := v_said;
    v_new := public.siri_parse(v_said);
    v_result := v_new;
    -- Not complete on its own: maybe it answers the last question.
    if not (v_new->>'ok')::boolean and v_has_pending and not v_is_yes then
      v_combined := public.siri_parse(v_pending_text || ' ' || v_said);
      if (v_combined->>'stage')::int > (v_new->>'stage')::int then
        v_result := v_combined;
        v_used := v_pending_text || ' ' || v_said;
      end if;
    end if;
  end if;

  if not (v_result->>'ok')::boolean then
    insert into siri_pending (name_key, text, suggestion, updated_at)
    values (v_key, left(v_used, 300), v_result->>'suggestion', now())
    on conflict (name_key) do update
      set text = excluded.text, suggestion = excluded.suggestion, updated_at = excluded.updated_at;
    return json_build_object('ok', false, 'message', v_result->>'message');
  end if;

  delete from siri_pending where name_key = v_key;

  insert into orders (customer_name, location, priority, items, ice, comment, tip, status)
  values (
    v_name,
    v_result->>'location',
    v_result->>'priority',
    jsonb_build_array(jsonb_build_object(
      'name', v_result->>'item_name',
      'category', v_result->>'category',
      'quantity', (v_result->>'quantity')::int
    )),
    (v_result->>'ice')::boolean,
    'Ordered by Siri: "' || left(v_result->>'heard', 200) || '"',
    0,
    'pending'
  );

  v_msg := 'Got it, ' || v_name || '! ' || (v_result->>'quantity_word') || ' '
    || (v_result->>'say_item')
    || case when (v_result->>'ice')::boolean then ' with ice' else '' end
    || ', heading ' || (v_result->>'spoken_place') || '.';

  if v_result->>'priority' = 'immediate' then
    v_msg := v_msg || ' Marked as Immediate death.';
  end if;

  select bs.siesta into v_siesta from bar_status bs where bs.id = 1;
  if coalesce(v_siesta, false) then
    v_msg := v_msg || ' Heads up: the barman is on a siesta, so it''ll come when he''s done.';
  end if;

  return json_build_object('ok', true, 'message', v_msg);
end;
$$;

grant execute on function public.siri_normalize(text) to anon, authenticated;
grant execute on function public.siri_drink_scores(text[], boolean) to anon, authenticated;
grant execute on function public.siri_parse(text) to anon, authenticated;
grant execute on function public.siri_order(text, text) to anon, authenticated;

-- Make the changes available to the API straight away.
notify pgrst, 'reload schema';

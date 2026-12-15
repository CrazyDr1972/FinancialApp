-- FinancialApp sync schema. Run once in the Supabase SQL editor
-- (Dashboard -> SQL Editor -> New query -> paste -> Run). Safe to re-run.
--
-- Every device keeps the full data set in its local SQLite database and
-- exchanges changed rows with these tables (lib/data/sync.dart):
-- - push: upsert rows; a row older than the stored one (by updated_at,
--   device clock in ms) is ignored, so the last writer wins;
-- - pull: rows with seq greater than the device's cursor, in seq order;
-- - images: bytes in the private `images` storage bucket, one file per
--   transaction; the transaction_images table syncs like the others.
-- Row level security keeps each user's rows private.

create sequence if not exists public.sync_seq;

-- Stamps each stored change with the next seq and drops stale updates.
-- The per-user advisory lock serializes pushes, so seqs are committed in
-- order and a pull can never skip a change that commits later.
create or replace function public.sync_stamp()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.updated_at < old.updated_at then
    return null;
  end if;
  perform pg_advisory_xact_lock(hashtextextended(new.user_id::text, 0));
  new.seq := nextval('public.sync_seq');
  return new;
end;
$$;

create or replace function public.sync_setup(table_name text)
returns void
language plpgsql
set search_path = ''
as $$
begin
  execute format(
    'alter table public.%I enable row level security', table_name);
  execute format(
    'drop policy if exists "own rows" on public.%I', table_name);
  execute format(
    'create policy "own rows" on public.%I for all to authenticated '
    'using ((select auth.uid()) = user_id) '
    'with check ((select auth.uid()) = user_id)', table_name);
  execute format(
    'create index if not exists %I on public.%I (user_id, seq)',
    table_name || '_user_seq', table_name);
  execute format(
    'drop trigger if exists sync_stamp on public.%I', table_name);
  execute format(
    'create trigger sync_stamp before insert or update on public.%I '
    'for each row execute function public.sync_stamp()', table_name);
end;
$$;

create table if not exists public.accounts (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  id text not null,
  name text not null,
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, id)
);

create table if not exists public.category_groups (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  id text not null,
  name text not null,
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, id)
);

create table if not exists public.categories (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  id text not null,
  group_id text,
  name text not null,
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, id)
);

create table if not exists public.payees (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  id text not null,
  name text not null,
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, id)
);

create table if not exists public.transactions (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  id text not null,
  account_id text not null,
  date text not null,
  payee_id text,
  category_id text,
  memo text not null,
  outflow_cents bigint not null,
  inflow_cents bigint not null,
  cleared text not null,
  flag text not null,
  transfer_link_id text,
  split_id text,
  bank_ref text,
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, id)
);

-- Added with v1.3.9: groups the parts of a split. Run this on a project
-- created earlier (the create above already has it for new ones).
alter table public.transactions add column if not exists split_id text;

-- Added with v1.5.6: the bank's reference number of an imported line. Run
-- this BEFORE any device runs v1.5.6, or its sync fails.
alter table public.transactions add column if not exists bank_ref text;

-- Which transaction has an image; the bytes are in the `images` bucket at
-- <user id>/<transaction id>.
create table if not exists public.transaction_images (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  transaction_id text not null,
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, transaction_id)
);

-- Transactions waiting to be entered (scheduled / recurring).
create table if not exists public.scheduled_transactions (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  id text not null,
  account_id text not null,
  payee_id text,
  category_id text,
  memo text not null,
  outflow_cents bigint not null,
  inflow_cents bigint not null,
  flag text not null,
  frequency text not null,
  next_date text not null,
  anchor_day bigint not null,
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, id)
);

-- Added with v1.8.8: the money given to each category per month. Until this
-- is run the budget stays on the device that entered it.
create table if not exists public.budget_entries (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  id text not null,
  month text not null,
  category text not null,
  assigned_cents bigint not null,
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, id)
);

-- Added with v1.9.3: the target of each category.
create table if not exists public.category_targets (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  id text not null,
  category text not null,
  amount_cents bigint not null,
  cadence text not null,
  refill boolean not null,
  due text not null,
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, id)
);

-- Added with v1.9.4: investments (securities and their trades).
create table if not exists public.investment_securities (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  id text not null,
  isin text not null,
  name text not null,
  currency text not null,
  symbol text not null,
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, id)
);

create table if not exists public.investment_trades (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  id text not null,
  isin text not null,
  date text not null,
  quantity_micro bigint not null,
  price_micro bigint not null,
  currency text not null,
  total_cents bigint not null,
  fee_cents bigint,
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, id)
);

-- Added with v1.9.5: the fee inside a trade's total.
alter table public.investment_trades add column if not exists fee_cents bigint;

-- Added with v1.9.6: deposits, dividends, taxes, fees and cash of the broker.
create table if not exists public.investment_cash (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  id text not null,
  kind text not null,
  isin text not null,
  date text not null,
  cents bigint not null,
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, id)
);

-- Added with v2.0.1: the investments page's settings, shared by the devices.
create table if not exists public.investment_settings (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  id text not null,
  key text not null,
  value text not null,
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, id)
);

select public.sync_setup(t)
from unnest(array[
  'accounts', 'category_groups', 'categories', 'payees', 'transactions',
  'transaction_images', 'scheduled_transactions', 'budget_entries',
  'category_targets', 'investment_securities', 'investment_trades',
  'investment_cash', 'investment_settings'
]) as t;

-- Private bucket for the image bytes; each user reaches only the folder
-- named after their user id.
insert into storage.buckets (id, name, public)
values ('images', 'images', false)
on conflict (id) do nothing;

drop policy if exists "own images: read" on storage.objects;
create policy "own images: read" on storage.objects
  for select to authenticated
  using (bucket_id = 'images'
    and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "own images: add" on storage.objects;
create policy "own images: add" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'images'
    and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "own images: replace" on storage.objects;
create policy "own images: replace" on storage.objects
  for update to authenticated
  using (bucket_id = 'images'
    and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id = 'images'
    and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "own images: delete" on storage.objects;
create policy "own images: delete" on storage.objects
  for delete to authenticated
  using (bucket_id = 'images'
    and (storage.foldername(name))[1] = (select auth.uid())::text);

-- The setup helper is for this script only; the tables are for signed-in
-- users (row level security then limits them to their own rows).
revoke execute on function public.sync_setup(text) from public, anon, authenticated;
revoke all on public.accounts, public.category_groups, public.categories,
  public.payees, public.transactions, public.transaction_images,
  public.scheduled_transactions, public.budget_entries,
  public.category_targets, public.investment_securities,
  public.investment_trades, public.investment_cash,
  public.investment_settings from anon;
grant usage on sequence public.sync_seq to authenticated;
grant select, insert, update on public.accounts, public.category_groups,
  public.categories, public.payees, public.transactions,
  public.transaction_images, public.scheduled_transactions,
  public.budget_entries, public.category_targets,
  public.investment_securities, public.investment_trades,
  public.investment_cash, public.investment_settings to authenticated;

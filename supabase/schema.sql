-- FinancialApp sync schema. Run once in the Supabase SQL editor
-- (Dashboard -> SQL Editor -> New query -> paste -> Run). Safe to re-run.
--
-- Every device keeps the full data set in its local SQLite database and
-- exchanges changed rows with these tables (lib/data/sync.dart):
-- - push: upsert rows; a row older than the stored one (by updated_at,
--   device clock in ms) is ignored, so the last writer wins;
-- - pull: rows with seq greater than the device's cursor, in seq order.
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
  updated_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null default 0,
  primary key (user_id, id)
);

select public.sync_setup(t)
from unnest(array[
  'accounts', 'category_groups', 'categories', 'payees', 'transactions'
]) as t;

-- The setup helper is for this script only; the tables are for signed-in
-- users (row level security then limits them to their own rows).
revoke execute on function public.sync_setup(text) from public, anon, authenticated;
revoke all on public.accounts, public.category_groups, public.categories,
  public.payees, public.transactions from anon;
grant usage on sequence public.sync_seq to authenticated;
grant select, insert, update on public.accounts, public.category_groups,
  public.categories, public.payees, public.transactions to authenticated;
